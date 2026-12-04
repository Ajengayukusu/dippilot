// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";

/// @title DipPilotReactive - DipPilot's reactive contract on Lasna (chain 5318007).
/// @notice Subscribes to `PricePosted` from PriceFeed on Base Sepolia. On every
///         price post it requests a callback (Omni `requestCallbackV_1_0`) to
///         DipExecutor on Base Sepolia, which asks DipVault to evaluate the
///         watched user's AI strategy at that price. The chain keeps enforcing
///         the AI's rule even while the agent is offline: keeperless by design.
/// @dev Omni pattern only. Filtering in `react()` is done by silently
///      returning, never by reverting. The first payload argument is reserved:
///      the network overwrites it with this contract's address, so we pass
///      `address(0)` as the placeholder. Phase 1 watches a single demo user
///      (the project wallet); the vault itself is fully per-user, and the
///      watched account is a constructor parameter, so one reactive contract
///      per account is the documented scaling path.
contract DipPilotReactive is AbstractReactive {
    // -------------------------------------------------------------- constants

    uint256 public constant ORIGIN_CHAIN_ID = 84532; // Base Sepolia
    uint256 public constant DESTINATION_CHAIN_ID = 84532; // Base Sepolia
    uint64 public constant CALLBACK_GAS_LIMIT = 1_000_000;

    /// @notice topic0 of `PricePosted(uint256,uint256)`.
    uint256 public constant PRICE_TOPIC0 = uint256(keccak256("PricePosted(uint256,uint256)"));

    // ----------------------------------------------------------------- errors

    error NotOwner(address caller);
    error ZeroAddress();

    // ----------------------------------------------------------------- events

    event RecipientSet(address indexed executor);
    event CallbackRequested(address indexed user, uint256 priceUsdCents, address indexed recipient);

    // ------------------------------------------------------------------ state

    address public immutable owner;
    /// @notice PriceFeed contract on Base Sepolia whose posts we watch.
    address public immutable feed;
    /// @notice The account whose AI strategy is enforced on each price post.
    address public immutable watchedUser;
    /// @notice Callback recipient on Base Sepolia (DipExecutor). Settable by
    ///         the owner because of the deployment order: this contract is
    ///         deployed first, the executor second (it needs this address as
    ///         its immutable callback sender), then the recipient is wired here.
    address public executor;

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    /// @param feedOnBase_     PriceFeed address on Base Sepolia.
    /// @param watchedUser_    The demo user's address (strategy owner).
    /// @param executorOnBase_ DipExecutor address on Base Sepolia; may be
    ///                         `address(0)` at deploy time and set later via
    ///                         `setRecipient`.
    constructor(address feedOnBase_, address watchedUser_, address executorOnBase_) payable {
        if (feedOnBase_ == address(0) || watchedUser_ == address(0)) revert ZeroAddress();
        owner = msg.sender;
        feed = feedOnBase_;
        watchedUser = watchedUser_;
        // forge-lint: disable-next-line(missing-zero-check)
        executor = executorOnBase_; // may intentionally be address(0) until setRecipient()

        SYSTEM.subscribe(
            ORIGIN_CHAIN_ID,
            feedOnBase_,
            PRICE_TOPIC0,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE
        );
    }

    /// @notice Set/update the callback recipient (DipExecutor). Owner only.
    function setRecipient(address executor_) external onlyOwner {
        if (executor_ == address(0)) revert ZeroAddress();
        executor = executor_;
        emit RecipientSet(executor_);
    }

    /// @inheritdoc IReactive
    /// @dev Signature uses `calldata` to match `IReactive` in reactive-lib-omni
    ///      v0.1.0.
    function react(LogRecord calldata log_) external onlySystem {
        // Silent filtering: return, never revert, on anything that is not
        // exactly the price event we subscribed to.
        if (log_.chainId != ORIGIN_CHAIN_ID) return;
        if (log_.contractAddress != feed) return;
        if (log_.topic0 != PRICE_TOPIC0) return;
        if (log_.data.length < 64) return;
        address recipient = executor;
        if (recipient == address(0)) return;

        // PricePosted data: word 0 = priceUsdCents, word 1 = timestamp.
        (uint256 priceUsdCents,) = abi.decode(log_.data, (uint256, uint256));

        bytes memory payload = abi.encodeWithSignature(
            "executeBuy(address,address,uint256)",
            address(0), // placeholder, overwritten with this contract's address
            watchedUser,
            priceUsdCents
        );

        // Emitted before the external call; if the call reverts, the whole
        // transaction (and this event) is rolled back, so the log stays truthful.
        emit CallbackRequested(watchedUser, priceUsdCents, recipient);

        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: DESTINATION_CHAIN_ID,
                recipient: recipient,
                gasLimit: CALLBACK_GAS_LIMIT,
                payload: payload
            })
        );
    }

    /// @notice Settle any outstanding debt to the system contract from this
    ///         contract's own balance (AbstractPayer plumbing). Permissionless
    ///         by design: it can only ever pay this contract's own debt.
    function coverDebt() external {
        _coverDebt();
    }
}
