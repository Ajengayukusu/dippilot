# DipPilot claims check

Every public claim in the README, the dashboard, the demo video (narration,
cards, captions), and buidl-texts.md, traced to its primary source. Checked
4 Dec 2026. Two transcription defects were found by this check and fixed
before publication; they are listed at the bottom as evidence the check ran.

## Identity and contracts

| Claim | Source |
|---|---|
| DipVault 0xc6F159313b0bDd20a0d3a8FE298c1786CDfab8b6, PriceFeed 0x84363681f91b95448F98c5646AbeF8d19888c5Ca, DipPilotReactive 0xa47e6C620EF4FAAFb4ec2f0499ca39F682FbF76b, DipExecutor 0x0f933ac6b7A43339C7DC5cCf3373C189842dF8E7 | deployment.json, contracts section; string-compared in README.md, buidl-texts.md, docs/index.html |
| All four contracts Sourcify verified, exact match | deployment.json verification fields; build-log.md Phase 1 |
| Callback proxy 0x476F44b11F5C942c58f4c8E3d0300E5710743585 | deployment.json, DipExecutor.callback_proxy |
| 45 tests, 5 Foundry suites, all passing | build-log.md Phase 1 (forge test output) |

## The AI agent

| Claim | Source |
|---|---|
| CoinGecko spot $1,592.55, 24h change -4.06 percent, vault balance 0.0003 ETH at decision time | logs, agent run 1 decision log (also shown verbatim on the video terminal card) |
| LLM via OpenRouter, model ~recursive/flint-latest:free, decided trigger $1,500 and amount 0.00012 ETH with rationale "Set a buy trigger at 1500 dollars to enter on a dip using the available vault balance." | agent run 1 decision log; strategy write tx 0xba60c1cb8c1e23c6f6978a83cc6e05f7c585813c1cb0565c40b39a6926e80020 (in deployment.json steps and logs) |
| Run 2 wrote the same strategy again, tx 0xf765f6dc5c07c2bcf0da720af787ace660e25fcd0c031be2d780207417639466 | logs, agent run 2; deployment.json steps |
| Run 3 (live strategy) trigger 151162 cents ($1,511.62), amount 0.000048 ETH, rationale "Set trigger at 95 percent of current price and use the available vault balance for the buy amount.", tx 0x30a5a352520c68c58c190ef1002ef94098a9423352ba4f750d27f2a241e1ba54 | logs, agent run 3; fresh on-chain read in Phase 2 (scripts/final_state.py output) matches: trigger 151162, amount 4.8e-05 ETH, updated_at 1796352719 |
| Model proposed 0.00006 ETH in run 3, clamped to 80 percent of the 0.00006 ETH balance = 0.000048 ETH | agent run 3 log (clamp note); scripts/agent.py clamp constants |
| Clamp ranges: trigger 90 to 99.5 percent of spot, amount 0.00003 to 0.00012 ETH and at most 80 percent of balance | scripts/agent.py source |
| Rule-based fallback (97 percent of spot) exists, labels itself, never fired in the proven runs | scripts/agent.py source; all three run logs show source = LLM |
| Agent reads its strategy back from the chain at startup | agent run logs, first line of each run ("strategy read from chain"); scripts/agent.py |
| Agent log line on exit: "agent process exiting now; enforcement is keeperless from here." | agent run logs, verbatim |

## The four loops (all values from logs/loops.json; hashes re-verified string by string)

| Claim | Source |
|---|---|
| Loop A: post $1,560.00, PurchaseSkipped, reason "price above trigger", latency 1 s | loops.json loop 1: outcome, event_args (priceUsdCents 156000, reason), latency_seconds_block_ts 1 |
| Loop A hashes: post 0x4ea06e6e85cbe4c92aa72d49bc3e98cc23df088a850deffe78531f724021e5ec, reactive 0x9b8a920eebe7f5007db966606725cfb6fd12a0ad7143a2eccddf9422b363ba41, callback 0xd783792ea6e5f880030a27c4fe28bf50f3c7459f749b0784c69fda36a9a07823 | loops.json loop 1 |
| Loop B: post $1,490.00, PurchaseMade dip 2, 0.00012 ETH, latency 0 s (same block second) | loops.json loop 2: event_args (dipId 2, amountWei 120000000000000), latency_seconds_block_ts 0 |
| Loop B hashes: post 0xb28cfcf0863338a9d4e660909916ea7045ec894345b123fc4b7281f00e56dd47, reactive 0xb21dde08d61b68ce4bf9761d040c2c2f1ec3311b33cf451f1de59387038ceba1, callback 0x3a8e4b02df2098115a135bd49fb488b2042a73001663b102bc9efce2faa10485 | loops.json loop 2 |
| Loop C: strategy written 02:46:23 UTC, agent exited (exit code 0), dip posted 02:46:33 UTC by scripts/post_tick.py, PurchaseMade dip 3, 0.00012 ETH, callback 02:46:35 UTC, latency 2 s | loops.json loop 3 plus its offline-enforcement evidence fields; build-log.md Phase 1; Blockscout API record for the callback (status ok, block 67152633, timestamp 2026-12-04T02:46:35Z, method deliverCallback) |
| Loop C hashes: post 0xd6bde8083f437da7c7b5aa4745de4f8ee143b1a659a6c87344d715226b09130c, reactive 0x074922d47410cbdd8afd03109c5f8c9c6c6cd63749557fa2667659eb42517ed3, callback 0xbe82f9a5bccfb3f4ae9076ba4ade6d1d655bcb602071e15b5dfbd31abfb8cba1 | loops.json loop 3 |
| Loop D: post $1,480.00, PurchaseSkipped, reason "insufficient balance", strategy amount 0.0005 ETH set by owner against a 0.00006 ETH balance, latency 2 s | loops.json loop 4: event_args (reason), latency_seconds_block_ts 2; manual strategy write tx 0xb66ae942a7c92887df0cc40715bab9250bac3817465dea30a04ec496ac11ab49 in deployment.json steps |
| Loop D hashes: post 0x20238ba9285fe370d8d04e8602915090f748db04a2e552dff9fadf10100e8f71, reactive 0xf86b91d6d960d552b6f027ad14f950e5cfe5c57723ac3e8f8ef1ba11600ef016, callback 0x1897483bf3104162ccab75f190f85cd277722367019b0359bb290b3892465212 | loops.json loop 4 |
| Latency definition: block-timestamp difference between the price post and the callback on Base Sepolia | loops.json field name latency_seconds_block_ts; stated in README and buidl-texts.md |
| Callback transactions delivered by the Reactive callback proxy with method deliverCallback | Blockscout API v2 for all three video-shown callbacks (to = 0x476F44b11F5C..., method deliverCallback, status ok), fetched live in Phase 2 |
| Reactive debt 0 on both sides; reactive coverage 0.0242028 lREACT; executor reserves 0.0000434979176 ETH | fresh on-chain read, Phase 2 (scripts/final_state.py) |
| Final vault state: balance 0.00006 ETH, position 0.00024 ETH, contract holds 0.0003 ETH, feed latest 148000, 4 posts | fresh on-chain read, Phase 2 (scripts/final_state.py) |

## Loop E (5 Dec 2026, all values from logs/loop_e_result.json)

Loop E was run a day after the first four loops to answer the one staging
critique the demo numbers invited: this time the posted price is the live
market price, fetched and posted as-is. The section supersedes the two
Phase 2 final-state rows above (coverage and vault state) wherever they
differ.

| Claim | Source |
|---|---|
| CoinGecko live price $1,402.94, 24h change -10.68 percent, fetched 2026-12-05T06:42:07Z | loop_e_result.json, coingecko: price_usd 1402.94, change_24h_pct -10.682866308827863, fetched_at 2026-12-05T06:42:07Z |
| Price posted exactly as fetched: 140294 cents | loop_e_result.json, posted_price_cents 140294; event_args priceUsdCents "140294" |
| Loop E: PurchaseMade, dip 5, 0.000048 ETH, latency 1 s | loop_e_result.json: outcome PurchaseMade, event_args (dipId "5", amountWei "48000000000000"), latency_seconds_block_ts 1 (post timestamp 1796452934, callback timestamp 1796452935) |
| Loop E hashes: post 0x078dba8cc9c60cfd1b76338b752d3837d80677ae06a755c19300cd77ecd3bcb0, reactive 0xc149e01bced2dc08adc91f166e0563e546215c76522e0ab6a6f80e3483072aa1, callback 0x92a91a3b03a8dd5b41e1fcee18b524491e283b02417424dccac95d4a89038403 | loop_e_result.json: price_post_tx, reactive.tx, callback_tx |
| Strategy unchanged by Loop E (trigger 151162 cents, amount 0.000048 ETH, run 3 rationale, updated_at 1796352719) | loop_e_result.json, final_state.strategy |
| New final vault state: balance 0.000012 ETH, position 0.000288 ETH, contract holds 0.0003 ETH, 5 history records, feed latest 140294, 5 posts | loop_e_result.json, final_state: vault_balance_eth 1.2e-05, vault_position_eth 0.000288, vault_contract_eth 0.0003, history_count 5, feed_posts 5, feed_latest_price_cents 140294 |
| Reactive debt 0 on both sides; reactive coverage 0.0115035 lREACT; executor reserves 0.0000418315694 ETH | loop_e_result.json, final_state: reactive_debt_wei 0, executor_debt_wei 0, reactive_coverage_lreact 0.0115035 (reserves 0.0065035 plus balance 0.005), executor_reserves_eth 4.18315694e-05 |
| Loop E wording identical in README.md, buidl-texts.md, docs/index.html, video/youtube-description.txt | string comparison of the three hashes and the figures 140294, $1,402.94, 0.000288, 0.000012 across all four files after the update |

## Dashboard (docs/index.html)

| Claim | Source |
|---|---|
| Standing order sentence, rationale, ledger numbers, chart points, and history rows are read live from Base Sepolia at page load | Playwright QA at 390x844, 768x1024, 1440x900: rendered values matched the fresh on-chain read exactly (trigger $1,511.62, amount 0.000048 ETH, rationale of run 3, balances 0.00006 / 0.00024 / 0.0003 ETH, 4 history rows with reasons "price above trigger" and "insufficient balance"), zero console errors; screenshots in qa/ |
| Skip reasons decoded from raw vault logs via the Blockscout API | docs/index.html source; PurchaseSkipped topic 0x314caa5d44eb4ac3cf3045ca875f62106521642a01b1ae2ac25a77914bfa88f0 recomputed as keccak256("PurchaseSkipped(address,uint256,string)") in this check |

## Video

| Claim | Source |
|---|---|
| Duration 118.83 s (1:58.8), under the 3 minute contest limit | ffprobe of demo-video.mp4 |
| Narration is en-US-AvaNeural at rate +13 percent | video/tts.py (voice and rate constants) |
| Every number spoken or shown matches loops.json and deployment.json | frame-by-frame inspection of 12 sampled frames plus all scene source cards; the three callback proof cards are generated from the Blockscout API records (video/cards/txdata.json) and loops.json event_args, not typed by hand |
| Captions small, one line, bottom of frame | burned with the BillPilot v3 style (FontSize 9, Bold 0, MarginV 28); verified in every sampled frame |
| End card: 4 outcomes, 2 buys, 2 skips, debt 0 | loops.json (4 loops, 2 PurchaseMade, 2 PurchaseSkipped); debt from the Phase 2 on-chain read |

## BUIDL pack

| Claim | Source |
|---|---|
| Milestone text is 214 characters, within the 254 limit | counted programmatically |
| Track named "Reactive Meets AI" | buidl-texts.md; official track name |
| No em dash character in README.md, buidl-texts.md, docs/index.html, narration texts, or cards | byte scan of all files (the only em dash in the tree was a sanitizer literal in scripts/agent.py, replaced with a unicode escape) |

## Defects found by this check and fixed

1. buidl-texts.md initially carried loop transaction hashes transcribed from
   a context summary; several differed from logs/loops.json (two were wrong
   from the tenth hex character, Loop D's were wrong wholesale). All twelve
   loop hashes were regenerated from logs/loops.json and re-audited: zero
   mismatches remain across README.md, buidl-texts.md, demo-video-script.md,
   docs/index.html, the video cards, and the narration texts.
2. README.md and docs/index.html carried the Loop D reactive hash with a
   duplicated character pair (67 hex characters). Replaced with the
   loops.json value 0xf86b91d6d960d552b6f027ad14f950e5cfe5c57723ac3e8f8ef1ba11600ef016.
3. The first assembly of the demo video contained three blank scenes (title,
   offline, end cards) because the card pages' webfont stylesheet hung
   through the sandbox proxy during recording. The cards were rebuilt on
   local font stacks, re-recorded, and the rebuilt video was re-checked
   frame by frame.

## Known verification limits

- The live GitHub Pages URL (https://ajengayukusu.github.io/dippilot/) could
  not be rendered from this sandbox: the Pages build status is "built" with
  no error via the GitHub API for the published commit, and the published
  docs/index.html blob is byte-identical to the locally QA-verified file,
  but github.io itself times out through the sandbox proxy. A live render
  from a normal browser remains to be confirmed.
- During the final hours the sandbox proxy intermittently stalled the
  Blockscout API call the dashboard uses for skip reasons; the full QA pass
  (all viewports, zero errors, values matched) was recorded before that
  congestion, and the on-chain data the page reads has not changed since.
