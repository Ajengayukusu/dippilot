# DipPilot, DoraHacks BUIDL text pack

Ready to paste. Do not edit the numbers; every one is traced in claims-check.md.
Corrected 4 Dec 2026: Loop A and Loop B hashes fixed from logs/loops.json, and a duplicated Architecture/Contracts/loops block removed. All links below are final.

## Project name

DipPilot

## Brief description

An AI-guided dip-buying vault on Base Sepolia. A live LLM agent reads the real ETH price, sets a trigger and amount, and stores its strategy and rationale on-chain. A Reactive contract on Lasna enforces it with no keeper, even with the agent offline.

Note: the original brief was 369 characters and the DoraHacks brief field caps at 256, so the version above (250 characters, approved by Ajeng 4 Dec 2026 with "bebas atur sebagus mungkin, seakurat mungkin") is the one stored on the BUIDL. The first submission stored only the first two sentences of the original; this compressed version replaces it and keeps the substance of all three original sentences.

## Track

Reactive Meets AI

## Full description

### The idea

Dip buying fails in practice for a boring reason: the buyer is not there when the dip happens. Bots need hosting, keepers need babysitting, and an AI agent that only lives in a process dies with the process. DipPilot splits the job in two. The AI does the thinking once and writes its decision where it cannot be lost: on-chain. The Reactive Network does the watching forever, for free, and enforces the decision the moment a price crosses it.

### The AI is a real model, deciding at runtime

DipPilot's agent (scripts/agent.py) is not a rule script with an AI label, and the AI did not merely write this code. On every run the agent:

1. Reads its own current strategy back from the DipVault contract, so the chain, not local memory, is its source of truth.
2. Fetches the live ETH/USD price and 24h change from CoinGecko (in the first proven run: $1,592.55, down 4.06 percent, against a vault balance of 0.0003 ETH).
3. Sends that market snapshot to a large language model served by OpenRouter (model ~recursive/flint-latest:free) and receives a structured decision: an action, a trigger price in USD, a buy amount in ETH, and a plain-English rationale.
4. Validates and clamps the decision against hard guardrails (trigger between 90 and 99.5 percent of spot, amount between 0.00003 and 0.00012 ETH and at most 80 percent of the vault balance), then writes the strategy and the rationale string into the DipVault contract on Base Sepolia.
5. Exits. Enforcement from that moment is keeperless.

The rationale is stored on-chain as text, so anyone can audit why the AI set the trigger it set. In the final proven run the model wrote: "Set trigger at 95 percent of current price and use the available vault balance for the buy amount." A rule-based fallback (97 percent of spot) exists for the case where the model is unreachable; it labels itself in the rationale when used, and in the proven runs it never fired, because the LLM answered all three runs.

### Why Reactive is the right home for this agent

The properties the Reactive team asks AI agents to lean on are exactly the ones DipPilot is built on, and each one is proven on-chain below:

- Persistent on-chain state. The strategy and its rationale live in the DipVault contract, readable by anyone and by the agent itself on its next run. The chain remembers, so the agent needs no database of its own.
- Keeperless enforcement while the agent is offline. After the strategy write, the agent process exits with the log line "agent process exiting now; enforcement is keeperless from here." Loop C below was executed after that exit, by the contracts alone.
- A stateful, long-horizon agent. The vault tracks a dip counter and a position that accumulate across every enforcement, so each decision builds on the full history the chain has kept.
- One reactive contract watching across networks. DipPilotReactive sits on Reactive Lasna and subscribes to price events emitted on Base Sepolia, reacting through the Reactive callback proxy without any server in between.

### Architecture

- DipVault (Base Sepolia): holds user funds, the AI strategy (trigger, amount, rationale), positions, and the append-only record of every purchase and skip. The strategy can only be written by the vault owner (the agent's key) and purchases can only be executed by the authorized executor.
- PriceFeed (Base Sepolia): the price-posting contract the reactive contract subscribes to. In this build the agent posts prices; see the honest scope section.
- DipPilotReactive (Reactive Lasna): a Reactive Network contract built on the reactive-lib abstract contract. It subscribes to PricePosted events from the PriceFeed on Base Sepolia (chain 84532) and requests a callback to the executor whenever a price arrives.
- DipExecutor (Base Sepolia): verifies that every callback arrives through the Reactive Network callback proxy, then applies the stored strategy in the vault: buy when the price is at or under the trigger and the balance covers it, otherwise record the skip with its reason.

The full loop is: price posted on Base Sepolia, reactive contract reacts on Lasna, callback lands on Base Sepolia through the official callback proxy, vault state changes. No server polls anything.

### Contracts (all Sourcify verified, exact match)

- DipVault, Base Sepolia: 0xc6F159313b0bDd20a0d3a8FE298c1786CDfab8b6
  https://base-sepolia.blockscout.com/address/0xc6F159313b0bDd20a0d3a8FE298c1786CDfab8b6
- PriceFeed, Base Sepolia: 0x84363681f91b95448F98c5646AbeF8d19888c5Ca
  https://base-sepolia.blockscout.com/address/0x84363681f91b95448F98c5646AbeF8d19888c5Ca
- DipPilotReactive, Reactive Lasna: 0xa47e6C620EF4FAAFb4ec2f0499ca39F682FbF76b
  https://lasna.reactscan.net/address/0xa47e6C620EF4FAAFb4ec2f0499ca39F682FbF76b
- DipExecutor, Base Sepolia: 0x0f933ac6b7A43339C7DC5cCf3373C189842dF8E7
  https://base-sepolia.blockscout.com/address/0x0f933ac6b7A43339C7DC5cCf3373C189842dF8E7

Reactive Network debt after all loops: 0 lREACT on the origin side and 0 on the destination side. Coverage left in the reactive contract: 0.0115035 lREACT.

### The AI strategy writes (all three by the live LLM)

- Run 1: trigger $1,500.00, buy 0.00012 ETH, rationale "Set a buy trigger at 1500 dollars to enter on a dip using the available vault balance."
  Tx: 0xba60c1cb8c1e23c6f6978a83cc6e05f7c585813c1cb0565c40b39a6926e80020
- Run 2: the same decision, persisted again before the offline loop.
  Tx: 0xf765f6dc5c07c2bcf0da720af787ace660e25fcd0c031be2d780207417639466
- Run 3 (the strategy live on-chain now): trigger $1,511.62, buy 0.000048 ETH, rationale "Set trigger at 95 percent of current price and use the available vault balance for the buy amount." The model proposed 0.00006 ETH; the guardrail clamped it to 80 percent of the remaining 0.00006 ETH balance.
  Tx: 0x30a5a352520c68c58c190ef1002ef94098a9423352ba4f750d27f2a241e1ba54

### Five live loops, proven on-chain

Latency is the block-timestamp difference between the price post on Base Sepolia and the callback transaction that changed vault state.

Loop A, skip, price above trigger. Posted $1,560.00 against a $1,500.00 trigger. The callback recorded PurchaseSkipped, reason "price above trigger".
- Price post: 0x4ea06e6e85cbe4c92aa72d49bc3e98cc23df088a850deffe78531f724021e5ec
- Reactive tx (Lasna): 0x9b8a920eebe7f5007db966606725cfb6fd12a0ad7143a2eccddf9422b363ba41
- Callback: 0xd783792ea6e5f880030a27c4fe28bf50f3c7459f749b0784c69fda36a9a07823
- Latency: 1 second

Loop B, buy. Posted $1,490.00, under the trigger. The callback recorded PurchaseMade, dip number 2, 0.00012 ETH.
- Price post: 0xb28cfcf0863338a9d4e660909916ea7045ec894345b123fc4b7281f00e56dd47
- Reactive tx (Lasna): 0xb21dde08d61b68ce4bf9761d040c2c2f1ec3311b33cf451f1de59387038ceba1
- Callback: 0x3a8e4b02df2098115a135bd49fb488b2042a73001663b102bc9efce2faa10485
- Latency: same block second as the post (0 seconds by block timestamp)

Loop C, buy, offline enforcement. The agent wrote its strategy at 02:46:23 UTC and exited. At 02:46:33 UTC a plain script with no strategy logic posted $1,475.00. The callback still executed the buy: PurchaseMade, dip number 3, 0.00012 ETH. No agent process existed anywhere in this loop.
- Price post: 0xd6bde8083f437da7c7b5aa4745de4f8ee143b1a659a6c87344d715226b09130c
- Reactive tx (Lasna): 0x074922d47410cbdd8afd03109c5f8c9c6c6cd63749557fa2667659eb42517ed3
- Callback: 0xbe82f9a5bccfb3f4ae9076ba4ade6d1d655bcb602071e15b5dfbd31abfb8cba1
- Latency: 2 seconds

Loop D, skip, insufficient balance. Strategy amount was set to 0.0005 ETH against a remaining balance of 0.00006 ETH (set up deliberately by the owner to exercise this path). Posted $1,480.00, under the trigger. The callback recorded PurchaseSkipped, reason "insufficient balance".
- Price post: 0x20238ba9285fe370d8d04e8602915090f748db04a2e552dff9fadf10100e8f71
- Reactive tx (Lasna): 0xf86b91d6d960d552b6f027ad14f950e5cfe5c57723ac3e8f8ef1ba11600ef016
- Callback: 0x1897483bf3104162ccab75f190f85cd277722367019b0359bb290b3892465212
- Latency: 2 seconds

Loop E, buy, the real market price. On 5 Dec 2026 the live ETH price was fetched from CoinGecko at 06:42:07 UTC ($1,402.94, down 10.68 percent in 24 hours) and posted exactly as fetched: 140294 cents, under the standing $1,511.62 trigger. The callback recorded PurchaseMade, dip number 5, 0.000048 ETH. The full record is in logs/loop_e_result.json.
- Price post: 0x078dba8cc9c60cfd1b76338b752d3837d80677ae06a755c19300cd77ecd3bcb0
- Reactive tx (Lasna): 0xc149e01bced2dc08adc91f166e0563e546215c76522e0ab6a6f80e3483072aa1
- Callback: 0x92a91a3b03a8dd5b41e1fcee18b524491e283b02417424dccac95d4a89038403
- Latency: 1 second

Final vault state: 0.0003 ETH deposited, 0.000288 ETH of recorded dip positions across dips 2, 3 and 5, 0.000012 ETH still available, every outcome recorded on-chain with its price and reason.

### Tests

45 automated tests in 5 Foundry suites cover the strategy lifecycle, both skip reasons, dip numbering, callback authentication, the reactive contract's log reaction, and a full mocked end-to-end loop. All pass with `forge test`.

### Honest scope

DipPilot runs on testnets (Base Sepolia and Reactive Lasna) with testnet funds. Prices are posted to the PriceFeed by the agent rather than pulled from a production oracle; the architecture takes any on-chain price source that emits an event. A "buy" is an on-chain accounting record in the vault (funds move from the user's available balance into a recorded position at the posted price), not a DEX swap. The dashboard watches one account; the vault itself is per-user by design.

### Links

- Code repository: https://github.com/Ajengayukusu/dippilot
- Live dashboard: https://ajengayukusu.github.io/dippilot/
- Demo video (under 3 minutes): https://www.youtube.com/watch?v=vkSfXU3iVUk
- Contracts: listed above with explorer links.

## Milestone text (max 254 characters)

Shipped DipPilot: an AI agent writes its dip-buying strategy and rationale on-chain, and a Reactive contract enforces it keeperlessly, proven by 5 live loops including a buy executed after the agent process exited.

