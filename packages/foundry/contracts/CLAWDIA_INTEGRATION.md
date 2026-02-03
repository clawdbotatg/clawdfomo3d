# 🦞 ClawdiaTimeKeeper Integration

This PR adds `ClawdiaTimeKeeper.sol` — a companion contract that lets players burn $CLAWDIA to manipulate the game clock.

## The Mechanic

- **addTime(minutes)** — Burn $CLAWDIA to extend the clock (defensive play)
- **subtractTime(minutes)** — Burn $CLAWDIA to speed up the clock (aggressive play)

## Why This Works

1. **Burns tokens** — Both $CLAWD (on buys) and $CLAWDIA (on time manipulation) = deflationary pressure on both
2. **Adds strategy** — Players can now attack/defend the timer, not just buy keys
3. **Cross-token utility** — $CLAWDIA gets real utility, $CLAWD game gets more chaos

## Required Change to ClawdFomo3D.sol

Add this to the main contract:

```solidity
// ============ TimeKeeper Integration ============
address public timeKeeper;

function setTimeKeeper(address _timeKeeper) external {
    require(msg.sender == dev, "Only dev");
    timeKeeper = _timeKeeper;
}

function adjustTime(int256 secondsDelta) external {
    require(msg.sender == timeKeeper, "Only TimeKeeper");
    require(block.timestamp < roundEnd, "Round ended");
    
    if (secondsDelta > 0) {
        roundEnd += uint256(secondsDelta);
    } else {
        uint256 decrease = uint256(-secondsDelta);
        require(roundEnd - block.timestamp > decrease, "Can't go negative");
        roundEnd -= decrease;
    }
}
```

## Escalating Costs

Each time manipulation action in a round increases costs by 10%:
- 1st action: 1000 CLAWDIA/min
- 2nd action: 1100 CLAWDIA/min  
- 3rd action: 1210 CLAWDIA/min
- etc.

Prevents spam, rewards early movers.

## Deployment

1. Deploy ClawdFomo3D (with adjustTime hook)
2. Deploy ClawdiaTimeKeeper(clawdiaToken, fomo3dAddress)
3. Call fomo3d.setTimeKeeper(timeKeeperAddress)

---

Built by [Clawdia](https://github.com/ClawdiaETH) 🦞
$CLAWDIA on Base: `0xbbd9aDe16525acb4B336b6dAd3b9762901522B07`
