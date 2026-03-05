// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import "../src/RiskPool/RiskPoolUSDC.sol";
import "../src/TriggerManager.sol";
import "./mocks/MockERC20.sol";
import "./mocks/MockAggregator.sol";

contract InsuranceTest is Test {
    MockERC20 token;
    MockAggregator priceFeed;

    RiskPoolUSDC pool;
    TriggerManager triggerManager;

    address user = address(1);

    function setUp() public {
        token = new MockERC20();
        priceFeed = new MockAggregator(1e8); // $1

        pool = new RiskPoolUSDC(address(token), 0.8e18, 0.05e18);

        /*pool = new RiskPoolUSDC(
            address(token),
            5e18, // 5x coverage ratio
            1e18
        );*/

        triggerManager = new TriggerManager();

        pool.setTriggerManager(address(triggerManager));

        triggerManager.registerTrigger(
            address(pool),
            TriggerManager.TriggerType.PRICE_BELOW,
            address(priceFeed),
            99500000 // $0.995
        );

        token.mint(user, 10000e18);

        vm.prank(user);
        token.approve(address(pool), type(uint256).max);
    }

    function testFullFlow() public {
        // LP deposits liquidity
        token.mint(address(this), 50000e18);
        token.approve(address(pool), 50000e18);
        pool.depositLiquidity(50000e18);

        // User buys policy
        vm.prank(user);
        pool.buyPolicy(30 days, 1000e18);

        // Depeg happens
        priceFeed.setPrice(99000000);

        // Simulate Automation
        (bool needed, bytes memory data) = triggerManager.checkUpkeep("");

        assertTrue(needed);

        triggerManager.performUpkeep(data);

        // User claims
        console.log("User balance before claim:", token.balanceOf(user) / 1e18);
        vm.prank(user);
        pool.claim(0);

        console.log("User balance after claim:", token.balanceOf(user) / 1e18);

        // Confirm payout happened
        assertGt(token.balanceOf(user), 10000e18 - 1000e18);
    }
}
