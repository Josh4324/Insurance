// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@chainlink/contracts/src/v0.8/automation/interfaces/AutomationCompatibleInterface.sol";
import "./interfaces/ITriggerManager.sol";

interface IGlobalInsurance {
    function injectCapital(address pool, uint256 amount) external;
    function totalReserve() external view returns (uint256);
}

contract SystemicController is AutomationCompatibleInterface {
    ITriggerManager public triggerManager;
    IGlobalInsurance public globalInsurance;

    address public owner;

    uint256 public systemicTriggerThreshold;
    uint256 public injectionAmount;

    bool public systemicHandled;

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    constructor(address _triggerManager, address _globalInsurance, uint256 _threshold, uint256 _injectionAmount) {
        require(_triggerManager != address(0), "Invalid trigger manager");
        require(_globalInsurance != address(0), "Invalid insurance");

        triggerManager = ITriggerManager(_triggerManager);
        globalInsurance = IGlobalInsurance(_globalInsurance);
        owner = msg.sender;

        systemicTriggerThreshold = _threshold;
        injectionAmount = _injectionAmount;
    }

    // =========================
    // CHAINLINK AUTOMATION LOGIC
    // =========================

    function checkUpkeep(bytes calldata) external view override returns (bool upkeepNeeded, bytes memory performData) {
        if (systemicHandled) {
            return (false, "");
        }

        uint256 total = triggerManager.totalTriggers();
        uint256 count;

        for (uint256 i; i < total; i++) {
            (,,,, bool triggered,) = triggerManager.triggers(i);
            if (triggered) count++;
        }

        if (count < systemicTriggerThreshold) {
            return (false, "");
        }

        uint256 requiredReserve = count * injectionAmount;

        if (globalInsurance.totalReserve() < requiredReserve) {
            return (false, "");
        }

        return (true, abi.encode(count));
    }

    function performUpkeep(bytes calldata) external override {
        require(!systemicHandled, "Already handled");

        uint256 total = triggerManager.totalTriggers();
        uint256 count;

        for (uint256 i; i < total; i++) {
            (,,,, bool triggered,) = triggerManager.triggers(i);
            if (triggered) count++;
        }

        require(count >= systemicTriggerThreshold, "Not systemic");

        uint256 requiredReserve = count * injectionAmount;
        require(globalInsurance.totalReserve() >= requiredReserve, "Insufficient reserve");

        for (uint256 i; i < total; i++) {
            (address pool,,,, bool triggered,) = triggerManager.triggers(i);

            if (triggered) {
                globalInsurance.injectCapital(pool, injectionAmount);
            }
        }

        systemicHandled = true;
    }

    // =========================
    // ADMIN
    // =========================

    function resetSystemic() external onlyOwner {
        systemicHandled = false;
    }
}
