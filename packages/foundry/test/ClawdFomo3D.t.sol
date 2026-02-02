// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console} from "forge-std/Test.sol";
import {ClawdFomo3D} from "../contracts/ClawdFomo3D.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @dev Mock CLAWD token for testing
contract MockCLAWD is ERC20 {
    constructor() ERC20("CLAWD", "CLAWD") {
        _mint(msg.sender, 1_000_000_000 * 1e18);
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract ClawdFomo3DTest is Test {
    ClawdFomo3D public game;
    MockCLAWD public clawd;

    address public dev = makeAddr("dev");
    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");
    address public charlie = makeAddr("charlie");

    uint256 public constant TIMER_DURATION = 1 hours;
    address public constant DEAD = 0x000000000000000000000000000000000000dEaD;

    function setUp() public {
        clawd = new MockCLAWD();
        game = new ClawdFomo3D(address(clawd), TIMER_DURATION, dev);

        // Fund players
        clawd.transfer(alice, 100_000_000 * 1e18);
        clawd.transfer(bob, 100_000_000 * 1e18);
        clawd.transfer(charlie, 100_000_000 * 1e18);
    }

    // ============ Setup Tests ============

    function test_InitialState() public view {
        assertEq(game.currentRound(), 1);
        assertEq(game.pot(), 0);
        assertEq(game.totalKeys(), 0);
        assertEq(game.lastBuyer(), address(0));
        assertEq(game.totalBurned(), 0);
        assertEq(address(game.clawd()), address(clawd));
        assertEq(game.dev(), dev);
        assertEq(game.timerDuration(), TIMER_DURATION);
    }

    function test_InitialKeyPrice() public view {
        assertEq(game.currentKeyPrice(), game.BASE_PRICE());
    }

    // ============ Key Purchase Tests ============

    function test_BuyOneKey() public {
        uint256 cost = game.getCostForKeys(1);
        
        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        assertEq(game.totalKeys(), 1);
        assertEq(game.lastBuyer(), alice);
        assertEq(game.getPlayerKeys(1, alice), 1);
    }

    function test_BuyMultipleKeys() public {
        uint256 cost = game.getCostForKeys(5);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(5);
        vm.stopPrank();

        assertEq(game.totalKeys(), 5);
        assertEq(game.getPlayerKeys(1, alice), 5);
    }

    function test_KeyPriceIncreases() public {
        uint256 priceBefore = game.currentKeyPrice();

        uint256 cost = game.getCostForKeys(1);
        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        uint256 priceAfter = game.currentKeyPrice();
        assertEq(priceAfter, priceBefore + game.PRICE_INCREMENT());
    }

    function test_BurnOnBuy() public {
        uint256 cost = game.getCostForKeys(1);
        uint256 expectedBurn = (cost * game.BURN_ON_BUY_BPS()) / game.BPS();
        uint256 deadBalanceBefore = clawd.balanceOf(DEAD);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        uint256 deadBalanceAfter = clawd.balanceOf(DEAD);
        assertEq(deadBalanceAfter - deadBalanceBefore, expectedBurn);
        assertEq(game.totalBurned(), expectedBurn);
    }

    function test_PotIncreasesOnBuy() public {
        uint256 cost = game.getCostForKeys(1);
        uint256 burnAmount = (cost * game.BURN_ON_BUY_BPS()) / game.BPS();
        uint256 expectedPot = cost - burnAmount;

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        assertEq(game.pot(), expectedPot);
    }

    function test_RevertBuyZeroKeys() public {
        vm.startPrank(alice);
        vm.expectRevert("Buy at least 1 key");
        game.buyKeys(0);
        vm.stopPrank();
    }

    function test_RevertBuyAfterRoundEnds() public {
        // Buy at least one key so round can end
        uint256 cost = game.getCostForKeys(1);
        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        // Fast forward past round end
        vm.warp(block.timestamp + TIMER_DURATION + 1);

        vm.startPrank(bob);
        clawd.approve(address(game), cost);
        vm.expectRevert("Round ended, call endRound()");
        game.buyKeys(1);
        vm.stopPrank();
    }

    // ============ Timer Tests ============

    function test_TimerResets() public {
        uint256 cost = game.getCostForKeys(1);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        uint256 expectedEnd = block.timestamp + TIMER_DURATION;
        assertEq(game.roundEnd(), expectedEnd);
    }

    function test_AntiSnipeExtension() public {
        uint256 cost = game.getCostForKeys(1);

        // First buy
        vm.startPrank(alice);
        clawd.approve(address(game), cost * 2);
        game.buyKeys(1);
        vm.stopPrank();

        // Warp to within anti-snipe threshold (last 2 minutes)
        vm.warp(game.roundEnd() - 1 minutes);

        // Second buy should only extend by 2 minutes
        vm.startPrank(bob);
        clawd.approve(address(game), cost * 2);
        game.buyKeys(1);
        vm.stopPrank();

        uint256 expectedEnd = block.timestamp + game.ANTI_SNIPE_EXTENSION();
        assertEq(game.roundEnd(), expectedEnd);
    }

    function test_TimeRemaining() public {
        uint256 cost = game.getCostForKeys(1);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        assertEq(game.timeRemaining(), TIMER_DURATION);

        vm.warp(block.timestamp + 30 minutes);
        assertEq(game.timeRemaining(), 30 minutes);

        vm.warp(game.roundEnd() + 1);
        assertEq(game.timeRemaining(), 0);
    }

    // ============ Round End Tests ============

    function test_EndRound() public {
        uint256 cost = game.getCostForKeys(1);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        uint256 potBefore = game.pot();
        uint256 aliceBalanceBefore = clawd.balanceOf(alice);
        uint256 devBalanceBefore = clawd.balanceOf(dev);

        // Warp past round end
        vm.warp(game.roundEnd() + 1);

        game.endRound();

        // Check round incremented
        assertEq(game.currentRound(), 2);
        assertEq(game.pot(), 0);
        assertEq(game.totalKeys(), 0);
        assertEq(game.lastBuyer(), address(0));

        // Check winner paid (40%)
        uint256 expectedWinnerPayout = (potBefore * game.WINNER_BPS()) / game.BPS();
        assertEq(clawd.balanceOf(alice), aliceBalanceBefore + expectedWinnerPayout);

        // Check dev paid
        assertTrue(clawd.balanceOf(dev) > devBalanceBefore);
    }

    function test_RevertEndRoundTooEarly() public {
        uint256 cost = game.getCostForKeys(1);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        vm.expectRevert("Round not over yet");
        game.endRound();
    }

    function test_RevertEndRoundNoPlayers() public {
        vm.warp(game.roundEnd() + 1);

        vm.expectRevert("No one played");
        game.endRound();
    }

    function test_RoundResultStored() public {
        uint256 cost = game.getCostForKeys(1);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        uint256 potBefore = game.pot();
        vm.warp(game.roundEnd() + 1);
        game.endRound();

        ClawdFomo3D.RoundResult memory result = game.getRoundResult(1);
        assertEq(result.winner, alice);
        assertEq(result.potSize, potBefore);
        assertTrue(result.winnerPayout > 0);
        assertTrue(result.burned > 0);
    }

    // ============ Dividend Tests ============

    function test_DividendsAccumulate() public {
        uint256 cost = game.getCostForKeys(10);

        // Alice buys first
        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(10);
        vm.stopPrank();

        // Bob buys (adds to pot, alice should get dividends from round end)
        cost = game.getCostForKeys(10);
        vm.startPrank(bob);
        clawd.approve(address(game), cost);
        game.buyKeys(10);
        vm.stopPrank();

        // End round
        vm.warp(game.roundEnd() + 1);
        game.endRound();

        // Alice should have dividends (she had keys when dividends distributed)
        uint256 aliceDividends = game.dividendsOf(1, alice);
        assertTrue(aliceDividends > 0, "Alice should have dividends");
    }

    function test_ClaimDividends() public {
        uint256 cost = game.getCostForKeys(10);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(10);
        vm.stopPrank();

        cost = game.getCostForKeys(10);
        vm.startPrank(bob);
        clawd.approve(address(game), cost);
        game.buyKeys(10);
        vm.stopPrank();

        vm.warp(game.roundEnd() + 1);
        game.endRound();

        uint256 aliceDividends = game.dividendsOf(1, alice);
        uint256 aliceBalanceBefore = clawd.balanceOf(alice);

        vm.prank(alice);
        game.claimDividends(1);

        assertEq(clawd.balanceOf(alice), aliceBalanceBefore + aliceDividends);
        assertEq(game.dividendsOf(1, alice), 0);
    }

    function test_RevertClaimNoDividends() public {
        uint256 cost = game.getCostForKeys(1);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        vm.warp(game.roundEnd() + 1);
        game.endRound();

        // Charlie didn't play, has no dividends
        vm.prank(charlie);
        vm.expectRevert("No dividends");
        game.claimDividends(1);
    }

    // ============ Cost Calculation Tests ============

    function test_GetCostForKeys_Single() public view {
        uint256 cost = game.getCostForKeys(1);
        assertEq(cost, game.BASE_PRICE());
    }

    function test_GetCostForKeys_Multiple() public view {
        // Cost for 3 keys starting at 0 total:
        // Key 1: BASE_PRICE + 0*INCREMENT = 1000
        // Key 2: BASE_PRICE + 1*INCREMENT = 1010
        // Key 3: BASE_PRICE + 2*INCREMENT = 1020
        // Total: 3030 (in CLAWD units * 1e18)
        uint256 cost = game.getCostForKeys(3);
        uint256 expected = (1000 + 1010 + 1020) * 1e18;
        assertEq(cost, expected);
    }

    function test_GetCostForKeys_AfterPurchases() public {
        // Buy 5 keys first
        uint256 cost = game.getCostForKeys(5);
        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(5);
        vm.stopPrank();

        // Now cost for next key should be BASE + 5*INCREMENT
        uint256 expectedNextPrice = game.BASE_PRICE() + (5 * game.PRICE_INCREMENT());
        assertEq(game.currentKeyPrice(), expectedNextPrice);
    }

    // ============ Multi-Round Tests ============

    function test_MultipleRounds() public {
        for (uint256 round = 1; round <= 3; round++) {
            uint256 cost = game.getCostForKeys(1);

            vm.startPrank(alice);
            clawd.approve(address(game), cost);
            game.buyKeys(1);
            vm.stopPrank();

            vm.warp(game.roundEnd() + 1);
            game.endRound();

            assertEq(game.currentRound(), round + 1);
        }
    }

    // ============ Event Tests ============

    function test_EmitKeysPurchased() public {
        uint256 cost = game.getCostForKeys(1);
        uint256 burnAmount = (cost * game.BURN_ON_BUY_BPS()) / game.BPS();

        vm.startPrank(alice);
        clawd.approve(address(game), cost);

        vm.expectEmit(true, true, false, true);
        emit ClawdFomo3D.KeysPurchased(1, alice, 1, cost, burnAmount);
        game.buyKeys(1);
        vm.stopPrank();
    }

    function test_EmitRoundEnded() public {
        uint256 cost = game.getCostForKeys(1);

        vm.startPrank(alice);
        clawd.approve(address(game), cost);
        game.buyKeys(1);
        vm.stopPrank();

        uint256 potBefore = game.pot();
        uint256 expectedWinnerPayout = (potBefore * game.WINNER_BPS()) / game.BPS();
        uint256 expectedBurn = (potBefore * game.BURN_ON_END_BPS()) / game.BPS();

        vm.warp(game.roundEnd() + 1);

        vm.expectEmit(true, true, false, true);
        emit ClawdFomo3D.RoundEnded(1, alice, expectedWinnerPayout, expectedBurn);
        game.endRound();
    }
}
