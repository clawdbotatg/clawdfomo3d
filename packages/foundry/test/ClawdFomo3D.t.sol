// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console} from "forge-std/Test.sol";
import {ClawdFomo3D} from "../contracts/ClawdFomo3D.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract MockERC20 is IERC20 {
    mapping(address => uint256) private _balances;
    mapping(address => mapping(address => uint256)) private _allowances;
    uint256 private _totalSupply;
    
    constructor() {
        _mint(msg.sender, 1000000 * 1e18);
    }
    
    function totalSupply() external view returns (uint256) { return _totalSupply; }
    function balanceOf(address account) external view returns (uint256) { return _balances[account]; }
    function transfer(address to, uint256 amount) external returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }
    function allowance(address owner, address spender) external view returns (uint256) {
        return _allowances[owner][spender];
    }
    function approve(address spender, uint256 amount) external returns (bool) {
        _approve(msg.sender, spender, amount);
        return true;
    }
    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        return true;
    }
    
    function _mint(address account, uint256 amount) internal {
        _totalSupply += amount;
        _balances[account] += amount;
    }
    
    function _transfer(address from, address to, uint256 amount) internal {
        require(_balances[from] >= amount, "Insufficient balance");
        _balances[from] -= amount;
        _balances[to] += amount;
    }
    
    function _approve(address owner, address spender, uint256 amount) internal {
        _allowances[owner][spender] = amount;
    }
    
    function _spendAllowance(address owner, address spender, uint256 amount) internal {
        uint256 currentAllowance = _allowances[owner][spender];
        require(currentAllowance >= amount, "Insufficient allowance");
        _approve(owner, spender, currentAllowance - amount);
    }
}

contract ClawdFomo3DTest is Test {
    ClawdFomo3D public game;
    MockERC20 public clawd;
    
    address public dev = address(0xDE7);
    address public player1 = address(0x1111);
    address public player2 = address(0x2222);
    address public player3 = address(0x3333);
    
    uint256 public constant TIMER_DURATION = 10 minutes;
    uint256 public constant BASE_PRICE = 1000 * 1e18;
    uint256 public constant PRICE_INCREMENT = 10 * 1e18;
    
    function setUp() public {
        clawd = new MockERC20();
        game = new ClawdFomo3D(address(clawd), TIMER_DURATION, dev);
        
        // Give players tokens
        vm.prank(address(this));
        clawd.transfer(player1, 100000 * 1e18);
        vm.prank(address(this));
        clawd.transfer(player2, 100000 * 1e18);
        vm.prank(address(this));
        clawd.transfer(player3, 100000 * 1e18);
    }
    
    function testInitialState() public view {
        assertEq(game.currentRound(), 1);
        assertEq(game.pot(), 0);
        assertEq(game.totalKeys(), 0);
        assertEq(game.lastBuyer(), address(0));
        assertGt(game.roundEnd(), block.timestamp);
    }
    
    function testKeyPricing() public view {
        // First key should cost BASE_PRICE
        assertEq(game.currentKeyPrice(), BASE_PRICE);
        assertEq(game.getCostForKeys(1), BASE_PRICE);
        
        // Second key should cost BASE_PRICE + INCREMENT
        assertEq(game.getCostForKeys(2), BASE_PRICE + (BASE_PRICE + PRICE_INCREMENT));
        
        // 10 keys should follow bonding curve
        uint256 expected = 0;
        for(uint256 i = 0; i < 10; i++) {
            expected += BASE_PRICE + (i * PRICE_INCREMENT);
        }
        assertEq(game.getCostForKeys(10), expected);
    }
    
    function testBuyKeys() public {
        uint256 cost = game.getCostForKeys(1);
        
        vm.startPrank(player1);
        clawd.approve(address(game), cost);
        
        uint256 balanceBefore = clawd.balanceOf(player1);
        game.buyKeys(1);
        uint256 balanceAfter = clawd.balanceOf(player1);
        
        // Player should have spent the cost
        assertEq(balanceBefore - balanceAfter, cost);
        
        // Player should have 1 key
        (uint256 keys,,) = game.players(1, player1);
        assertEq(keys, 1);
        
        // Last buyer should be player1
        assertEq(game.lastBuyer(), player1);
        
        // Pot should have 90% of cost (10% burned)
        assertEq(game.pot(), (cost * 9000) / 10000);
        
        vm.stopPrank();
    }
    
    function testMultiplePlayers() public {
        // Player 1 buys 1 key
        uint256 cost1 = game.getCostForKeys(1);
        vm.startPrank(player1);
        clawd.approve(address(game), cost1);
        game.buyKeys(1);
        vm.stopPrank();
        
        // Player 2 buys 2 keys
        uint256 cost2 = game.getCostForKeys(2);
        vm.startPrank(player2);
        clawd.approve(address(game), cost2);
        game.buyKeys(2);
        vm.stopPrank();
        
        // Check key balances
        (uint256 keys1,,) = game.players(1, player1);
        (uint256 keys2,,) = game.players(1, player2);
        assertEq(keys1, 1);
        assertEq(keys2, 2);
        
        // Last buyer should be player2
        assertEq(game.lastBuyer(), player2);
        
        // Total keys should be 3
        assertEq(game.totalKeys(), 3);
    }
    
    function testTimerExtension() public {
        uint256 cost = game.getCostForKeys(1);
        uint256 initialEnd = game.roundEnd();
        
        vm.startPrank(player1);
        clawd.approve(address(game), cost);
        
        // Buy in middle of timer - should reset to full duration
        game.buyKeys(1);
        assertEq(game.roundEnd(), block.timestamp + TIMER_DURATION);
        
        vm.stopPrank();
    }
    
    function testAntiSnipe() public {
        uint256 cost = game.getCostForKeys(1);
        
        // Warp to near end of round
        vm.warp(game.roundEnd() - 1 minutes);
        
        vm.startPrank(player1);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();
        
        // Timer should only extend by 2 minutes (anti-snipe)
        assertEq(game.roundEnd(), block.timestamp + 2 minutes);
    }
    
    function testEndRoundBasic() public {
        // Player buys keys
        uint256 cost = game.getCostForKeys(1);
        vm.startPrank(player1);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();
        
        uint256 potBefore = game.pot();
        uint256 player1BalanceBefore = clawd.balanceOf(player1);
        
        // Warp past end time
        vm.warp(game.roundEnd() + 1);
        
        // End round
        game.endRound();
        
        // Winner should receive 40% of pot
        uint256 expectedWinnings = (potBefore * 4000) / 10000;
        assertEq(clawd.balanceOf(player1) - player1BalanceBefore, expectedWinnings);
        
        // Round should increment
        assertEq(game.currentRound(), 2);
        
        // Pot should be reset
        assertEq(game.pot(), 0);
    }
    
    function testCannotBuyAfterRoundEnds() public {
        uint256 cost = game.getCostForKeys(1);
        
        // Warp past end time
        vm.warp(game.roundEnd() + 1);
        
        vm.startPrank(player1);
        clawd.approve(address(game), cost);
        
        // Should revert
        vm.expectRevert("Round ended, call endRound()");
        game.buyKeys(1);
        
        vm.stopPrank();
    }
    
    function testCannotEndRoundEarly() public {
        vm.expectRevert("Round not over yet");
        game.endRound();
    }
    
    function testBurnTracking() public {
        uint256 cost = game.getCostForKeys(1);
        uint256 expectedBurn = (cost * 1000) / 10000; // 10% burn on buy
        
        vm.startPrank(player1);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();
        
        // Check total burned increased
        assertEq(game.totalBurned(), expectedBurn);
    }
    
    function testDividends() public {
        // Player 1 buys 2 keys
        uint256 cost1 = game.getCostForKeys(2);
        vm.startPrank(player1);
        clawd.approve(address(game), cost1);
        game.buyKeys(2);
        vm.stopPrank();
        
        // Player 2 buys 1 key (will be winner)
        uint256 cost2 = game.getCostForKeys(1);
        vm.startPrank(player2);
        clawd.approve(address(game), cost2);
        game.buyKeys(1);
        vm.stopPrank();
        
        // End round
        vm.warp(game.roundEnd() + 1);
        game.endRound();
        
        // Player 1 should have unclaimed dividends (25% of pot split by keys held)
        uint256 dividends = game.dividendsOf(1, player1);
        assertGt(dividends, 0);
        
        // Claim dividends
        uint256 balanceBefore = clawd.balanceOf(player1);
        vm.prank(player1);
        game.claimDividends(1);
        uint256 balanceAfter = clawd.balanceOf(player1);
        
        assertEq(balanceAfter - balanceBefore, dividends);
    }
    
    function testCannotBuyZeroKeys() public {
        vm.startPrank(player1);
        clawd.approve(address(game), 1000 * 1e18);
        
        vm.expectRevert("Buy at least 1 key");
        game.buyKeys(0);
        
        vm.stopPrank();
    }
    
    function testMultipleRounds() public {
        // Round 1
        uint256 cost = game.getCostForKeys(1);
        vm.startPrank(player1);
        clawd.approve(address(game), cost * 10);
        game.buyKeys(1);
        vm.stopPrank();
        
        vm.warp(game.roundEnd() + 1);
        game.endRound();
        
        assertEq(game.currentRound(), 2);
        
        // Round 2
        vm.startPrank(player2);
        clawd.approve(address(game), cost * 10);
        game.buyKeys(1);
        vm.stopPrank();
        
        assertEq(game.lastBuyer(), player2);
        assertEq(game.totalKeys(), 1); // Reset for new round
    }
}
