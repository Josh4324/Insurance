// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./BaseRiskPool.sol";

contract RiskPoolUSDC is BaseRiskPool {
    constructor(address _capitalToken, uint256 _coverageRatio, uint256 _premiumRate)
        BaseRiskPool(_capitalToken, _coverageRatio, _premiumRate)
    {}
}
