"""DipPilot AI agent (off-chain, Python).

Stateful, long-horizon by design:
  - On startup it reads its CURRENT strategy back from DipVault on-chain
    (getStrategy). It keeps no private database and no local strategy state;
    the chain is the only memory. A restart therefore changes nothing.
  - It fetches the real ETH/USD price from CoinGecko, asks an LLM (via
    OpenRouter) for a dip-buying decision, and persists the decision on-chain
    with setStrategy, including the LLM's written rationale.
  - If the LLM is unreachable or returns invalid output, it falls back to a
    deterministic rule and labels the rationale as rule-based. It never
    fabricates an LLM rationale.
  - After `decide` writes the strategy, this process EXITS. Enforcement from
    that moment is keeperless: DipPilotReactive + DipExecutor keep applying
    the on-chain rule to every posted price with no agent process running.

Subcommands:
  status                          balances + on-chain strategy + history count
  deposit <eth>                   deposit ETH into the vault
  decide                          price -> LLM -> setStrategy (or wait)
  set-strategy <cents> <eth> <rationale...>   manual strategy write (demo aid)
"""
import json
import os
import re
import subprocess
import sys
import time

import requests

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from common_dp import artifact, base, call_tx, lasna, load_acct, load_deployment  # noqa: E402

ETH = 10 ** 18
OR_HELPER = os.path.expanduser("~/workspace/custom-connectors/custom.openrouter/bin/or_api.py")
PREFERRED_FREE_MODELS = [
    "meta-llama/llama-3.3-70b-instruct:free",
    "deepseek/deepseek-chat-v3-0324:free",
    "deepseek/deepseek-r1:free",
    "google/gemini-2.0-flash-exp:free",
    "qwen/qwen-2.5-72b-instruct:free",
    "mistralai/mistral-small-3.1-24b-instruct:free",
]


def log_line(msg):
    print(f"[{time.strftime('%Y-%m-%d %H:%M:%S UTC', time.gmtime())}] {msg}", flush=True)


def sanitize(text):
    text = text.replace("\u2014", ",").replace("\u2013", ",")
    text = re.sub(r"\s+", " ", text).strip()
    return text[:240]


def contracts(b):
    d = load_deployment()
    c = d["contracts"]
    vault_abi, _ = artifact("DipVault")
    feed_abi, _ = artifact("PriceFeed")
    vault = b.eth.contract(address=c["DipVault"]["address"], abi=vault_abi)
    feed = b.eth.contract(address=c["PriceFeed"]["address"], abi=feed_abi)
    return d, vault, feed


def read_onchain_strategy(vault, user):
    s = vault.functions.getStrategy(user).call()
    return {
        "trigger_usd_cents": s[0],
        "buy_amount_wei": s[1],
        "updated_at": s[2],
        "rationale": s[3],
    }


def fetch_price():
    r = requests.get(
        "https://api.coingecko.com/api/v3/simple/price",
        params={"ids": "ethereum", "vs_currencies": "usd", "include_24hr_change": "true"},
        timeout=30,
    )
    r.raise_for_status()
    e = r.json()["ethereum"]
    return float(e["usd"]), float(e.get("usd_24h_change", 0.0))


def openrouter_surrogate():
    out = subprocess.run(["python3", OR_HELPER, "surrogate"], capture_output=True, text=True, timeout=60)
    token = out.stdout.strip().splitlines()[-1].strip()
    if not token.startswith("hsurr:"):
        raise RuntimeError("OpenRouter helper did not return a surrogate")
    return token


def pick_free_model(headers):
    r = requests.get("https://openrouter.ai/api/v1/models", headers=headers, timeout=30)
    r.raise_for_status()
    free = []
    for m in r.json().get("data", []):
        p = m.get("pricing", {})
        if str(p.get("prompt")) == "0" and str(p.get("completion")) == "0":
            free.append(m["id"])
    for pref in PREFERRED_FREE_MODELS:
        if pref in free:
            return pref
    if free:
        return free[0]
    raise RuntimeError("no free OpenRouter model available")


def llm_decide(price_usd, change_24h, current_strategy, vault_balance_eth):
    token = openrouter_surrogate()
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    model = pick_free_model(headers)
    strat_txt = "none set yet"
    if current_strategy["buy_amount_wei"]:
        strat_txt = (
            f"trigger ${current_strategy['trigger_usd_cents'] / 100:.2f}, "
            f"amount {current_strategy['buy_amount_wei'] / ETH:.6f} ETH, "
            f"rationale: {current_strategy['rationale']}"
        )
    prompt = (
        "You are the strategy brain of DipPilot, an on-chain dip-buying vault for ETH on a testnet.\n"
        f"Current ETH price: ${price_usd:.2f}. 24h change: {change_24h:.2f}%.\n"
        f"Current on-chain strategy: {strat_txt}.\n"
        f"Vault available balance: {vault_balance_eth:.6f} ETH.\n"
        "Decide a dip-buying strategy. The trigger must be between 90% and 99.5% of the current price. "
        "The buy amount must be between 0.00003 and 0.00012 ETH. "
        "If conditions look poor you may answer wait instead.\n"
        "Reply with ONLY a JSON object, no markdown, in this exact shape:\n"
        '{"action": "set_strategy" or "wait", "trigger_usd": number, "buy_amount_eth": number, '
        '"rationale": "one short sentence, plain words, no em dash character"}'
    )
    body = {"model": model, "messages": [{"role": "user", "content": prompt}], "temperature": 0.4}
    r = requests.post("https://openrouter.ai/api/v1/chat/completions", headers=headers, json=body, timeout=120)
    r.raise_for_status()
    content = r.json()["choices"][0]["message"]["content"]
    m = re.search(r"\{.*\}", content, re.DOTALL)
    if not m:
        raise ValueError(f"LLM returned no JSON: {content[:200]}")
    decision = json.loads(m.group(0))
    return model, decision


def fallback_decision(price_usd, change_24h):
    trigger = round(price_usd * 0.97, 2)
    return {
        "action": "set_strategy",
        "trigger_usd": trigger,
        "buy_amount_eth": 0.00006,
        "rationale": (
            f"Rule-based fallback: LLM unavailable. ETH at ${price_usd:.2f} ({change_24h:.1f}% in 24h), "
            f"trigger set 3% below spot at ${trigger:.2f}."
        ),
    }


def cmd_status(b, vault, feed, wallet):
    s = read_onchain_strategy(vault, wallet)
    print(json.dumps({
        "vault_balance_eth": vault.functions.balanceOf(wallet).call() / ETH,
        "position_eth": vault.functions.positionOf(wallet).call() / ETH,
        "history_count": vault.functions.historyCount(wallet).call(),
        "strategy": {**s, "buy_amount_eth": s["buy_amount_wei"] / ETH},
        "feed_latest_price_cents": feed.functions.latestPriceUsdCents().call(),
        "feed_posts": feed.functions.postCount().call(),
    }, indent=2))


def cmd_deposit(b, acct, vault, amount_eth):
    wei = int(amount_eth * ETH)
    hx, _ = call_tx(b, acct, vault.address, vault.abi, "deposit", [], value=wei)
    log_line(f"deposit {amount_eth} ETH tx {hx}")
    print(hx)


def cmd_decide(b, acct, vault, wallet):
    # Requirement: stateful restart. The strategy is read back from the chain
    # at startup; nothing about the strategy is kept in local files.
    current = read_onchain_strategy(vault, wallet)
    log_line(
        "startup: strategy read from chain: "
        f"trigger_cents={current['trigger_usd_cents']} amount_wei={current['buy_amount_wei']} "
        f"updated_at={current['updated_at']} rationale={current['rationale']!r}"
    )
    balance_eth = vault.functions.balanceOf(wallet).call() / ETH
    price_usd, change_24h = fetch_price()
    log_line(f"CoinGecko ETH/USD {price_usd:.2f}, 24h change {change_24h:.2f}%, vault balance {balance_eth:.6f} ETH")

    source = "llm"
    model = None
    try:
        model, decision = llm_decide(price_usd, change_24h, current, balance_eth)
        log_line(f"LLM decision via OpenRouter model {model}: {decision}")
    except Exception as e:
        source = "rule-based fallback"
        decision = fallback_decision(price_usd, change_24h)
        log_line(f"LLM unavailable ({type(e).__name__}: {str(e)[:160]}); using fallback: {decision}")

    record = {
        "ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "price_usd": price_usd,
        "change_24h_pct": change_24h,
        "source": source,
        "model": model,
        "previous_onchain_strategy": current,
        "raw_decision": decision,
    }

    if decision.get("action") != "set_strategy":
        record["action_taken"] = "wait (no strategy written)"
        log_line("decision: wait. No strategy written. Agent exiting.")
    else:
        trigger_usd = float(decision["trigger_usd"])
        lo, hi = price_usd * 0.90, price_usd * 0.995
        trigger_usd = min(max(trigger_usd, lo), hi)
        amount_eth = float(decision["buy_amount_eth"])
        amount_eth = min(max(amount_eth, 0.00003), 0.00012, max(balance_eth * 0.8, 0.0))
        if amount_eth < 0.00003:
            raise RuntimeError("vault balance too low for a strategy write")
        trigger_cents = int(round(trigger_usd * 100))
        amount_wei = int(amount_eth * ETH)
        rationale = sanitize(str(decision.get("rationale", "")))
        if source == "llm" and not rationale:
            rationale = "LLM set a dip trigger below spot; rationale string was empty."
        hx, _ = call_tx(b, acct, vault.address, vault.abi, "setStrategy",
                        [wallet, trigger_cents, amount_wei, rationale])
        record.update({
            "action_taken": "set_strategy",
            "set_strategy_tx": hx,
            "trigger_usd_cents": trigger_cents,
            "buy_amount_eth": amount_wei / ETH,
            "rationale_onchain": rationale,
        })
        log_line(f"strategy persisted on-chain: trigger {trigger_cents} cents, amount {amount_wei / ETH:.6f} ETH, tx {hx}")
        log_line(f"rationale on-chain: {rationale}")

    out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                       "logs", f"agent-decide-{int(time.time())}.json")
    with open(out, "w") as f:
        json.dump(record, f, indent=2)
    log_line(f"decision record saved to {out}")
    log_line("agent process exiting now; enforcement is keeperless from here.")
    print(json.dumps(record, indent=2))


def cmd_set_strategy(b, acct, vault, wallet, trigger_cents, amount_eth, rationale):
    amount_wei = int(amount_eth * ETH)
    rationale = sanitize(rationale)
    hx, _ = call_tx(b, acct, vault.address, vault.abi, "setStrategy",
                    [wallet, int(trigger_cents), amount_wei, rationale])
    log_line(f"manual strategy write: trigger {trigger_cents} cents, amount {amount_eth} ETH, tx {hx}")
    print(hx)


def main():
    acct, wallet = load_acct()
    b = base()
    _, vault, feed = contracts(b)
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
    if cmd == "status":
        cmd_status(b, vault, feed, wallet)
    elif cmd == "deposit":
        cmd_deposit(b, acct, vault, float(sys.argv[2]))
    elif cmd == "decide":
        cmd_decide(b, acct, vault, wallet)
    elif cmd == "set-strategy":
        cmd_set_strategy(b, acct, vault, wallet, int(sys.argv[2]), float(sys.argv[3]), " ".join(sys.argv[4:]))
    else:
        print(__doc__)
        sys.exit(2)


if __name__ == "__main__":
    main()
