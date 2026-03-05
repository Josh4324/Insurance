// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {AutomationCompatibleInterface} from
    "@chainlink/contracts/src/v0.8/automation/interfaces/AutomationCompatibleInterface.sol";

interface IAggregatorV3 {
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

interface IValueProvider {
    function getValue() external view returns (uint256);
}

contract TriggerManager is AutomationCompatibleInterface {
    address public owner;

    enum TriggerType {
        PRICE_BELOW,
        VALUE_BELOW
    }

    struct TriggerConfig {
        TriggerType triggerType;
        address source;
        uint256 threshold;
        bool triggered;
        uint256 triggeredAt;
    }

    mapping(address => TriggerConfig) public poolTriggers;
    address[] public registeredPools;

    event TriggerRegistered(address indexed pool);
    event TriggerActivated(address indexed pool);

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    constructor() {
        owner = msg.sender;
    }

    function registerTrigger(address pool, TriggerType tType, address source, uint256 threshold) external onlyOwner {
        require(pool != address(0), "Invalid pool");
        require(source != address(0), "Invalid source");

        poolTriggers[pool] = TriggerConfig({
            triggerType: tType,
            source: source,
            threshold: threshold,
            triggered: false,
            triggeredAt: block.timestamp
        });

        registeredPools.push(pool);

        emit TriggerRegistered(pool);
    }

    function isPoolTriggered(address pool) external view returns (bool) {
        return poolTriggers[pool].triggered;
    }

    function checkUpkeep(bytes calldata) external view override returns (bool upkeepNeeded, bytes memory performData) {
        for (uint256 i = 0; i < registeredPools.length; i++) {
            address pool = registeredPools[i];

            if (!poolTriggers[pool].triggered && _evaluate(pool)) {
                return (true, abi.encode(pool));
            }
        }

        return (false, "");
    }

    function performUpkeep(bytes calldata performData) external override {
        address pool = abi.decode(performData, (address));

        if (!poolTriggers[pool].triggered && _evaluate(pool)) {
            poolTriggers[pool].triggered = true;
            poolTriggers[pool].triggeredAt = block.timestamp;
            emit TriggerActivated(pool);
        }
    }

    function _evaluate(address pool) internal view returns (bool) {
        TriggerConfig memory config = poolTriggers[pool];

        if (config.triggerType == TriggerType.PRICE_BELOW) {
            (uint80 roundId, int256 price,, uint256 updatedAt, uint80 answeredInRound) =
                IAggregatorV3(config.source).latestRoundData();

            if (price <= 0 || answeredInRound < roundId || block.timestamp - updatedAt > 1 hours) {
                return false;
            }

            return uint256(price) < config.threshold;
        }

        if (config.triggerType == TriggerType.VALUE_BELOW) {
            uint256 value = IValueProvider(config.source).getValue();
            return value < config.threshold;
        }

        return false;
    }

    function totalTriggers() external view returns (uint256) {
        return registeredPools.length;
    }

    function triggers(uint256 id)
        external
        view
        returns (
            address pool,
            uint8 triggerType,
            address source,
            uint256 threshold,
            bool triggered,
            uint256 triggeredAt
        )
    {
        require(id < registeredPools.length, "Invalid index");

        address p = registeredPools[id];
        TriggerConfig memory cfg = poolTriggers[p];

        return (p, uint8(cfg.triggerType), cfg.source, cfg.threshold, cfg.triggered, cfg.triggeredAt);
    }

    function triggerTimestamp(address pool) external view returns (uint256) {
        return poolTriggers[pool].triggeredAt;
    }
}
