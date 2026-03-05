// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import "../src/RiskPool/RiskPoolUSDC.sol";
import "../src/RiskPool/RiskPoolTVL.sol";
import "../src/TriggerManager.sol";
import "../src/GlobalInsurance.sol";
import "../src/SystemicController.sol";

import "./mocks/MockERC20.sol";
import "./mocks/MockTVLProvider.sol";

contract SystemSuite is Test {
    RiskPoolUSDC usdcPool;
    RiskPoolTVL tvlPool;
    TriggerManager triggerManager;
    GlobalInsurance globalInsurance;
    SystemicController controller;

    MockERC20 token;
    MockTVLProvider tvlProvider;

    address user = address(1);

    function setUp() public {
        token = new MockERC20();

        // Mint tokens
        token.mint(address(this), 1e24);
        token.mint(user, 1e22);

        triggerManager = new TriggerManager();
        globalInsurance = new GlobalInsurance(address(token));

        usdcPool = new RiskPoolUSDC(address(token), 5e18, 5e18);
        tvlPool = new RiskPoolTVL(address(token), 5e18, 5e18);

        controller = new SystemicController(
            address(triggerManager),
            address(globalInsurance),
            2, // systemic threshold
            1000e18 // injection amount
        );

        tvlProvider = new MockTVLProvider();

        // Wire contracts
        usdcPool.setTriggerManager(address(triggerManager));
        tvlPool.setTriggerManager(address(triggerManager));
        globalInsurance.setSystemicController(address(controller));
    }

    /* ------------------------------------------------------------ */
    /*                       TEST 1                                 */
    /* ------------------------------------------------------------ */

    function test_MultipleDepegsTriggersInjection() public {
        token.approve(address(globalInsurance), 5000e18);
        globalInsurance.depositReserve(5000e18);

        // Register triggers
        triggerManager.registerTrigger(
            address(usdcPool), TriggerManager.TriggerType.VALUE_BELOW, address(tvlProvider), 100
        );

        triggerManager.registerTrigger(
            address(tvlPool), TriggerManager.TriggerType.VALUE_BELOW, address(tvlProvider), 100
        );

        // Simulate crash
        tvlProvider.setValue(50);

        triggerManager.performUpkeep(abi.encode(address(usdcPool)));
        triggerManager.performUpkeep(abi.encode(address(tvlPool)));

        //controller.performSystemicInjection();
        controller.performUpkeep("");

        assertTrue(controller.systemicHandled());
    }

    /* ------------------------------------------------------------ */
    /*                       TEST 2                                 */
    /* ------------------------------------------------------------ */

    function test_SingleDepegDoesNotInject() public {
        token.approve(address(globalInsurance), 5000e18);
        globalInsurance.depositReserve(5000e18);

        triggerManager.registerTrigger(
            address(usdcPool), TriggerManager.TriggerType.VALUE_BELOW, address(tvlProvider), 100
        );

        tvlProvider.setValue(50);

        triggerManager.performUpkeep(abi.encode(address(usdcPool)));

        vm.expectRevert();
        controller.performUpkeep("");
    }

    /* ------------------------------------------------------------ */
    /*                       TEST 3                                 */
    /* ------------------------------------------------------------ */

    function test_TVLCrashTrigger() public {
        triggerManager.registerTrigger(
            address(tvlPool), TriggerManager.TriggerType.VALUE_BELOW, address(tvlProvider), 100
        );

        tvlProvider.setValue(50);

        triggerManager.performUpkeep(abi.encode(address(tvlPool)));

        bool triggered = triggerManager.isPoolTriggered(address(tvlPool));
        assertTrue(triggered);
    }
}
