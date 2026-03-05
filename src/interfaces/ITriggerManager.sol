// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface ITriggerManager {
    function isPoolTriggered(address pool) external view returns (bool);
    function triggerTimestamp(address pool) external view returns (uint256);
    function totalTriggers() external view returns (uint256);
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
        );
    
}


