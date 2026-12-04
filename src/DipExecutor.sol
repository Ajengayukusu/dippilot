// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {DipVault} from "./DipVault.sol";

/// @title DipExecutor - DipPilot's callback receiver on Base Sepolia (chain 84532).
/// @notice Receives callbacks from DipPilotReactive (Lasna) via the official
///         Reactive callback proxy for Base Sepolia
///         (0x476F44b11F5C942c58f4c8E3d0300E5710743585) and asks DipVault to
///         evaluate the user's AI strategy at the posted price.
/// @dev Omni callback pattern: BOTH guards are required on the handler:
///      `onlyServiceProvider` (msg.sender must be the callback proxy) and
///      `onlyCallbackSender(reactive_)` (the first payload argument, which the
///      Reactive Network overwrites with the reactive contract's address, must
///      be our DipPilotReactive). The expected reactive address is immutable
///      (inherited `_CALLBACK_SENDER`), so deployment order matters:
///      reactive first, then this executor, then `DipPilotReactive.setRecipient`.
contract DipExecutor is AbstractCallback {
    event BuyExecuted(address indexed reactive, address indexed user, uint256 priceUsdCents, bool bought);

    error ZeroAddress();

    /// @notice The vault this executor is authorised to record purchases on.
    DipVault public immutable vault;

    /// @param callbackProxy_    Base Sepolia callback proxy (cast to IPayable).
    /// @param reactiveContract_ Address of DipPilotReactive on Lasna.
    /// @param vault_            Deployed DipVault address on Base Sepolia.
    constructor(address callbackProxy_, address reactiveContract_, address vault_)
        payable
        AbstractCallback(IPayable(payable(callbackProxy_)), reactiveContract_)
    {
        if (callbackProxy_ == address(0) || reactiveContract_ == address(0) || vault_ == address(0)) {
            revert ZeroAddress();
        }
        vault = DipVault(payable(vault_));
    }

    /// @notice Callback handler invoked by the proxy.
    /// @dev The first parameter is a placeholder in the payload sent by the
    ///      reactive contract (it passes `address(0)`); the Reactive Network
    ///      overwrites the first 160 bits of the payload with the reactive
    ///      contract's own address before delivery, which is what
    ///      `onlyCallbackSender` authenticates.
    function executeBuy(address reactive_, address user, uint256 priceUsdCents)
        external
        onlyServiceProvider
        onlyCallbackSender(reactive_)
    {
        bool bought = vault.recordPurchase(user, priceUsdCents);
        emit BuyExecuted(reactive_, user, priceUsdCents, bought);
    }

    /// @notice Settle any outstanding debt to the callback proxy from this
    ///         contract's own balance (AbstractPayer plumbing). Permissionless
    ///         by design: it can only ever pay this contract's own debt to its
    ///         own service provider.
    function coverDebt() external {
        _coverDebt();
    }
}
