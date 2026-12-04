# DipPilot demo video script

Format: 1920x1080, narration by a young adult female voice
(en-US-AvaNeural, edge-tts, rate +13 percent), captions small at the
bottom of the frame. Total runtime under 3 minutes. Every figure in
this script is taken from logs/loops.json, logs/agent-decide-*.json,
and deployment.json.

## Segment 1 · Title card

Visual: DipPilot title card (project name, track).

Narration: "This is DipPilot, an AI-guided dip-buying vault, built for
the Reactive Meets AI track of the Reactive Omni Buildathon. An AI
agent decides where the dip is worth buying. The chain itself enforces
that decision."

## Segment 2 · The agent reads the chain and the price

Visual: The agent's real run 1 log (logs/agent-decide-run1.txt) as a
terminal card.

Narration: "The agent starts by reading its current strategy back from
the chain. It holds no private database. It fetches the live ether
price from CoinGecko: one thousand five hundred ninety-two dollars and
fifty-five cents, down four point zero six percent in twenty-four
hours. Then it asks a language model for a decision."

## Segment 3 · The decision lands on-chain

Visual: The live dashboard, the standing order and the rationale.

Narration: "The model answers with a trigger, an amount, and its own
written rationale: set a buy trigger at fifteen hundred dollars to
enter on a dip using the available vault balance. The agent writes that
strategy into the DipVault contract, rationale included, where anyone
can read it. Then the agent exits. From here, enforcement is
keeperless."

## Segment 4 · Loop A, above the trigger

Visual: proof card rendered from the live Blockscout API record of the Loop A callback transaction
0xd783792ea6e5f880030a27c4fe28bf50f3c7459f749b0784c69fda36a9a07823.

Narration: "A price of one thousand five hundred sixty dollars is
posted on-chain, above the trigger. The reactive contract on Lasna
sees the post and requests a callback. The vault records a skip, with
the reason written on-chain: price above trigger. Nothing is bought,
and the decision is public."

## Segment 5 · Loop B, the dip buys

Visual: proof card rendered from the live Blockscout API record of the Loop B callback transaction
0x3a8e4b02df2098115a135bd49fb488b2042a73001663b102bc9efce2faa10485.

Narration: "Next, the dip: one thousand four hundred ninety dollars,
below the trigger. Inside the same block second, the callback executes
the buy, and 0.00012 ether is recorded as a dip position at one
thousand four hundred ninety dollars."

## Segment 6 · Loop C, offline enforcement

Visual: Offline enforcement card (the three timestamps), then
proof card rendered from the live Blockscout API record of the Loop C callback transaction
0xbe82f9a5bccfb3f4ae9076ba4ade6d1d655bcb602071e15b5dfbd31abfb8cba1.

Narration: "Now the proof that matters. In a later run, the agent
writes its strategy on-chain, and its process exits completely. Ten
seconds later, a plain script with no strategy logic posts a dip price
of one thousand four hundred seventy-five dollars. No agent is running
anywhere. Two seconds later, the chain still executes the buy."

## Segment 7 · End card

Visual: End card (outcomes summary, author).

Narration: "Four outcomes now sit on-chain: two buys, and two skips
with their reasons recorded, and zero debt on either side. DipPilot.
The AI decides, Reactive enforces, and the rule outlives the agent.
Built by Ajeng Ayu Kusuma Wardani."
