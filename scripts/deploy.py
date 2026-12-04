"""DipPilot deployment: bridge -> faucet -> deploy -> wire -> fund.

Resumable: every completed step is recorded in deployment.json and skipped on
re-run. All value movements are testnet only, from the project wallet.
"""
import sys
import time

from web3 import Web3

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from common_dp import (  # noqa: E402
    CALLBACK_PROXY, FAUCET, L1_BRIDGE, PAYABLE_ABI, SYSTEM,
    base, call_tx, debt_and_reserves, deploy_contract, lasna, load_acct,
    load_deployment, poll_balance, save_deployment, send, sep, wait,
)

ETH = 10 ** 18
BRIDGE_ETH = 2_000_000_000_000_000        # 0.002 ETH Sepolia -> Base Sepolia
FAUCET_ETH = 1_400_000_000_000_000        # 0.0014 ETH -> ~0.14 lREACT
REACTIVE_VALUE = 5_000_000_000_000_000    # 0.005 lREACT constructor value
REACTIVE_RESERVES = 45_000_000_000_000_000  # 0.045 lREACT via depositTo
EXECUTOR_RESERVES = 50_000_000_000_000    # 0.00005 ETH via depositTo

BRIDGE_ABI = [
    {"inputs": [{"type": "address"}, {"type": "uint32"}, {"type": "bytes"}],
     "name": "depositETHTo", "outputs": [], "stateMutability": "payable", "type": "function"},
]
FAUCET_ABI = [
    {"inputs": [{"type": "address"}], "name": "request", "outputs": [],
     "stateMutability": "payable", "type": "function"},
]
VAULT_ABI_MIN = [
    {"inputs": [{"type": "address"}], "name": "setExecutor", "outputs": [],
     "stateMutability": "nonpayable", "type": "function"},
]
REACTIVE_ABI_MIN = [
    {"inputs": [{"type": "address"}], "name": "setRecipient", "outputs": [],
     "stateMutability": "nonpayable", "type": "function"},
]


def main():
    acct, wallet = load_acct()
    b, l, s = base(), lasna(), sep()
    d = load_deployment()
    d["deployer"] = wallet
    steps = d.setdefault("steps", {})
    contracts = d.setdefault("contracts", {})

    print(f"wallet {wallet}")
    print(f"base ETH {b.eth.get_balance(wallet) / ETH:.8f} | lasna lREACT {l.eth.get_balance(wallet) / ETH:.8f}"
          f" | sep ETH {s.eth.get_balance(wallet) / ETH:.8f}")

    # 1) Bridge Sepolia ETH to Base Sepolia (documented correct bridge).
    if "bridge" not in steps:
        before = b.eth.get_balance(wallet)
        hx, _ = call_tx(s, acct, L1_BRIDGE, BRIDGE_ABI, "depositETHTo",
                        [wallet, 200000, b""], value=BRIDGE_ETH)
        steps["bridge"] = {"tx": hx, "eth": "0.002", "from_chain": "Ethereum Sepolia",
                           "to_chain": "Base Sepolia", "bridge": L1_BRIDGE}
        save_deployment(d)
        print("bridge tx:", hx)
        after = poll_balance(b, wallet, before + BRIDGE_ETH - 10 ** 12, timeout=900, label="bridged ETH")
        print(f"bridge landed. base ETH now {after / ETH:.8f}")
    else:
        print("bridge: done", steps["bridge"]["tx"])

    # 2) Reactive faucet: ETH on Base Sepolia -> lREACT on Lasna (100:1).
    if "faucet" not in steps:
        # If the bridge deposit has not landed yet, wait for it: the faucet
        # spend must not be attempted from the pre-bridge balance.
        need = FAUCET_ETH + 250_000_000_000_000
        if b.eth.get_balance(wallet) < need:
            print("waiting for bridged ETH to land before faucet...")
            poll_balance(b, wallet, need, timeout=1800, label="bridged ETH for faucet")
        before = l.eth.get_balance(wallet)
        hx, _ = call_tx(b, acct, FAUCET, FAUCET_ABI, "request", [wallet], value=FAUCET_ETH)
        steps["faucet"] = {"tx": hx, "sent_eth": "0.0014", "expected_lreact": "0.14", "faucet": FAUCET}
        save_deployment(d)
        print("faucet tx:", hx)
        after = poll_balance(l, wallet, before + 130_000_000_000_000_000, timeout=900, label="faucet lREACT")
        steps["faucet"]["lasna_balance_after"] = str(after / ETH)
        save_deployment(d)
        print(f"faucet landed. lasna lREACT now {after / ETH:.8f}")
    else:
        print("faucet: done", steps["faucet"]["tx"])

    lasna_gas_price = max(l.eth.gas_price, 100 * 10 ** 9)

    # 3) DipVault on Base Sepolia (agent = wallet).
    if "DipVault" not in contracts:
        addr, hx, gas = deploy_contract(b, acct, "DipVault", [wallet])
        contracts["DipVault"] = {"chain": "Base Sepolia", "chainId": 84532, "address": addr,
                                 "deploy_tx": hx, "deploy_gas": gas}
        save_deployment(d)
        print("DipVault:", addr, hx)
    vault = contracts["DipVault"]["address"]

    # 4) PriceFeed on Base Sepolia (agent = wallet).
    if "PriceFeed" not in contracts:
        addr, hx, gas = deploy_contract(b, acct, "PriceFeed", [wallet])
        contracts["PriceFeed"] = {"chain": "Base Sepolia", "chainId": 84532, "address": addr,
                                  "deploy_tx": hx, "deploy_gas": gas}
        save_deployment(d)
        print("PriceFeed:", addr, hx)
    feed = contracts["PriceFeed"]["address"]

    # 5) DipPilotReactive on Lasna (recipient wired later), with lREACT value.
    if "DipPilotReactive" not in contracts:
        addr, hx, gas = deploy_contract(l, acct, "DipPilotReactive", [feed, wallet, "0x0000000000000000000000000000000000000000"],
                                        value=REACTIVE_VALUE, legacy_gas_price=lasna_gas_price)
        contracts["DipPilotReactive"] = {"chain": "Reactive Lasna", "chainId": 5318007, "address": addr,
                                         "deploy_tx": hx, "deploy_gas": gas,
                                         "constructor_value_lreact": "0.005"}
        save_deployment(d)
        print("DipPilotReactive:", addr, hx)
    reactive = contracts["DipPilotReactive"]["address"]

    # 6) DipExecutor on Base Sepolia.
    if "DipExecutor" not in contracts:
        addr, hx, gas = deploy_contract(b, acct, "DipExecutor", [CALLBACK_PROXY, reactive, vault])
        contracts["DipExecutor"] = {"chain": "Base Sepolia", "chainId": 84532, "address": addr,
                                    "deploy_tx": hx, "deploy_gas": gas, "callback_proxy": CALLBACK_PROXY}
        save_deployment(d)
        print("DipExecutor:", addr, hx)
    executor = contracts["DipExecutor"]["address"]

    # 7) Wire: vault.setExecutor(executor).
    if "setExecutor" not in steps:
        hx, _ = call_tx(b, acct, vault, VAULT_ABI_MIN, "setExecutor", [executor])
        steps["setExecutor"] = {"tx": hx}
        save_deployment(d)
        print("setExecutor:", hx)

    # 8) Wire: reactive.setRecipient(executor) on Lasna.
    if "setRecipient" not in steps:
        hx, _ = call_tx(l, acct, reactive, REACTIVE_ABI_MIN, "setRecipient", [executor],
                        legacy_gas_price=lasna_gas_price)
        steps["setRecipient"] = {"tx": hx}
        save_deployment(d)
        print("setRecipient:", hx)

    # 9) Fund reactive reserves via SYSTEM.depositTo on Lasna.
    if "fundReactive" not in steps:
        hx, _ = call_tx(l, acct, SYSTEM, PAYABLE_ABI, "depositTo", [reactive],
                        value=REACTIVE_RESERVES, legacy_gas_price=lasna_gas_price)
        steps["fundReactive"] = {"tx": hx, "lreact": "0.045"}
        save_deployment(d)
        print("fundReactive:", hx)

    # 10) Fund executor reserves via proxy depositTo on Base Sepolia.
    if "fundExecutor" not in steps:
        hx, _ = call_tx(b, acct, CALLBACK_PROXY, PAYABLE_ABI, "depositTo", [executor],
                        value=EXECUTOR_RESERVES)
        steps["fundExecutor"] = {"tx": hx, "eth": "0.00005"}
        save_deployment(d)
        print("fundExecutor:", hx)

    # Final state.
    r_debt, r_res = debt_and_reserves(l, SYSTEM, reactive)
    e_debt, e_res = debt_and_reserves(b, CALLBACK_PROXY, executor)
    r_bal = l.eth.get_balance(reactive)
    state = {
        "reactive_debt_wei": r_debt, "reactive_reserves_wei": r_res,
        "reactive_balance_wei": r_bal, "reactive_coverage_wei": r_res + r_bal,
        "executor_debt_wei": e_debt, "executor_reserves_wei": e_res,
        "wallet_base_eth": str(b.eth.get_balance(wallet) / ETH),
        "wallet_lasna_lreact": str(l.eth.get_balance(wallet) / ETH),
        "checked_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }
    d["post_deploy_state"] = state
    save_deployment(d)
    print("post-deploy state:", state)
    assert r_debt == 0 and e_debt == 0, "debt must be 0 on both sides"
    print("DEPLOYMENT COMPLETE")


if __name__ == "__main__":
    main()
