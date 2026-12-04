# DipPilot Build Log, Phase 1

Project: DipPilot, an AI-guided dip-buying vault.
Event: Reactive Omni Buildathon (DoraHacks), track "Reactive Meets AI".
Phase 1 scope: contracts, AI agent, tests, testnet deployment, live on-chain
loops, Sourcify verification. Dashboard, video, and BUIDL are Phase 2.
Built: 4 December 2026. All value movements are testnet only.

## Concept

An off-chain AI agent reads the real ETH price, asks an LLM for a dip-buying
decision (trigger price, buy amount, written rationale), and persists that
strategy on-chain. A reactive contract on Lasna subscribes to on-chain price
posts. When a posted price touches the AI-set trigger, the reactive contract
requests a callback and an executor on Base Sepolia records the purchase in
the vault at that price. The chain keeps enforcing the AI's rule even while
the agent is offline. AI decides, Reactive enforces, keeperless.

## Architecture

| Contract | Chain | Role |
|---|---|---|
| DipVault | Base Sepolia (84532) | Per-user ETH deposits, on-chain AI strategy store, purchase recording, withdraw anytime |
| PriceFeed | Base Sepolia (84532) | Agent-only price posts emitting `PricePosted` |
| DipPilotReactive | Reactive Lasna (5318007) | Subscribes to `PricePosted`, requests callbacks via the Omni system contract |
| DipExecutor | Base Sepolia (84532) | Callback receiver (official callback proxy), forwards to `DipVault.recordPurchase` |

Price representation: USD cents as a uint256 integer everywhere (contracts,
agent, tests). Example: $1,598.30 is 159830.

Key mechanics, mirrored from the proven BillPilot stack:
- Reactive library: Reactive-Network/reactive-lib-omni v0.1.0 at commit
  3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8, Solidity 0.8.29.
- System contract (Omni): 0x8888888888888888888888888888888888888888.
  Subscription in the reactive constructor; callbacks via
  `requestCallbackV_1_0`; the first payload argument is a placeholder that
  the network overwrites with the reactive contract address.
- Callback proxy (Base Sepolia): 0x476F44b11F5C942c58f4c8E3d0300E5710743585.
  The executor enforces both `onlyServiceProvider` and `onlyCallbackSender`.
- Deployment order: DipVault and PriceFeed, then DipPilotReactive (recipient
  unset), then DipExecutor, then wiring (`DipVault.setExecutor`,
  `DipPilotReactive.setRecipient`), then reserve funding via `depositTo`.
- The buy decision lives in the vault, where the strategy and balance live:
  buy only when posted price <= trigger and balance >= buy amount. Every
  outcome is recorded: `PurchaseMade`, or `PurchaseSkipped` with a reason
  string ("price above trigger", "insufficient balance", "no active
  strategy"). Skips never revert.

## Tests

`forge test`: 45 passed, 0 failed, 5 suites.
- PriceFeedTest (6): agent-only posting, zero price rejected, latest values.
- DipVaultTest (20): deposits, receive, withdraw paths, agent-only strategy
  writes with rationale storage, executor-only recordPurchase, buy at and
  below trigger, skips above trigger / insufficient balance / no strategy,
  dip id sequencing, strategy updates taking effect.
- DipPilotReactiveTest (13): subscription recorded by a mocked system
  contract etched at the real system address, topic constant matches the
  feed event, callback payload shape, onlySystem guard, silent filtering of
  wrong topic / chain / contract / short data, recipient wiring, coverDebt.
- DipExecutorTest (4): proxy and sender guards, zero-address checks.
- DipFullLoopTest (2): full local loop, price post to react to injected
  callback to vault outcome, for both the buy path and the skip paths.

## Deployment (all txs from the project wallet, testnet only)

Funding chain:
- Bridge: 0.002 ETH from Ethereum Sepolia to Base Sepolia via the official
  L1StandardBridge 0xfd0Bf71F60660E2f608ed56e1659C450eB113120,
  tx 0x277f4db28dc88e1c0be42e00bdc4f950a26e34c0df1455a604991364c8937764.
- Faucet: 0.0014 ETH to the Reactive faucet contract
  0x2afaFD298b23b62760711756088F75B7409f5967 `request(address)`,
  tx 0x50d669134a427d2345e22e7d738a48ff773280c6e1ba56bf64c7e71e493d07f8,
  credited 0.14 lREACT on Lasna (100:1).

Contracts (Sourcify: exact_match on creation and runtime for all four):
- DipVault: 0xc6F159313b0bDd20a0d3a8FE298c1786CDfab8b6
  deploy tx 0x1e7bf25ff2b5969cd9e857062c7e3295c4dfca109498395ab29e5698e8d3c2b0
- PriceFeed: 0x84363681f91b95448F98c5646AbeF8d19888c5Ca
  deploy tx 0x80a6e038f65c9ac2e7929cc9c8b7a3da9f67f4eb2fbcc9b30030b4bb52510eba
- DipPilotReactive: 0xa47e6C620EF4FAAFb4ec2f0499ca39F682FbF76b
  deploy tx 0x375f61ff6126f69c7ef2a303129240194e55e7b4c96b2d7e747fc5433b0170bd,
  constructor value 0.005 lREACT
- DipExecutor: 0x0f933ac6b7A43339C7DC5cCf3373C189842dF8E7
  deploy tx 0xf9665d9fbb7618ea433633a6effde50495466f660551c726f047937e572258a9

Wiring: `DipVault.setExecutor`
tx 0x6ad144917ccc012c48f0db659f124846a50531ec1a46a5d01eac032d7eee336b;
`DipPilotReactive.setRecipient`
tx 0xba5e2df7e0c9dad7178a08cac23e91e3154148b08279dd9182f32a43f062c2e8.
Reserve funding: reactive `depositTo` 0.045 lREACT
tx 0xfa5cb1475be7f94f53662162db69311d8417eed74296454db146a1cc9aa82941;
executor `depositTo` 0.00005 ETH
tx 0xd228d8e1cf4d22ad1cfe74480c43cd5e4dc884004cec56689200ff149ec4a1c6.
Vault deposit by the demo user: 0.0003 ETH,
tx 0x26969eb675ab7347b60117e23ae9acfa0060cb5e7c2fdd14f0c82082809969f0.

## The AI agent (scripts/agent.py)

- Startup: reads the current strategy back from DipVault on-chain
  (`getStrategy`) and logs it. The agent keeps no private database and no
  local strategy state; the chain is its only memory.
- Price: CoinGecko public API (no key), ETH/USD plus 24h change.
- Decision: OpenRouter chat completion (free tier model
  ~recursive/flint-latest:free in these runs), prompted for a JSON decision
  with trigger, amount, and a one-sentence rationale. Outputs are validated
  and clamped (trigger 90 to 99.5 percent of spot, amount 0.00003 to
  0.00012 ETH and at most 80 percent of the vault balance).
- Fallback: if the LLM is unreachable or returns invalid output, a
  deterministic rule applies (trigger at 97 percent of spot) and the
  rationale is labeled "Rule-based fallback" on-chain. An LLM rationale is
  never fabricated. The fallback was implemented and unit-reviewed but did
  not trigger in these runs; all three decision runs reached the LLM.
- Persistence: `setStrategy` writes trigger, amount, timestamp, and the
  rationale string to DipVault, emitting `StrategySet`. Anyone can read the
  AI's current rule and its reasoning at any time.
- The agent is a one-shot process: after `decide` writes the strategy, it
  exits. Enforcement after that point involves no agent process at all.

Strategy writes during Phase 1:
1. LLM run 1: trigger 150000 cents, 0.00012 ETH,
   tx 0xba60c1cb8c1e23c6f6978a83cc6e05f7c585813c1cb0565c40b39a6926e80020,
   rationale: "Set a buy trigger at 1500 dollars to enter on a dip using the
   available vault balance." (spot at decision time $1,592.55, 24h -4.06%)
2. LLM run 2 (Loop C setup): trigger 150000 cents, 0.00012 ETH,
   tx 0xf765f6dc5c07c2bcf0da720af787ace660e25fcd0c031be2d780207417639466.
   The startup log of this run shows the agent reading run 1's strategy back
   from the chain before deciding.
3. Manual override (Loop D setup): trigger 150000 cents, 0.0005 ETH,
   tx 0xb66ae942a7c92887df0cc40715bab9250bac3817465dea30a04ec496ac11ab49,
   labeled as a manual demo override in its rationale.
4. LLM run 3 (final state): trigger 151162 cents, 0.000048 ETH,
   tx 0x30a5a352520c68c58c190ef1002ef94098a9423352ba4f750d27f2a241e1ba54,
   rationale: "Set trigger at 95 percent of current price and use the
   available vault balance for the buy amount."

## Live loops (evidence in logs/loops.json)

Latency is measured in block timestamps between the price post and the
callback on Base Sepolia, the same method used for BillPilot.

### Loop A, above trigger, no buy
- Strategy: trigger 150000 cents, amount 0.00012 ETH (LLM run 1).
- Price post 156000 cents:
  0x4ea06e6e85cbe4c92aa72d49bc3e98cc23df088a850deffe78531f724021e5ec
- Reactive tx (Lasna):
  0x9b8a920eebe7f5007db966606725cfb6fd12a0ad7143a2eccddf9422b363ba41
- Callback tx:
  0xd783792ea6e5f880030a27c4fe28bf50f3c7459f749b0784c69fda36a9a07823
- Outcome: `PurchaseSkipped`, reason "price above trigger". No PurchaseMade.
  Latency 1 s.

### Loop B, at the dip, buy executes
- Price post 149000 cents:
  0xb28cfcf0863338a9d4e660909916ea7045ec894345b123fc4b7281f00e56dd47
- Reactive tx (Lasna):
  0xb21dde08d61b68ce4bf9761d040c2c2f1ec3311b33cf451f1de59387038ceba1
- Callback tx:
  0x3a8e4b02df2098115a135bd49fb488b2042a73001663b102bc9efce2faa10485
- Outcome: `PurchaseMade`, dip id 2, 0.00012 ETH at 149000 cents.
  Latency 0 s by block timestamps (same block second).

### Loop C, offline enforcement (agent fully stopped)
- 02:46:23 UTC: LLM run 2 persists the strategy on-chain
  (tx 0xf765f6dc...9466 above) and the agent process exits with code 0.
  The log line "agent process exiting now; enforcement is keeperless from
  here" is the last line of logs/agent-decide-run2.txt.
- 02:46:33 UTC: a separate plain script with no strategy logic,
  scripts/post_tick.py, posts the dip price 147500 cents:
  0xd6bde8083f437da7c7b5aa4745de4f8ee143b1a659a6c87344d715226b09130c
- Reactive tx (Lasna):
  0x074922d47410cbdd8afd03109c5f8c9c6c6cd63749557fa2667659eb42517ed3
- Callback tx:
  0xbe82f9a5bccfb3f4ae9076ba4ade6d1d655bcb602071e15b5dfbd31abfb8cba1
- Outcome: `PurchaseMade`, dip id 3, 0.00012 ETH at 147500 cents.
  Latency 2 s. No agent process existed at any point in this loop.

### Loop D, insufficient balance skip (bonus)
- Manual strategy with amount 0.0005 ETH against a remaining balance of
  0.00006 ETH (setup tx above).
- Price post 148000 cents:
  0x20238ba9285fe370d8d04e8602915090f748db04a2e552dff9fadf10100e8f71
- Reactive tx (Lasna):
  0xf86b91d6d960d552b6f027ad14f950e5cfe5c57723ac3e8f8ef8ef1ba11600ef016
- Callback tx:
  0x1897483bf3104162ccab75f190f85cd277722367019b0359bb290b3892465212
- Outcome: `PurchaseSkipped`, reason "insufficient balance". Latency 2 s.

Vault history after the loops: 4 records, dip ids 1 to 4, two bought
(0.00012 ETH each), two skipped. Available balance 0.00006 ETH, recorded dip
positions 0.00024 ETH, vault contract balance exactly 0.0003 ETH.

## Debt discipline

Each loop costs 0.0127312 lREACT from the reactive contract's reserves, the
same constant observed on BillPilot. Four loops (0.0509248 lREACT) exceeded
the initial 0.05 lREACT coverage, and a debt of 0.0057972 lREACT accrued
after Loop D. It was cleared immediately with two `depositTo` top-ups:
0.02 lREACT, tx 0xecadf74e4762202be15b140b5701b3c6c7961959676e155d801800240d880478,
and 0.005 lREACT, tx 0xcf587d97ca85919500a3182fafd84f06a97b20e93aa3c2101d06a2ea833561df.
Final state: debt 0 on both sides, reactive coverage 0.0242028 lREACT
(reserves 0.0192028 plus contract balance 0.005), executor reserves
0.0000434979176 ETH, executor debt 0.

## What Reactive highlights, and where DipPilot proves it

These points come from Reactive's own outreach to builders (ambassador DM,
@Garcia_Capital, recruiting for this buildathon). DipPilot was built to
demonstrate each one literally:

1. Persistent state. The AI strategy (trigger price, buy amount, rationale,
   timestamp) lives on-chain in DipVault and is readable by anyone at any
   time via `getStrategy`. The agent keeps no private database; if every
   local file were deleted, the strategy and the full purchase history
   would still be on-chain. Proof: the strategy writes and history above,
   all readable from the deployed vault.
2. Keeperless enforcement while the agent is offline. Loop C: the strategy
   was written at 02:46:23 UTC, the agent process exited, and ten seconds
   later a plain script with no strategy logic posted the dip price. The
   reactive callback still executed the buy (dip id 3). No keeper, no
   cron, no agent process.
3. Stateful, long-horizon agent. The strategy persists across agent
   restarts because it is read back from the chain at startup. Proof: the
   startup log of LLM run 2 (logs/agent-decide-run2.txt) shows the agent
   reading run 1's trigger, amount, and rationale from DipVault before
   making its next decision.
4. Cross-chain reach, stated honestly. This Phase 1 build was deployed and
   tested only on Base Sepolia (origin and destination) with Lasna as the
   reactive layer. The same pattern, one subscription plus callbacks,
   extends to the other chains Reactive watches; we do not claim
   multi-chain support we did not test.

## Honest scope notes

- Prices on testnet are posted by the project's own agent to PriceFeed;
  there is no trustless oracle in this demo flow. The enforcement that
  follows each post is fully on-chain and keeperless, which is the part
  this entry exists to prove.
- A "buy" is an on-chain accounting record: the buy amount moves from the
  user's available vault balance into the user's recorded dip position at
  the posted price. No DEX swap is performed on testnet.
- DipVault is fully per-user (strategies, balances, positions, history are
  all keyed by user). DipPilotReactive watches one demo account (the
  project wallet) via a constructor parameter; the documented scaling path
  is one reactive contract per watched account.
- The LLM used is a free-tier OpenRouter model. The agent validates and
  clamps every LLM output before it can touch the chain, and falls back to
  a labeled deterministic rule if the LLM is unavailable.

## Shared wallet observation

During this run, other transactions from the same project wallet that are
not part of DipPilot appeared on Base Sepolia (extra faucet requests of
0.0012 and 0.0006 ETH, additional contract deployments, a 0.0005 ETH
depositTo to the callback proxy, and calls to a vault-like contract at
0x2c444D58, around 02:43 to 02:45 UTC): a sibling agent process was
evidently building another project from the same wallet at the same time.
DipPilot's own state was re-verified independently after the run (vault
contract ETH exactly 0.0003, debts 0 on both sides, all four loop records
exact), so wallet-level balance deltas do not reconcile to DipPilot
activity alone, and no DipPilot asset was affected.

## Files

- src/: PriceFeed.sol, DipVault.sol, DipPilotReactive.sol, DipExecutor.sol
- test/: PriceFeed.t.sol, DipVault.t.sol, DipPilotReactive.t.sol,
  DipExecutor.t.sol (includes the full-loop simulation), mocks/
- scripts/: deploy.py (resumable deployment), agent.py (the AI agent),
  post_tick.py (plain tick poster and loop observer), observe.py,
  final_state.py (read-only state dump), common_dp.py (helpers)
- logs/: agent decision records, agent run logs, loops.json (loop evidence)
- deployment.json: addresses, txs, funding, loops, Sourcify results

## Phase 2, publication (4 Dec 2026)

- Dashboard built in docs/index.html (editorial broadsheet identity, see
  design-history.md), reads all state live from Base Sepolia. Playwright QA
  at 390x844, 768x1024, 1440x900: zero console errors, rendered values
  matched a fresh on-chain read exactly. Screenshots in qa/.
- Public repo published: https://github.com/Ajengayukusu/dippilot via the
  Git Data API (gh_push.py), tree identical to the local commit. GitHub
  Pages enabled (source main /docs); build status "built" for the publish
  commit. The sandbox proxy cannot render github.io, so the live Pages
  render was verified on the byte-identical local copy.
- Demo video produced locally: demo-video.mp4, 118.83 s, 1920x1080,
  en-US-AvaNeural at +13 percent, small burned captions (BillPilot v3
  style). Scenes: title card, the real agent run 1 log, the live dashboard,
  proof cards for the Loop A, B, and C callbacks generated from live
  Blockscout API records, an offline-enforcement card for Loop C, end card.
  Frame-by-frame QA passed after three blank card scenes (webfont hang
  through the proxy) were rebuilt on local font stacks and re-recorded.
- BUIDL text pack in buidl-texts.md (not submitted; awaiting Ajeng's
  approval of the exact texts).
- Claims check in claims-check.md. It caught and fixed: loop hashes in
  buidl-texts.md that had been transcribed from a summary instead of
  logs/loops.json (regenerated from the file, re-audited to zero
  mismatches), and a duplicated character pair in the Loop D reactive hash
  in README.md and docs/index.html.
