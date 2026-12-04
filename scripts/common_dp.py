"""Shared helpers for DipPilot deployment and agent scripts.

Self-contained on purpose: loads the project wallet from the same wallet file
BillPilot used, talks to Base Sepolia / Lasna / Ethereum Sepolia over public
RPC, and never prints or logs the private key.
"""
import json
import os
import time

from web3 import Web3
from eth_account import Account

BASE_RPC = "https://sepolia.base.org"
BASE_RPC_ALT = "https://base-sepolia-rpc.publicnode.com"
LASNA_RPC = "https://lasna-rpc.rnk.dev/"
SEP_RPC = "https://ethereum-sepolia-rpc.publicnode.com"

SYSTEM = "0x8888888888888888888888888888888888888888"  # Reactive system contract (Lasna)
CALLBACK_PROXY = "0x476F44b11F5C942c58f4c8E3d0300E5710743585"  # Base Sepolia
FAUCET = "0x2afaFD298b23b62760711756088F75B7409f5967"  # Reactive faucet (Base Sepolia)
L1_BRIDGE = "0xfd0Bf71F60660E2f608ed56e1659C450eB113120"  # L1StandardBridge (Sepolia)

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEPLOYMENT_PATH = os.path.join(PROJECT_DIR, "deployment.json")

PAYABLE_ABI = [
    {"inputs": [{"type": "address"}], "name": "debt", "outputs": [{"type": "uint256"}],
     "stateMutability": "view", "type": "function"},
    {"inputs": [{"type": "address"}], "name": "reserves", "outputs": [{"type": "uint256"}],
     "stateMutability": "view", "type": "function"},
    {"inputs": [{"type": "address"}], "name": "depositTo", "outputs": [],
     "stateMutability": "payable", "type": "function"},
]


def load_acct():
    path = os.path.expanduser("~/workspace/reactive-buildathon/.wallet.json")
    with open(path) as f:
        d = json.load(f)
    return Account.from_key(d["private_key"]), d["address"]


def w3(url):
    return Web3(Web3.HTTPProvider(url, request_kwargs={"timeout": 60}))


def base():
    return w3(BASE_RPC)


def lasna():
    return w3(LASNA_RPC)


def sep():
    return w3(SEP_RPC)


def send(w, acct, tx, legacy_gas_price=None):
    """Sign and broadcast; returns the 0x-prefixed tx hash."""
    tx.setdefault("from", acct.address)
    tx.setdefault("chainId", w.eth.chain_id)
    if "nonce" not in tx:
        tx["nonce"] = w.eth.get_transaction_count(acct.address, "pending")
    if legacy_gas_price is not None:
        tx["gasPrice"] = legacy_gas_price
        tx.pop("maxFeePerGas", None)
        tx.pop("maxPriorityFeePerGas", None)
    elif "gasPrice" not in tx and "maxFeePerGas" not in tx:
        tx["gasPrice"] = w.eth.gas_price
    signed = acct.sign_transaction(tx)
    h = w.eth.send_raw_transaction(signed.raw_transaction)
    hx = h.hex()
    return hx if hx.startswith("0x") else "0x" + hx


def wait(w, h, timeout=300):
    return w.eth.wait_for_transaction_receipt(h, timeout=timeout)


def load_deployment():
    if os.path.exists(DEPLOYMENT_PATH):
        with open(DEPLOYMENT_PATH) as f:
            return json.load(f)
    return {"project": "DipPilot", "contracts": {}, "steps": {}}


def save_deployment(d):
    with open(DEPLOYMENT_PATH, "w") as f:
        json.dump(d, f, indent=2)


def artifact(name):
    path = os.path.join(PROJECT_DIR, "out", f"{name}.sol", f"{name}.json")
    with open(path) as f:
        a = json.load(f)
    return a["abi"], a["bytecode"]["object"]


def deploy_contract(w, acct, name, args, value=0, legacy_gas_price=None, gas_pad=1.25):
    abi, bytecode = artifact(name)
    contract = w.eth.contract(abi=abi, bytecode=bytecode)
    tx = contract.constructor(*args).build_transaction(
        {"from": acct.address, "value": value, "nonce": w.eth.get_transaction_count(acct.address, "pending")}
    )
    est = w.eth.estimate_gas(tx)
    tx["gas"] = int(est * gas_pad)
    hx = send(w, acct, tx, legacy_gas_price=legacy_gas_price)
    rcpt = wait(w, hx)
    if rcpt["status"] != 1:
        raise RuntimeError(f"deploy {name} failed: {hx}")
    return rcpt["contractAddress"], hx, rcpt["gasUsed"]


def call_tx(w, acct, address, abi, fn, args, value=0, legacy_gas_price=None, gas_pad=1.3):
    c = w.eth.contract(address=address, abi=abi)
    tx = getattr(c.functions, fn)(*args).build_transaction(
        {"from": acct.address, "value": value, "nonce": w.eth.get_transaction_count(acct.address, "pending")}
    )
    est = w.eth.estimate_gas(tx)
    tx["gas"] = int(est * gas_pad)
    hx = send(w, acct, tx, legacy_gas_price=legacy_gas_price)
    rcpt = wait(w, hx)
    if rcpt["status"] != 1:
        raise RuntimeError(f"call {fn} on {address} failed: {hx}")
    return hx, rcpt


def debt_and_reserves(w, provider_addr, contract_addr):
    c = w.eth.contract(address=provider_addr, abi=PAYABLE_ABI)
    return c.functions.debt(contract_addr).call(), c.functions.reserves(contract_addr).call()


def poll_balance(w, addr, target_wei, timeout=600, label="balance"):
    start = time.time()
    while time.time() - start < timeout:
        b = w.eth.get_balance(addr)
        if b >= target_wei:
            return b
        time.sleep(15)
    raise TimeoutError(f"{label} did not reach {target_wei} within {timeout}s; last={w.eth.get_balance(addr)}")
