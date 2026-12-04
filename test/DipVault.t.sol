// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {DipVault} from "../src/DipVault.sol";

contract DipVaultTest is Test {
    DipVault internal vault;
    address internal agent = makeAddr("agent");
    address internal executor = makeAddr("executor");
    address internal user = makeAddr("user");
    address internal stranger = makeAddr("stranger");

    function setUp() public {
        vault = new DipVault(agent);
        vault.setExecutor(executor);
        vm.deal(user, 10 ether);
    }

    function _fund(uint256 amount) internal {
        vm.prank(user);
        vault.deposit{value: amount}();
    }

    function _setStrategy(uint256 triggerCents, uint256 buyWei) internal {
        vm.prank(agent);
        vault.setStrategy(user, triggerCents, buyWei, "test rationale");
    }

    // -------------------------------------------------------------- admin

    function test_OwnerAndAgentSet() public view {
        assertEq(vault.owner(), address(this));
        assertEq(vault.agent(), agent);
        assertEq(vault.executor(), executor);
    }

    function test_SetExecutor_OwnerOnly() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(DipVault.NotOwner.selector, stranger));
        vault.setExecutor(stranger);
    }

    function test_SetAgent_OwnerOnly_AndZeroRejected() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(DipVault.NotOwner.selector, stranger));
        vault.setAgent(stranger);
        vm.expectRevert(DipVault.ZeroAddress.selector);
        vault.setAgent(address(0));
    }

    // -------------------------------------------------------------- funds

    function test_Deposit_CreditsAndEmits() public {
        vm.expectEmit(true, false, false, true, address(vault));
        emit DipVault.Deposited(user, 1 ether);
        _fund(1 ether);
        assertEq(vault.balanceOf(user), 1 ether);
        assertEq(vault.totalDeposits(), 1);
    }

    function test_Deposit_ZeroReverts() public {
        vm.prank(user);
        vm.expectRevert(DipVault.ZeroDeposit.selector);
        vault.deposit{value: 0}();
    }

    function test_Receive_CreditsSender() public {
        vm.prank(user);
        (bool ok,) = address(vault).call{value: 0.5 ether}("");
        assertTrue(ok);
        assertEq(vault.balanceOf(user), 0.5 ether);
    }

    function test_Withdraw_Works() public {
        _fund(1 ether);
        vm.prank(user);
        vault.withdraw(0.4 ether);
        assertEq(vault.balanceOf(user), 0.6 ether);
        assertEq(user.balance, 9.4 ether);
    }

    function test_Withdraw_TooMuchReverts() public {
        _fund(0.5 ether);
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(DipVault.InsufficientBalance.selector, 1 ether, 0.5 ether));
        vault.withdraw(1 ether);
    }

    function test_Withdraw_ZeroReverts() public {
        vm.prank(user);
        vm.expectRevert(DipVault.ZeroAmount.selector);
        vault.withdraw(0);
    }

    // -------------------------------------------------------------- strategy

    function test_SetStrategy_AgentOnly_StoresRationale() public {
        vm.expectEmit(true, false, false, true, address(vault));
        emit DipVault.StrategySet(user, 155000, 0.1 ether, "ETH dipped 3 percent, buying the dip");
        vm.prank(agent);
        vault.setStrategy(user, 155000, 0.1 ether, "ETH dipped 3 percent, buying the dip");

        DipVault.Strategy memory s = vault.getStrategy(user);
        assertEq(s.triggerPriceUsdCents, 155000);
        assertEq(s.buyAmountWei, 0.1 ether);
        assertEq(s.updatedAt, block.timestamp);
        assertEq(s.rationale, "ETH dipped 3 percent, buying the dip");
    }

    function test_SetStrategy_NotAgentReverts() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(DipVault.NotAgent.selector, stranger));
        vault.setStrategy(user, 1, 1, "nope");
    }

    function test_SetStrategy_ZeroUserReverts() public {
        vm.prank(agent);
        vm.expectRevert(DipVault.ZeroAddress.selector);
        vault.setStrategy(address(0), 1, 1, "nope");
    }

    // -------------------------------------------------------------- recordPurchase

    function test_RecordPurchase_OnlyExecutor() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(DipVault.NotExecutor.selector, stranger));
        vault.recordPurchase(user, 100000);
    }

    function test_RecordPurchase_NoStrategy_Skips() public {
        _fund(1 ether);
        vm.expectEmit(true, false, false, true, address(vault));
        emit DipVault.PurchaseSkipped(user, 100000, "no active strategy");
        vm.prank(executor);
        bool bought = vault.recordPurchase(user, 100000);
        assertFalse(bought);
        assertEq(vault.balanceOf(user), 1 ether);
        assertEq(vault.historyCount(user), 1);
        DipVault.PurchaseRecord memory r = vault.getHistory(user)[0];
        assertEq(r.dipId, 1);
        assertFalse(r.bought);
        assertEq(r.amountWei, 0);
    }

    function test_RecordPurchase_AboveTrigger_Skips() public {
        _fund(1 ether);
        _setStrategy(150000, 0.2 ether);
        vm.expectEmit(true, false, false, true, address(vault));
        emit DipVault.PurchaseSkipped(user, 150001, "price above trigger");
        vm.prank(executor);
        bool bought = vault.recordPurchase(user, 150001);
        assertFalse(bought);
        assertEq(vault.balanceOf(user), 1 ether);
        assertEq(vault.positionOf(user), 0);
    }

    function test_RecordPurchase_AtTrigger_Buys() public {
        _fund(1 ether);
        _setStrategy(150000, 0.2 ether);
        vm.expectEmit(true, false, false, true, address(vault));
        emit DipVault.PurchaseMade(user, 150000, 0.2 ether, 1);
        vm.prank(executor);
        bool bought = vault.recordPurchase(user, 150000);
        assertTrue(bought);
        assertEq(vault.balanceOf(user), 0.8 ether);
        assertEq(vault.positionOf(user), 0.2 ether);
        DipVault.PurchaseRecord memory r = vault.getHistory(user)[0];
        assertTrue(r.bought);
        assertEq(r.priceUsdCents, 150000);
        assertEq(r.amountWei, 0.2 ether);
    }

    function test_RecordPurchase_BelowTrigger_Buys() public {
        _fund(0.5 ether);
        _setStrategy(150000, 0.2 ether);
        vm.prank(executor);
        bool bought = vault.recordPurchase(user, 149999);
        assertTrue(bought);
        assertEq(vault.balanceOf(user), 0.3 ether);
    }

    function test_RecordPurchase_InsufficientBalance_Skips() public {
        _fund(0.1 ether);
        _setStrategy(150000, 0.2 ether);
        vm.expectEmit(true, false, false, true, address(vault));
        emit DipVault.PurchaseSkipped(user, 140000, "insufficient balance");
        vm.prank(executor);
        bool bought = vault.recordPurchase(user, 140000);
        assertFalse(bought);
        assertEq(vault.balanceOf(user), 0.1 ether);
        assertEq(vault.positionOf(user), 0);
    }

    function test_RecordPurchase_DipIdsIncrement() public {
        _fund(1 ether);
        _setStrategy(150000, 0.1 ether);
        vm.startPrank(executor);
        vault.recordPurchase(user, 160000); // skip, above trigger, id 1
        vault.recordPurchase(user, 140000); // buy, id 2
        vault.recordPurchase(user, 140000); // buy, id 3
        vm.stopPrank();
        assertEq(vault.historyCount(user), 3);
        DipVault.PurchaseRecord[] memory h = vault.getHistory(user);
        assertEq(h[0].dipId, 1);
        assertEq(h[1].dipId, 2);
        assertEq(h[2].dipId, 3);
        assertEq(vault.positionOf(user), 0.2 ether);
        assertEq(vault.balanceOf(user), 0.8 ether);
    }

    function test_StrategyUpdate_TakesEffectOnNextRecord() public {
        _fund(1 ether);
        _setStrategy(150000, 0.1 ether);
        vm.prank(executor);
        vault.recordPurchase(user, 155000); // above old trigger: skip
        _setStrategy(160000, 0.1 ether);
        vm.prank(executor);
        bool bought = vault.recordPurchase(user, 155000); // below new trigger: buy
        assertTrue(bought);
    }
}
