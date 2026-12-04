// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AbstractPayer} from "@reactive/src/base/AbstractPayer.sol";
import {PriceFeed} from "../src/PriceFeed.sol";
import {DipPilotReactive} from "../src/DipPilotReactive.sol";
import {MockSystemContract} from "./mocks/MockSystemContract.sol";

contract DipPilotReactiveTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 internal constant REACTIVE_IGNORE = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;

    PriceFeed internal feed;
    DipPilotReactive internal reactive;
    MockSystemContract internal sys; // the etched copy lives at SYSTEM_ADDR

    address internal agent = makeAddr("agent");
    address internal user = makeAddr("user");
    address internal executorAddr = makeAddr("executor");
    address internal stranger = makeAddr("stranger");

    function setUp() public {
        MockSystemContract mock = new MockSystemContract();
        vm.etch(SYSTEM_ADDR, address(mock).code);
        sys = MockSystemContract(payable(SYSTEM_ADDR));

        feed = new PriceFeed(agent);
        reactive = new DipPilotReactive(address(feed), user, executorAddr);
    }

    function _priceLog(uint256 priceCents) internal view returns (IReactive.LogRecord memory log) {
        log = IReactive.LogRecord({
            chainId: 84532,
            contractAddress: address(feed),
            topic0: uint256(keccak256("PricePosted(uint256,uint256)")),
            topic1: 0,
            topic2: 0,
            topic3: 0,
            data: abi.encode(priceCents, block.timestamp),
            blockNumber: 12345,
            opCode: 2,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });
    }

    // ----------------------------------------------------------- constructor

    function test_Constructor_SubscribesToPricePosts() public view {
        assertEq(sys.subscribeCalls(), 1);
        assertEq(sys.lastChainId(), 84532);
        assertEq(sys.lastContract(), address(feed));
        assertEq(sys.lastTopic0(), uint256(keccak256("PricePosted(uint256,uint256)")));
        assertEq(sys.lastTopic1(), REACTIVE_IGNORE);
        assertEq(sys.lastTopic2(), REACTIVE_IGNORE);
        assertEq(sys.lastTopic3(), REACTIVE_IGNORE);
        assertEq(reactive.feed(), address(feed));
        assertEq(reactive.watchedUser(), user);
        assertEq(reactive.executor(), executorAddr);
    }

    function test_TopicConstant_MatchesFeedEvent() public {
        vm.recordLogs();
        vm.prank(agent);
        feed.postPrice(159830);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertGt(logs.length, 0);
        assertEq(uint256(logs[0].topics[0]), reactive.PRICE_TOPIC0());
    }

    function test_Constructor_ZeroFeedReverts() public {
        vm.expectRevert(DipPilotReactive.ZeroAddress.selector);
        new DipPilotReactive(address(0), user, executorAddr);
    }

    function test_Constructor_ZeroUserReverts() public {
        vm.expectRevert(DipPilotReactive.ZeroAddress.selector);
        new DipPilotReactive(address(feed), address(0), executorAddr);
    }

    // ----------------------------------------------------------------- react

    function test_React_RequestsCallback() public {
        IReactive.LogRecord memory log = _priceLog(149500);

        vm.expectEmit(true, true, false, true, address(reactive));
        emit DipPilotReactive.CallbackRequested(user, 149500, executorAddr);
        vm.prank(SYSTEM_ADDR);
        reactive.react(log);

        assertEq(sys.callbackRequests(), 1);
        assertEq(sys.lastCallbackChainId(), 84532);
        assertEq(sys.lastRecipient(), executorAddr);
        assertEq(sys.lastGasLimit(), 1_000_000);
        bytes memory expected =
            abi.encodeWithSignature("executeBuy(address,address,uint256)", address(0), user, 149500);
        assertEq(sys.lastPayload(), expected);
    }

    function test_React_OnlySystem() public {
        IReactive.LogRecord memory log = _priceLog(149500);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, stranger, SYSTEM_ADDR));
        vm.prank(stranger);
        reactive.react(log);
        assertEq(sys.callbackRequests(), 0);
    }

    function test_React_IgnoresWrongTopicSilently() public {
        IReactive.LogRecord memory log = _priceLog(149500);
        log.topic0 = uint256(keccak256("SomeOtherEvent(uint256,uint256)"));
        vm.prank(SYSTEM_ADDR);
        reactive.react(log); // must NOT revert
        assertEq(sys.callbackRequests(), 0);
    }

    function test_React_IgnoresWrongChainSilently() public {
        IReactive.LogRecord memory log = _priceLog(149500);
        log.chainId = 1;
        vm.prank(SYSTEM_ADDR);
        reactive.react(log);
        assertEq(sys.callbackRequests(), 0);
    }

    function test_React_IgnoresWrongContractSilently() public {
        IReactive.LogRecord memory log = _priceLog(149500);
        log.contractAddress = stranger;
        vm.prank(SYSTEM_ADDR);
        reactive.react(log);
        assertEq(sys.callbackRequests(), 0);
    }

    function test_React_IgnoresShortDataSilently() public {
        IReactive.LogRecord memory log = _priceLog(149500);
        log.data = abi.encode(uint256(149500)); // only one word, decode would revert
        vm.prank(SYSTEM_ADDR);
        reactive.react(log);
        assertEq(sys.callbackRequests(), 0);
    }

    function test_React_NoRecipientYet_SkipsSilently() public {
        DipPilotReactive pending = new DipPilotReactive(address(feed), user, address(0));
        IReactive.LogRecord memory log = _priceLog(149500);
        vm.prank(SYSTEM_ADDR);
        pending.react(log);
        assertEq(sys.callbackRequests(), 0);
    }

    // ------------------------------------------------------------ setRecipient

    function test_SetRecipient_OwnerOnly_AndTakesEffect() public {
        DipPilotReactive pending = new DipPilotReactive(address(feed), user, address(0));

        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(DipPilotReactive.NotOwner.selector, stranger));
        pending.setRecipient(executorAddr);

        pending.setRecipient(executorAddr);
        assertEq(pending.executor(), executorAddr);

        IReactive.LogRecord memory log = _priceLog(149500);
        vm.prank(SYSTEM_ADDR);
        pending.react(log);
        assertEq(sys.callbackRequests(), 1);
        assertEq(sys.lastRecipient(), executorAddr);
    }

    // -------------------------------------------------------------- coverDebt

    function test_CoverDebt_PaysSystemFromBalance() public {
        sys.setDebt(0.03 ether);
        vm.deal(address(reactive), 0.1 ether);
        uint256 sysBefore = SYSTEM_ADDR.balance;
        reactive.coverDebt();
        assertEq(SYSTEM_ADDR.balance, sysBefore + 0.03 ether);
        assertEq(address(reactive).balance, 0.07 ether);
    }
}
