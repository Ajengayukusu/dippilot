"""Plain price-tick poster + loop observer. This is NOT the AI agent.

It has no strategy logic at all: it posts one price to PriceFeed (simulating
the market reaching that level) and then watches both chains until the
reactive loop resolves, recording the price-post tx, the Lasna react() tx and
the Base Sepolia callback tx with block timestamps.

Used for every loop, and specifically for the offline-enforcement loop: the
agent process has fully exited before this script runs, so any purchase that
follows is enforced by the chain alone.

Usage: post_tick.py <price_usd_cents> <loop label>
Appends the evidence record to logs/loops.json.
"""
import json
import os
import sys
import time

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from common_dp import artifact, base, call_tx, lasna, load_acct, load_deployment  # noqa: E402
from observe import wait_for_outcome  # noqa: E402

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    observe_tx = None
    if sys.argv[1] == "--observe":
        observe_tx = sys.argv[2]
        label = sys.argv[3] if len(sys.argv) > 3 else "loop"
        price_cents = None
    else:
        price_cents = int(sys.argv[1])
        label = sys.argv[2] if len(sys.argv) > 2 else "loop"
    acct, wallet = load_acct()
    b, l = base(), lasna()
    d = load_deployment()
    c = d["contracts"]
    feed_abi, _ = artifact("PriceFeed")
    feed_addr = c["PriceFeed"]["address"]
    vault_addr = c["DipVault"]["address"]
    reactive_addr = c["DipPilotReactive"]["address"]

    if observe_tx:
        print(f"[{time.strftime('%Y-%m-%d %H:%M:%S UTC', time.gmtime())}] {label}: observing existing "
              f"price post {observe_tx}", flush=True)
        hx = observe_tx
    else:
        print(f"[{time.strftime('%Y-%m-%d %H:%M:%S UTC', time.gmtime())}] {label}: posting price "
              f"{price_cents} cents via plain tick script (agent not running)", flush=True)
        lasna_start = l.eth.block_number
        hx, _ = call_tx(b, acct, feed_addr, feed_abi, "postPrice", [price_cents])
        print(f"price post tx: {hx}", flush=True)

    result = wait_for_outcome(b, l, vault_addr, reactive_addr, hx,
                              lasna_start=lasna_start if not observe_tx else None)
    result["label"] = label
    result["posted_price_cents"] = price_cents if price_cents is not None else int(result["event_args"]["priceUsdCents"])
    result["recorded_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    print(json.dumps(result, indent=2), flush=True)

    loops_path = os.path.join(PROJECT_DIR, "logs", "loops.json")
    loops = []
    if os.path.exists(loops_path):
        with open(loops_path) as f:
            loops = json.load(f)
    loops.append(result)
    with open(loops_path, "w") as f:
        json.dump(loops, f, indent=2)
    print(f"evidence appended to {loops_path}", flush=True)


if __name__ == "__main__":
    main()
