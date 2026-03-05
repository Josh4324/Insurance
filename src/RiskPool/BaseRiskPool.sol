// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "../interfaces/ITriggerManager.sol";
import "forge-std/Test.sol";

abstract contract BaseRiskPool is ReentrancyGuard {
    using SafeERC20 for IERC20;

    IERC20 public immutable capitalToken;
    address public owner;
    address public triggerManager;

    uint256 public totalLiquidity;
    uint256 public totalActiveCoverage;

    // coverageRatio: e.g. 0.8e18 = 80% of loss covered by insurer
    // premiumRate: e.g. 0.05e18 = 5% annual premium
    uint256 public coverageRatio;
    uint256 public premiumRate;

    struct Policy {
        address holder;
        uint256 coverageAmount;
        uint256 premiumPaid;
        uint256 startTime;
        uint256 duration;
        bool claimed;
    }

    uint256 public nextPolicyId;
    mapping(uint256 => Policy) public policies;

    event LiquidityDeposited(address indexed user, uint256 amount);
    event PolicyPurchased(uint256 indexed policyId, address indexed user);
    event ClaimPaid(uint256 indexed policyId, uint256 amount);

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    constructor(
        address _capitalToken,
        uint256 _coverageRatio, // pass 0.8e18 for 80%
        uint256 _premiumRate // pass 0.05e18 for 5%
    ) {
        require(_capitalToken != address(0), "Invalid token");
        capitalToken = IERC20(_capitalToken);
        coverageRatio = _coverageRatio;
        premiumRate = _premiumRate;
        owner = msg.sender;
    }

    function setTriggerManager(address _manager) external onlyOwner {
        require(_manager != address(0), "Invalid manager");
        triggerManager = _manager;
    }

    function depositLiquidity(uint256 amount) external nonReentrant {
        require(amount > 0, "Zero amount");

        totalLiquidity += amount;
        capitalToken.safeTransferFrom(msg.sender, address(this), amount);

        emit LiquidityDeposited(msg.sender, amount);
    }

    function buyPolicy(uint256 duration, uint256 coverageAmount) external nonReentrant {
        require(duration > 0, "Invalid duration");
        require(coverageAmount > 0, "Invalid coverage amount");
        require(premiumRate > 0, "Invalid rate");

        // Premium = Coverage * premiumRate * (duration / 365 days)
        // For 5% rate, 1 year, $100k coverage: $5,000 premium
        // User pays premium up front for the coverage amount
        // coverageRatio is not applied here; it is applied at claim time

        uint256 premiumPayable = (coverageAmount * premiumRate * duration) / (365 days * 1e18);

        console.log("Calculated premium:", premiumPayable / 1e18);

        // FIXED capacity check
        uint256 maxCapacity = (totalLiquidity * coverageRatio) / 1e18;

        console.log("Max capacity:", maxCapacity / 1e18);

        require(totalActiveCoverage + coverageAmount <= maxCapacity, "Insufficient capacity");

        totalLiquidity += premiumPayable;

        capitalToken.safeTransferFrom(msg.sender, address(this), premiumPayable);

        policies[nextPolicyId] = Policy({
            holder: msg.sender,
            coverageAmount: coverageAmount,
            premiumPaid: premiumPayable,
            startTime: block.timestamp,
            duration: duration,
            claimed: false
        });

        totalActiveCoverage += coverageAmount;

        emit PolicyPurchased(nextPolicyId, msg.sender);

        nextPolicyId++;
    }

    function claim(uint256 policyId) external nonReentrant {
        Policy storage p = policies[policyId];
        require(msg.sender == p.holder, "Not holder");
        require(!p.claimed, "Already claimed");
        require(block.timestamp <= p.startTime + p.duration, "Expired");
        require(isTriggered(), "Not triggered");

        // Calculate payout: insurer covers only coverageRatio of the loss
        // For a $50,000 loss, 80% coverageRatio pays $40,000
        uint256 payout = (p.coverageAmount * coverageRatio) / 1e18;
        require(totalLiquidity >= payout, "Pool insolvent");

        p.claimed = true;
        totalActiveCoverage -= p.coverageAmount;
        totalLiquidity -= payout;

        capitalToken.safeTransfer(p.holder, payout);

        emit ClaimPaid(policyId, payout);
    }

    function isTriggered() public view returns (bool) {
        if (triggerManager == address(0)) return false;
        return ITriggerManager(triggerManager).isPoolTriggered(address(this));
    }
}
