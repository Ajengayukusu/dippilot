# DipPilot

AI-guided dip buying, enforced by the chain itself.

DipPilot is an autonomous dip-buying vault built for the Reactive Omni
Buildathon, track "Reactive Meets AI". An off-chain AI agent reads the real
ETH price, asks an LLM where the dip is worth buying, and writes that
decision on-chain: a trigger price, a buy amount, and its own written
rationale. From that moment the agent can go offline. A reactive contract
watches every on-chain price post, and the moment the price touches the
trigger, a callback executes the buy from the user's vault and records it
on-chain. AI decides. Reactive enforces. No keeper, no cron, no bot to
keep alive.

- Live dashboard: https://ajengayukusu.github.io/dippilot/
- Demo video: see `demo-video.mp4` in this repository (script in
  `demo-video-script.md`)
- Full build record: `build-log.md` · Machine-readable evidence:
  `deployment.json`, `logs/loops.json`

## How it works

1. The user deposits ETH into DipVault (Base Sepolia) once.
2. The AI agent (Python, `scripts/agent.py`) fetches ETH/USD from
   CoinGecko, reads its current strategy back from the vault, and asks an
   LLM (OpenRouter) for a decision: set a trigger and amount, or wait.
3. The decision is persisted on-chain with `setStrategy`, rationale
   included. Anyone can audit what the AI decided and why.
4. Price ticks are posted on-chain to PriceFeed. DipPilotReactive (Lasna)
   is subscribed to those posts and requests a callback for each one.
5. DipExecutor receives the callback through the official Reactive
   callback proxy and asks DipVault to evaluate the price against the
   stored strategy. Buy, or skip with the reason recorded on-chain.

Prices are USD cents as integers everywhere: $1,500.00 is 150000.

## The AI agent

- The AI is a real neural network model deciding at runtime. In the
  proven runs the model was `~recursive/flint-latest:free` served through
  OpenRouter, prompted for a JSON decision (action, trigger, amount,
  one-sentence rationale). The LLM answered in all three decision runs;
  the decision records are in `logs/`.
- The agent keeps no private database. At startup it reads its current
  strategy back from DipVault (`getStrategy`) before deciding. Its
  memory is the chain. Run 2's startup log (`logs/agent-decide-run2.txt`)
  shows it reading run 1's strategy from the chain first.
- Every LLM output is validated and clamped before it can touch the
  chain: trigger between 90 and 99.5 percent of spot, amount between
  0.00003 and 0.00012 ETH and at most 80 percent of the vault balance.
  (In run 3 the model proposed 0.00006 ETH and the clamp wrote
  0.000048 ETH, exactly 80 percent of the 0.00006 ETH balance.)
- If the LLM is unreachable or returns invalid output, a deterministic
  rule applies instead (trigger at 97 percent of spot) and the on-chain
  rationale is labeled "Rule-based fallback". An LLM rationale is never
  fabricated. The fallback did not trigger in the proven runs.
- The agent is a one-shot process: after `decide` writes the strategy,
  it exits. Enforcement after that point involves no agent process.

## Why this fits Reactive

- Persistent state: the strategy (trigger, amount, rationale, timestamp)
  lives in DipVault storage, readable by anyone at any time. If every
  local file were deleted, the strategy and the full purchase history
  would still be on-chain.
- Keeperless enforcement: proven live with the agent process fully
  stopped (Loop C below). The strategy was written, the agent exited, a
  plain script posted the dip, and the buy still executed.
- Stateful, long-horizon agent: the strategy persists across agent
  restarts because it is read back from the chain, so the AI's rule
  outlives any single session of the agent itself.
- Honest reach: deployed and tested on Base Sepolia with Lasna as the
  reactive layer. The same subscribe-and-callback pattern extends to the
  other chains Reactive watches; multi-chain support is not claimed
  beyond what was tested.

## Contracts

All four are Sourcify verified with exact_match on creation and runtime
bytecode.

| Contract | Chain | Address | Links |
|---|---|---|---|
| DipVault | Base Sepolia (84532) | 0xc6F159313b0bDd20a0d3a8FE298c1786CDfab8b6 | [Blockscout](https://base-sepolia.blockscout.com/address/0xc6F159313b0bDd20a0d3a8FE298c1786CDfab8b6) · [Sourcify](https://repo.sourcify.dev/contracts/full_match/84532/0xc6F159313b0bDd20a0d3a8FE298c1786CDfab8b6/) |
| PriceFeed | Base Sepolia (84532) | 0x84363681f91b95448F98c5646AbeF8d19888c5Ca | [Blockscout](https://base-sepolia.blockscout.com/address/0x84363681f91b95448F98c5646AbeF8d19888c5Ca) · [Sourcify](https://repo.sourcify.dev/contracts/full_match/84532/0x84363681f91b95448F98c5646AbeF8d19888c5Ca/) |
| DipPilotReactive | Reactive Lasna (5318007) | 0xa47e6C620EF4FAAFb4ec2f0499ca39F682FbF76b | [Reactscan](https://lasna.reactscan.net/address/0xa47e6C620EF4FAAFb4ec2f0499ca39F682FbF76b) · [Sourcify](https://repo.sourcify.dev/contracts/full_match/5318007/0xa47e6C620EF4FAAFb4ec2f0499ca39F682FbF76b/) |
| DipExecutor | Base Sepolia (84532) | 0x0f933ac6b7A43339C7DC5cCf3373C189842dF8E7 | [Blockscout](https://base-sepolia.blockscout.com/address/0x0f933ac6b7A43339C7DC5cCf3373C189842dF8E7) · [Sourcify](https://repo.sourcify.dev/contracts/full_match/84532/0x0f933ac6b7A43339C7DC5cCf3373C189842dF8E7/) |

Callback proxy (Base Sepolia): 0x476F44b11F5C942c58f4c8E3d0300E5710743585.
Reactive system contract (Lasna): 0x8888888888888888888888888888888888888888.
Built with reactive-lib-omni v0.1.0 (Reactive Network), Solidity 0.8.29.

## Live proof: five full reactive loops

Latency is measured in block timestamps between the price post and the
callback on Base Sepolia. The demo account deposited 0.0003 ETH into the
vault first (tx
0x26969eb675ab7347b60117e23ae9acfa0060cb5e7c2fdd14f0c82082809969f0).

Strategy writes that set up the loops, all readable on-chain:

| Write | Source | Trigger | Amount | Tx |
|---|---|---|---|---|
| Run 1 | LLM | $1,500.00 | 0.00012 ETH | 0xba60c1cb8c1e23c6f6978a83cc6e05f7c585813c1cb0565c40b39a6926e80020 |
| Run 2 | LLM | $1,500.00 | 0.00012 ETH | 0xf765f6dc5c07c2bcf0da720af787ace660e25fcd0c031be2d780207417639466 |
| Loop D setup | Manual override, labeled on-chain | $1,500.00 | 0.0005 ETH | 0xb66ae942a7c92887df0cc40715bab9250bac3817465dea30a04ec496ac11ab49 |
| Run 3 (current) | LLM | $1,511.62 | 0.000048 ETH | 0x30a5a352520c68c58c190ef1002ef94098a9423352ba4f750d27f2a241e1ba54 |

Run 1 rationale, stored on-chain: "Set a buy trigger at 1500 dollars to
enter on a dip using the available vault balance."
Run 3 rationale, stored on-chain: "Set trigger at 95 percent of current
price and use the available vault balance for the buy amount."

### Loop A · price above the trigger, no buy · latency 1 s

- Price post ($1,560.00): 0x4ea06e6e85cbe4c92aa72d49bc3e98cc23df088a850deffe78531f724021e5ec
- Reactive (Lasna): 0x9b8a920eebe7f5007db966606725cfb6fd12a0ad7143a2eccddf9422b363ba41
- Callback: 0xd783792ea6e5f880030a27c4fe28bf50f3c7459f749b0784c69fda36a9a07823
- Outcome: `PurchaseSkipped`, reason "price above trigger". No buy.

### Loop B · the dip, buy executes · latency 0 s (same block second)

- Price post ($1,490.00): 0xb28cfcf0863338a9d4e660909916ea7045ec894345b123fc4b7281f00e56dd47
- Reactive (Lasna): 0xb21dde08d61b68ce4bf9761d040c2c2f1ec3311b33cf451f1de59387038ceba1
- Callback: 0x3a8e4b02df2098115a135bd49fb488b2042a73001663b102bc9efce2faa10485
- Outcome: `PurchaseMade`, dip 2, 0.00012 ETH recorded at $1,490.00.

### Loop C · offline enforcement · latency 2 s

The centerpiece. At 02:46:23 UTC on 4 Dec 2026 the agent persisted its
strategy (run 2 above) and the agent process exited with code 0. Its last
log line reads "agent process exiting now; enforcement is keeperless
from here" (`logs/agent-decide-run2.txt`). Ten seconds later a separate
plain script with no strategy logic (`scripts/post_tick.py`) posted the
dip price. No agent process existed at any point in this loop, and the
buy still executed.

- Price post ($1,475.00): 0xd6bde8083f437da7c7b5aa4745de4f8ee143b1a659a6c87344d715226b09130c
- Reactive (Lasna): 0x074922d47410cbdd8afd03109c5f8c9c6c6cd63749557fa2667659eb42517ed3
- Callback: 0xbe82f9a5bccfb3f4ae9076ba4ade6d1d655bcb602071e15b5dfbd31abfb8cba1
- Outcome: `PurchaseMade`, dip 3, 0.00012 ETH recorded at $1,475.00.

### Loop D · balance too small, skipped on-chain · latency 2 s

- Price post ($1,480.00): 0x20238ba9285fe370d8d04e8602915090f748db04a2e552dff9fadf10100e8f71
- Reactive (Lasna): 0xf86b91d6d960d552b6f027ad14f950e5cfe5c57723ac3e8f8ef1ba11600ef016
- Callback: 0x1897483bf3104162ccab75f190f85cd277722367019b0359bb290b3892465212
- Outcome: `PurchaseSkipped`, reason "insufficient balance" (the manual
  strategy asked for 0.0005 ETH against a remaining balance of
  0.00006 ETH).

### Loop E · the real market price, buy executes · latency 1 s

Added 5 Dec 2026. This time the posted price is not a chosen demo
number: the live ETH price was fetched from CoinGecko at 06:42:07 UTC
($1,402.94, 24h change -10.68 percent) and posted exactly as fetched,
140294 cents, under the standing $1,511.62 trigger set by run 3. The
chain enforced the stored strategy at the real market price. The full
record is in `logs/loop_e_result.json`.

- Price post ($1,402.94): 0x078dba8cc9c60cfd1b76338b752d3837d80677ae06a755c19300cd77ecd3bcb0
- Reactive (Lasna): 0xc149e01bced2dc08adc91f166e0563e546215c76522e0ab6a6f80e3483072aa1
- Callback: 0x92a91a3b03a8dd5b41e1fcee18b524491e283b02417424dccac95d4a89038403
- Outcome: `PurchaseMade`, dip 5, 0.000048 ETH recorded at $1,402.94.

Vault state after the loops, re-read from the chain: 5 records, 3 bought
(0.00012 ETH each in Loops B and C, 0.000048 ETH in Loop E), 2 skipped,
available balance 0.000012 ETH, recorded dip positions 0.000288 ETH,
vault contract balance exactly 0.0003 ETH, debt 0 on both the reactive
and the executor side.

## Dashboard

The dashboard in `docs/` (live at
https://ajengayukusu.github.io/dippilot/) reads everything from the
chain at runtime: the current AI strategy with its rationale, the
latest posted price, the vault ledger, and the full purchase history
with the skip reasons recorded on-chain. Nothing on it is hardcoded
except the historical loop proof links. Enter any address to inspect
its own vault position; the demo account is prefilled.

## Tests

```bash
forge test   # 45 passed, 0 failed, 5 suites
```

The suites cover the price feed (agent-only posting), the vault
(deposits, strategy writes, buy and skip paths, dip sequencing), the
reactive contract (subscription, payload shape, guards, silent
filtering), the executor (proxy and sender guards), and a full local
loop from price post to callback to vault outcome.

## Running the agent

```bash
python scripts/agent.py status     # balances and the on-chain strategy
python scripts/agent.py deposit 0.0003
python scripts/agent.py decide     # price, LLM decision, setStrategy, exit
python scripts/post_tick.py 147500 "Loop C"   # plain price post + observer
```

The agent reads its OpenRouter credential from the environment or the
registered connector at runtime. No key is stored in this repository.

## Honest scope notes

- On testnet, prices are posted by the project's own agent to
  PriceFeed; there is no trustless oracle in this demo flow. The
  enforcement that follows each post is fully on-chain and keeperless,
  which is the part this entry exists to prove.
- A buy is an on-chain accounting record: the buy amount moves from
  the user's available balance into the user's recorded dip position
  at the posted price. No DEX swap is performed on testnet.
- DipVault is fully per-user: strategies, balances, positions, and
  history are all keyed by user. DipPilotReactive watches one demo
  account (the project wallet) through a constructor parameter; the
  scaling path is one reactive contract per watched account.
- The LLM is a free-tier OpenRouter model. The agent validates and
  clamps every output, and the labeled rule-based fallback exists for
  the day the model does not answer.

## Repository layout

- `src/` the four contracts
- `test/` Foundry tests, 45 passing, including a full-loop simulation
- `scripts/` deployment, the AI agent, the tick poster, state tools
- `docs/` the live dashboard (GitHub Pages)
- `logs/` agent decision records and loop evidence
- `deployment.json` addresses, transactions, funding, Sourcify results
- `build-log.md` the complete build record, both phases
- `claims-check.md` every public claim mapped to its primary source
