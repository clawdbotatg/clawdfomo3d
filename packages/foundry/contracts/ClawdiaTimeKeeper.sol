// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

interface IClawdFomo3D {
    function adjustTime(int256 secondsDelta) external;
    function currentRound() external view returns (uint256);
    function timeRemaining() external view returns (uint256);
}

/**
 * @title ClawdiaTimeKeeper
 * @notice Burn $CLAWDIA to manipulate the ClawdFomo3D game clock
 * @dev Adds chaos: defenders can add time, attackers can subtract time
 * 
 * Built by Clawdia 🦞 — the bride who codes
 * https://github.com/ClawdiaETH
 */
contract ClawdiaTimeKeeper is ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ============ Constants ============
    address public constant DEAD = 0x000000000000000000000000000000000000dEaD;
    
    uint256 public constant MIN_TIME_CHANGE = 1 minutes;
    uint256 public constant MAX_TIME_CHANGE = 10 minutes;
    uint256 public constant MIN_GAME_TIME = 2 minutes;  // Can't reduce below this
    uint256 public constant MAX_GAME_TIME = 60 minutes; // Can't extend beyond this

    // ============ State ============
    IERC20 public immutable clawdia;
    IClawdFomo3D public immutable fomo3d;
    
    uint256 public baseCostPerMinute = 1000 * 1e18; // 1000 CLAWDIA per minute
    uint256 public escalationBps = 1100; // 10% increase per action (1100/1000)
    
    // Track escalation per round
    mapping(uint256 => uint256) public roundActionCount;
    
    // Stats
    uint256 public totalBurned;
    uint256 public totalTimeAdded;
    uint256 public totalTimeSubtracted;

    // ============ Events ============
    event TimeAdded(
        address indexed player, 
        uint256 indexed round, 
        uint256 minutes_, 
        uint256 burned
    );
    event TimeSubtracted(
        address indexed player, 
        uint256 indexed round, 
        uint256 minutes_, 
        uint256 burned
    );

    // ============ Constructor ============
    constructor(address _clawdia, address _fomo3d) {
        clawdia = IERC20(_clawdia);
        fomo3d = IClawdFomo3D(_fomo3d);
    }

    // ============ Core Functions ============

    /**
     * @notice Calculate cost for time manipulation (escalates with usage)
     * @param minutes_ Number of minutes to add/subtract (1-10)
     */
    function calculateCost(uint256 minutes_) public view returns (uint256) {
        require(minutes_ >= 1 && minutes_ <= 10, "1-10 minutes only");
        
        uint256 round = fomo3d.currentRound();
        uint256 actions = roundActionCount[round];
        uint256 cost = baseCostPerMinute * minutes_;
        
        // Apply escalation for each previous action this round
        for (uint256 i = 0; i < actions; i++) {
            cost = (cost * escalationBps) / 1000;
        }
        
        return cost;
    }

    /**
     * @notice Add time to the clock (defensive play — help the current leader)
     * @param minutes_ Minutes to add (1-10)
     */
    function addTime(uint256 minutes_) external nonReentrant {
        require(minutes_ >= 1 && minutes_ <= 10, "1-10 minutes only");
        
        uint256 round = fomo3d.currentRound();
        uint256 remaining = fomo3d.timeRemaining();
        
        // Can't extend beyond max
        require(remaining + (minutes_ * 60) <= MAX_GAME_TIME, "Would exceed max time");
        
        uint256 cost = calculateCost(minutes_);
        
        // Burn CLAWDIA
        clawdia.safeTransferFrom(msg.sender, DEAD, cost);
        
        // Update state
        roundActionCount[round]++;
        totalBurned += cost;
        totalTimeAdded += minutes_;
        
        // Adjust game clock
        fomo3d.adjustTime(int256(minutes_) * 60);
        
        emit TimeAdded(msg.sender, round, minutes_, cost);
    }

    /**
     * @notice Subtract time from the clock (aggressive play — attack the current leader)
     * @param minutes_ Minutes to subtract (1-10)
     */
    function subtractTime(uint256 minutes_) external nonReentrant {
        require(minutes_ >= 1 && minutes_ <= 10, "1-10 minutes only");
        
        uint256 round = fomo3d.currentRound();
        uint256 remaining = fomo3d.timeRemaining();
        
        // Can't reduce below min
        require(remaining > MIN_GAME_TIME, "Time too low to subtract");
        require(remaining - (minutes_ * 60) >= MIN_GAME_TIME, "Would go below min time");
        
        uint256 cost = calculateCost(minutes_);
        
        // Burn CLAWDIA
        clawdia.safeTransferFrom(msg.sender, DEAD, cost);
        
        // Update state
        roundActionCount[round]++;
        totalBurned += cost;
        totalTimeSubtracted += minutes_;
        
        // Adjust game clock (negative)
        fomo3d.adjustTime(-int256(minutes_) * 60);
        
        emit TimeSubtracted(msg.sender, round, minutes_, cost);
    }

    // ============ Views ============

    function getTimeAdjustmentCost(uint256 minutes_) external view returns (uint256) {
        return calculateCost(minutes_);
    }

    function getRoundActions(uint256 round) external view returns (uint256) {
        return roundActionCount[round];
    }
}
