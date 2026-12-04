// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {PriceFeed} from "../src/PriceFeed.sol";

contract PriceFeedTest is Test {
    PriceFeed internal feed;
    address internal agent = makeAddr("agent");
    address internal stranger = makeAddr("stranger");

    function setUp() public {
        feed = new PriceFeed(agent);
    }

    function test_AgentIsSet() public view {
        assertEq(feed.agent(), agent);
    }

    function test_DefaultAgentIsDeployer() public {
        PriceFeed own = new PriceFeed(address(0));
        assertEq(own.agent(), address(this));
    }

    function test_PostPrice_StoresAndEmits() public {
        vm.expectEmit(false, false, false, true, address(feed));
        emit PriceFeed.PricePosted(159830, block.timestamp);
        vm.prank(agent);
        feed.postPrice(159830);
        assertEq(feed.latestPriceUsdCents(), 159830);
        assertEq(feed.latestTimestamp(), block.timestamp);
        assertEq(feed.postCount(), 1);
    }

    function test_PostPrice_UpdatesLatest() public {
        vm.startPrank(agent);
        feed.postPrice(160000);
        feed.postPrice(155000);
        vm.stopPrank();
        assertEq(feed.latestPriceUsdCents(), 155000);
        assertEq(feed.postCount(), 2);
    }

    function test_PostPrice_OnlyAgent() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(PriceFeed.NotAgent.selector, stranger));
        feed.postPrice(150000);
    }

    function test_PostPrice_ZeroReverts() public {
        vm.prank(agent);
        vm.expectRevert(PriceFeed.ZeroPrice.selector);
        feed.postPrice(0);
    }
}
