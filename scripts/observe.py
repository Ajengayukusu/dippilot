"""Loop observer: given a price-post tx, collect the full reactive chain.

Finds, with block timestamps:
  - the PricePosted tx on Base Sepolia (given),
  - the react() tx on Lasna (via the reactive contract's CallbackRequested log),
  - the callback tx on Base Sepolia (via the vault's PurchaseMade /
    PurchaseSkipped log, which only the callback can produce).
Latency is measured in block timestamps, the same method BillPilot used.
"""
import time

from web3 import Web3

VAULT_EVENTS_ABI = [
    {"anonymous": False, "inputs": [
        {"indexed": True, "name": "user", "type": "address"},
        {"indexed": False, "name": "priceUsdCents", "type": "uint256"},
        {"indexed": False, "name": "amountWei", "type": "uint256"},
        {"indexed": False, "name": "dipId", "type": "uint256"}],
     "name": "PurchaseMade", "type": "event"},
    {"anonymous": False, "inputs": [
        {"indexed": True, "name": "user", "type": "address"},
        {"indexed": False, "name": "priceUsdCents", "type": "uint256"},
        {"indexed": False, "name": "reason", "type": "string"}],
     "name": "PurchaseSkipped", "type": "event"},
]
REACTIVE_EVENTS_ABI = [
    {"anonymous": False, "inputs": [
        {"indexed": True, "name": "user", "type": "address"},
        {"indexed": False, "name": "priceUsdCents", "type": "uint256"},
        {"indexed": True, "name": "recipient", "type": "address"}],
     "name": "CallbackRequested", "type": "event"},
]


def _scan_logs(contract, event_name, from_block, to_block, chunk=2000):
    ev = getattr(contract.events, event_name)
    out = []
    b = from_block
    while b <= to_block:
        end = min(b + chunk - 1, to_block)
        try:
            out.extend(ev().get_logs(from_block=b, to_block=end))
        except Exception:
            # Some RPCs cap log ranges; shrink the window and retry once.
            mid = (b + end) // 2
            out.extend(ev().get_logs(from_block=b, to_block=mid))
            out.extend(ev().get_logs(from_block=mid + 1, to_block=end))
        b = end + 1
    return out


def wait_for_outcome(b, l, vault_addr, reactive_addr, price_tx, timeout=420, lasna_start=None):
    """Poll both chains until the vault records an outcome for this tick."""
    price_rcpt = b.eth.wait_for_transaction_receipt(price_tx, timeout=120)
    price_block = price_rcpt["blockNumber"]
    price_ts = b.eth.get_block(price_block)["timestamp"]
    if lasna_start is None:
        lasna_start = l.eth.block_number

    vault = b.eth.contract(address=vault_addr, abi=VAULT_EVENTS_ABI)
    reactive = l.eth.contract(address=reactive_addr, abi=REACTIVE_EVENTS_ABI)

    deadline = time.time() + timeout
    outcome = None
    reactive_info = None
    while time.time() < deadline:
        head_b = b.eth.block_number
        for name in ("PurchaseMade", "PurchaseSkipped"):
            logs = _scan_logs(vault, name, price_block, head_b)
            if logs:
                lg = logs[-1]
                outcome = (name, lg)
                break
        if outcome:
            break
        if reactive_info is None:
            head_l = l.eth.block_number
            rlogs = _scan_logs(reactive, "CallbackRequested", lasna_start, head_l)
            if rlogs:
                lg = rlogs[-1]
                blk = l.eth.get_block(lg["blockNumber"])
                reactive_info = {"tx": lg["transactionHash"].hex(), "block": lg["blockNumber"],
                                 "timestamp": blk["timestamp"]}
        time.sleep(6)

    if not outcome:
        raise TimeoutError(f"no vault outcome within {timeout}s after price post {price_tx}")

    name, lg = outcome
    args = lg["args"]
    cb_tx = lg["transactionHash"].hex()
    cb_rcpt = b.eth.get_transaction_receipt(cb_tx)
    cb_ts = b.eth.get_block(cb_rcpt["blockNumber"])["timestamp"]

    if reactive_info is None:
        # Recovery path: the react() tx may predate our scan window (e.g. the
        # observer was restarted). Search a trailing window and match by the
        # posted price and by timestamp (not after the callback).
        head_l = l.eth.block_number
        posted_price = int(args["priceUsdCents"])
        rlogs = _scan_logs(reactive, "CallbackRequested", max(0, head_l - 60000), head_l)
        best = None
        for lg2 in rlogs:
            if int(lg2["args"]["priceUsdCents"]) != posted_price:
                continue
            blk = l.eth.get_block(lg2["blockNumber"])
            if blk["timestamp"] <= cb_ts and (best is None or blk["timestamp"] > best["timestamp"]):
                best = {"tx": lg2["transactionHash"].hex(), "block": lg2["blockNumber"],
                        "timestamp": blk["timestamp"]}
        reactive_info = best

    result = {
        "outcome": name,
        "price_post_tx": price_tx if price_tx.startswith("0x") else "0x" + price_tx,
        "price_post_block": price_block,
        "price_post_timestamp": price_ts,
        "reactive": reactive_info,
        "callback_tx": cb_tx if cb_tx.startswith("0x") else "0x" + cb_tx,
        "callback_block": cb_rcpt["blockNumber"],
        "callback_timestamp": cb_ts,
        "latency_seconds_block_ts": cb_ts - price_ts,
        "event_args": {k: (str(v) if isinstance(v, int) else v) for k, v in args.items()},
    }
    return result
