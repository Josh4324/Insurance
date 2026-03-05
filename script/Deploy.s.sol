// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../src/RiskPool/RiskPoolUSDC.sol";
import "../src/RiskPool/RiskPoolUSC.sol";
import "../src/RiskPool/RiskPoolTVL.sol";
import "../src/TriggerManager.sol";
import "../src/GlobalInsurance.sol";
import "../src/SystemicController.sol";
import "../src/TVLValueProvider.sol";
import "../test/mocks/MockERC20.sol";

contract DeploySepolia is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);

        // -----------------------------
        // DEPLOY MOCK TOKEN (18 decimals)
        // -----------------------------

        MockERC20 token = new MockERC20();

        // -----------------------------
        // CONFIG
        // -----------------------------

        uint256 coverageRatio = 0.8e18;
        uint256 premiumRate = 0.05e18;

        uint256 systemicThreshold = 2;
        uint256 injectionAmount = 1000e18; // 18 decimals (MockERC20)

        address functionsRouter = 0xb83E47C2bC239B3bf370bc41e1459A34b41238D0; // Sepolia Functions Router

        // -----------------------------
        // DEPLOY CORE CONTRACTS
        // -----------------------------

        TriggerManager triggerManager = new TriggerManager();

        GlobalInsurance globalInsurance = new GlobalInsurance(address(token));

        RiskPoolUSDC usdcPool = new RiskPoolUSDC(address(token), coverageRatio, premiumRate);

        RiskPoolUSC uscPool = new RiskPoolUSC(address(token), coverageRatio, premiumRate);

        RiskPoolTVL tvlPool = new RiskPoolTVL(address(token), coverageRatio, premiumRate);

        TVLValueProvider tvlProvider = new TVLValueProvider(functionsRouter);

        SystemicController controller = new SystemicController(
            address(triggerManager), address(globalInsurance), systemicThreshold, injectionAmount
        );

        // -----------------------------
        // WIRING
        // -----------------------------

        usdcPool.setTriggerManager(address(triggerManager));
        uscPool.setTriggerManager(address(triggerManager));
        tvlPool.setTriggerManager(address(triggerManager));

        globalInsurance.setSystemicController(address(controller));

        // -----------------------------
        // REGISTER TRIGGERS
        // -----------------------------

        // TVL Trigger (Chainlink Functions-based)
        triggerManager.registerTrigger(
            address(tvlPool), TriggerManager.TriggerType.VALUE_BELOW, address(tvlProvider), 85e18
        );

        vm.stopBroadcast();

        // -----------------------------
        // LOG ADDRESSES
        // -----------------------------

        console.log("=== DEPLOYED CONTRACTS ===");
        console.log("MockERC20:", address(token));
        console.log("TriggerManager:", address(triggerManager));
        console.log("GlobalInsurance:", address(globalInsurance));
        console.log("RiskPoolUSDC:", address(usdcPool));
        console.log("RiskPoolUSC:", address(uscPool));
        console.log("RiskPoolTVL:", address(tvlPool));
        console.log("TVLValueProvider:", address(tvlProvider));
        console.log("SystemicController:", address(controller));
    }
}
