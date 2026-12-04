"""Print the full DipPilot on-chain state as JSON (read-only)."""
import json
import sys

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from common_dp import (  # noqa: E402
    CALLBACK_PROXY, SYSTEM, artifact, base, debt_and_reserves, lasna, load_acct,
    load_deployment,
)

ETH = 10 ** 18


def main():
    _, wallet = load_acct()
    b, l = base(), lasna()
    d = load_deployment()
    c = d["contracts"]
    vault_abi, _ = artifact("DipVault")
    feed_abi, _ = artifact("PriceFeed")
    vault = b.eth.contract(address=c["DipVault"]["address"], abi=vault_abi)
    feed = b.eth.contract(address=c["PriceFeed"]["address"], abi=feed_abi)
    reactive = c["DipPilotReactive"]["address"]
    executor = c["DipExecutor"]["address"]

    r_debt, r_res = debt_and_reserves(l, SYSTEM, reactive)
    e_debt, e_res = debt_and_reserves(b, CALLBACK_PROXY, executor)
    s = vault.functions.getStrategy(wallet).call()
    hist = vault.functions.getHistory(wallet).call()
    out = {
        "wallet_base_eth": b.eth.get_balance(wallet) / ETH,
        "wallet_lasna_lreact": l.eth.get_balance(wallet) / ETH,
        "vault_balance_eth": vault.functions.balanceOf(wallet).call() / ETH,
        "vault_position_eth": vault.functions.positionOf(wallet).call() / ETH,
        "vault_contract_eth": b.eth.get_balance(c["DipVault"]["address"]) / ETH,
        "strategy": {
            "trigger_usd_cents": s[0], "buy_amount_eth": s[1] / ETH,
            "updated_at": s[2], "rationale": s[3],
        },
        "history": [
            {"user": h[0], "price_usd_cents": h[1], "amount_eth": h[2] / ETH,
             "timestamp": h[3], "dip_id": h[4], "bought": h[5]}
            for h in hist
        ],
        "feed_latest_price_cents": feed.functions.latestPriceUsdCents().call(),
        "feed_posts": feed.functions.postCount().call(),
        "reactive_debt_wei": r_debt,
        "reactive_reserves_lreact": r_res / ETH,
        "reactive_balance_lreact": l.eth.get_balance(reactive) / ETH,
        "reactive_coverage_lreact": (r_res + l.eth.get_balance(reactive)) / ETH,
        "executor_debt_wei": e_debt,
        "executor_reserves_eth": e_res / ETH,
    }
    print(json.dumps(out, indent=2))


if __name__ == "__main__":
    main()
