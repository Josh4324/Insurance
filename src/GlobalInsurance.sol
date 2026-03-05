// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract GlobalInsurance is ReentrancyGuard {
    using SafeERC20 for IERC20;

    IERC20 public immutable token;
    address public owner;
    address public systemicController;

    uint256 public totalReserve;

    event CapitalDeposited(address indexed user, uint256 amount);
    event CapitalInjected(address indexed pool, uint256 amount);

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    modifier onlyController() {
        require(msg.sender == systemicController, "Not controller");
        _;
    }

    constructor(address _token) {
        require(_token != address(0), "Invalid token");
        token = IERC20(_token);
        owner = msg.sender;
    }

    function setSystemicController(address controller) external onlyOwner {
        require(controller != address(0), "Invalid controller");
        systemicController = controller;
    }

    function depositReserve(uint256 amount) external nonReentrant {
        require(amount > 0, "Zero amount");

        totalReserve += amount;
        token.safeTransferFrom(msg.sender, address(this), amount);

        emit CapitalDeposited(msg.sender, amount);
    }

    function injectCapital(address pool, uint256 amount) external onlyController nonReentrant {
        require(amount <= totalReserve, "Insufficient reserve");

        totalReserve -= amount;
        token.safeTransfer(pool, amount);

        emit CapitalInjected(pool, amount);
    }
}
