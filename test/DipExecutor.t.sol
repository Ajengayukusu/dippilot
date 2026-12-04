// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AbstractPayer} from "@reactive/src/base/AbstractPayer.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {PriceFeed} from "../src/PriceFeed.sol";
import {DipVault} from "../src/DipVault.sol";
import {DipPilotReactive} from "../src/DipPilotReactive.sol";
import {DipExecutor} from "../src/DipExecutor.sol";
import {MockSystemContract} from "./mocks/MockSystemContract.sol";

contract DipExecutorTest is Test {
    address internal constant BASE_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;

    DipVault internal vault;
    DipExecutor internal exec;
    address internal agent = makeAddr("agent");
    address internal reactiveAddr = makeAddr("reactive");
    address internal user = makeAddr("user");
    address internal stranger = makeAddr("stranger");

    function setUp() public {
        vault = new DipVault(agent);
        exec = new DipExecutor(BASE_PROXY, reactiveAddr, address(vault));
        vault.setExecutor(address(exec));
        vm.deal(user, 10 ether);
        vm.prank(user);
        vault.deposit{value: 1 ether}();
        vm.prank(agent);
        vault.setStrategy(user, 150000, 0.2 ether, "test rationale");
    }

    function test_ExecuteBuy_ViaProxyAndSender_Buys() public {
        vm.expectEmit(true, true, false, true, address(exec));
        emit DipExecutor.BuyExecuted(reactiveAddr, user, 149000, true);
        vm.prank(BASE_PROXY);
        exec.executeBuy(reactiveAddr, user, 149000);
        assertEq(vault.positionOf(user), 0.2 ether);
        assertEq(vault.balanceOf(user), 0.8 ether);
    }

    function test_ExecuteBuy_NotProxy_Reverts() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, stranger, BASE_PROXY));
        exec.executeBuy(reactiveAddr, user, 149000);
    }

    function test_ExecuteBuy_WrongSender_Reverts() public {
        vm.prank(BASE_PROXY);
        vm.expectRevert(
            abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, stranger, reactiveAddr)
        );
        exec.executeBuy(stranger, user, 149000);
    }

    function test_Constructor_ZeroChecks() public {
        vm.expectRevert(DipExecutor.ZeroAddress.selector);
        new DipExecutor(address(0), reactiveAddr, address(vault));
        vm.expectRevert(DipExecutor.ZeroAddress.selector);
        new DipExecutor(BASE_PROXY, address(0), address(vault));
        vm.expectRevert(DipExecutor.ZeroAddress.selector);
        new DipExecutor(BASE_PROXY, reactiveAddr, address(0));
    }
}

/// @notice End-to-end local simulation of the full DipPilot loop:
///         agent posts a price -> (recorded log) -> system calls react() ->
///         callback payload captured -> sender injected -> proxy delivers ->
///         executor asks the vault, which buys or skips per the AI strategy.
contract DipFullLoopTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    address internal constant BASE_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;

    PriceFeed internal feed;
    DipVault internal vault;
    DipPilotReactive internal reactive;
    DipExecutor internal exec;
    MockSystemContract internal sys;

    address internal agent = makeAddr("agent");
    address internal user = makeAddr("user");

    function setUp() public {
        MockSystemContract mock = new MockSystemContract();
        vm.etch(SYSTEM_ADDR, address(mock).code);
        sys = MockSystemContract(payable(SYSTEM_ADDR));

        feed = new PriceFeed(agent);
        vault = new DipVault(agent);
        // Deployment order: reactive first (recipient unset), executor second
        // (needs the reactive address), then wire recipient + executor.
        reactive = new DipPilotReactive(address(feed), user, address(0));
        exec = new DipExecutor(BASE_PROXY, address(reactive), address(vault));
        reactive.setRecipient(address(exec));
        vault.setExecutor(address(exec));

        vm.deal(user, 10 ether);
        vm.prank(user);
        vault.deposit{value: 1 ether}();
        vm.prank(agent);
        vault.setStrategy(user, 150000, 0.2 ether, "ETH down 4 percent in 24h, set trigger at 150000 cents");
    }

    /// @dev The network overwrites the first payload argument (bytes 16..35 of
    ///      the calldata: 4 selector + 12 padding) with the reactive address.
    function _injectSender(bytes memory payload, address sender) internal pure returns (bytes memory) {
        bytes20 b = bytes20(sender);
        for (uint256 i = 0; i < 20; ++i) {
            payload[16 + i] = b[i];
        }
        return payload;
    }

    function _runLoop(uint256 priceCents) internal {
        // 1) Agent posts a price on the origin (Base Sepolia side).
        vm.recordLogs();
        vm.prank(agent);
        feed.postPrice(priceCents);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(uint256(logs[0].topics[0]), reactive.PRICE_TOPIC0());

        // 2) The system contract delivers the log to the reactive contract.
        IReactive.LogRecord memory log = IReactive.LogRecord({
            chainId: 84532,
            contractAddress: address(feed),
            topic0: uint256(logs[0].topics[0]),
            topic1: 0,
            topic2: 0,
            topic3: 0,
            data: logs[0].data,
            blockNumber: block.number,
            opCode: 2,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });
        vm.prank(SYSTEM_ADDR);
        reactive.react(log);
        assertEq(sys.lastRecipient(), address(exec));

        // 3) The callback proxy delivers the payload, sender injected.
        bytes memory payload = _injectSender(sys.lastPayload(), address(reactive));
        vm.prank(BASE_PROXY);
        (bool ok, bytes memory err) = address(exec).call(payload);
        if (!ok) revert(string(err));
    }

    function test_FullLoop_AboveTrigger_SkipsThenBelow_Buys() public {
        _runLoop(155000); // above trigger 150000
        assertEq(vault.positionOf(user), 0);
        assertEq(vault.balanceOf(user), 1 ether);
        assertEq(vault.historyCount(user), 1);
        assertFalse(vault.getHistory(user)[0].bought);

        _runLoop(149500); // below trigger
        assertEq(vault.positionOf(user), 0.2 ether);
        assertEq(vault.balanceOf(user), 0.8 ether);
        assertEq(vault.historyCount(user), 2);
        assertTrue(vault.getHistory(user)[1].bought);
        assertEq(sys.callbackRequests(), 2);
    }

    function test_FullLoop_InsufficientBalance_Skips() public {
        // Drain most of the balance, then a below-trigger post must skip.
        vm.prank(user);
        vault.withdraw(0.9 ether);
        _runLoop(140000);
        assertEq(vault.positionOf(user), 0);
        assertEq(vault.balanceOf(user), 0.1 ether);
        assertEq(vault.historyCount(user), 1);
        assertFalse(vault.getHistory(user)[0].bought);
    }
}
