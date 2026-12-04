// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title PriceFeed - DipPilot's on-chain price poster on Base Sepolia (chain 84532).
/// @notice The off-chain AI agent reads the real ETH/USD price from a public API
///         and posts it here. Each post emits `PricePosted`, the event
///         DipPilotReactive (on Lasna) subscribes to. Prices are USD cents as
///         integers: $1,598.30 is posted as 159830. This single scaling rule is
///         used consistently by the contracts, the agent, and the tests.
/// @dev Honest scope note: on testnet the price is posted by the project's own
///      agent (there is no trustless oracle for this demo flow). The reactive
///      enforcement that follows each post is fully on-chain and keeperless.
contract PriceFeed {
    // ----------------------------------------------------------------- errors

    error NotAgent(address caller);
    error ZeroPrice();

    // ----------------------------------------------------------------- events

    /// @notice The event DipPilotReactive subscribes to. Both fields are
    ///         non-indexed, so they arrive ABI-encoded in the log data:
    ///         word 0 = priceUsdCents, word 1 = timestamp.
    event PricePosted(uint256 priceUsdCents, uint256 timestamp);

    // ------------------------------------------------------------------ state

    /// @notice The only address allowed to post prices (the AI agent wallet).
    address public immutable agent;

    uint256 public latestPriceUsdCents;
    uint256 public latestTimestamp;
    uint256 public postCount;

    constructor(address agent_) {
        agent = agent_ == address(0) ? msg.sender : agent_;
    }

    /// @notice Post the latest ETH/USD price, in USD cents.
    function postPrice(uint256 priceUsdCents) external {
        if (msg.sender != agent) revert NotAgent(msg.sender);
        if (priceUsdCents == 0) revert ZeroPrice();
        latestPriceUsdCents = priceUsdCents;
        latestTimestamp = block.timestamp;
        postCount++;
        emit PricePosted(priceUsdCents, block.timestamp);
    }
}
