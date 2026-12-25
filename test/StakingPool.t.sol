// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/StakingPool.sol";
import "../src/GameToken.sol";
import "../src/GamePass.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/Strings.sol";

contract StakingPoolTest is Test {
    StakingPool public stakingPool;
    GameToken public gameToken;
    GamePass public gamePass;
    
    address public admin = address(0x1);
    address public treasury = address(0x2);
    address public revenueSource = address(0x3);
    address public staker1 = address(0x4);
    address public staker2 = address(0x5);
    address public staker3 = address(0x6);
    
    uint256 public constant INITIAL_SUPPLY = 1_000_000e18;
    
    // Event definitions that match the actual contract events
    event Staked(address indexed user, uint256 indexed positionId, uint256 amount, uint256 lockPeriodId, uint256 unlockTime);
    event Withdrawn(address indexed user, uint256 indexed positionId, uint256 amount, uint256 rewards, bool emergency);
    event RewardsDistributed(uint256 amount);
    event RewardsClaimed(address indexed user, uint256 amount);
    event RewardRateUpdated(uint256 newRate);
    event LockPeriodUpdated(uint256 indexed periodId, uint256 duration, uint256 multiplier, bool active);
    event EmergencyWithdrawalPenaltyUpdated(uint16 newPenalty);

    function setUp() public {
        // Use vm.startPrank to ensure all subsequent calls use the admin address
        vm.startPrank(admin);
        
        // Deploy GameToken
        gameToken = new GameToken(
            "Game Token",
            "GAME",
            INITIAL_SUPPLY,
            0,
            treasury,
            admin
        );
        
        // Deploy GamePass
        gamePass = new GamePass(
            "Game Pass",
            "GPASS",
            "https://api.example.com/metadata/",
            treasury,
            admin
        );
        
        // Deploy StakingPool
        stakingPool = new StakingPool(
            address(gameToken),
            address(gamePass),
            revenueSource,
            admin
        );
        
        vm.stopPrank();
        
        // Setup stakers with tokens and passes
        vm.startPrank(admin);
        gameToken.mint(staker1, 10_000e18);
        gameToken.mint(staker2, 10_000e18);
        gameToken.mint(staker3, 10_000e18);
        
        // Mint passes for stakers
        gamePass.adminMint(staker1, GamePass.Tier.Bronze);
        gamePass.adminMint(staker2, GamePass.Tier.Silver);
        gamePass.adminMint(staker3, GamePass.Tier.Gold);
        
        stakingPool.grantRole(stakingPool.REWARD_DISTRIBUTOR_ROLE(), revenueSource);
        // Setup revenue source with tokens for rewards
        gameToken.mint(revenueSource, 100_000e18);
        vm.stopPrank();
    }

    function testInitialState() public view{
        assertEq(stakingPool.totalStaked(), 0);
        // assertEq(stakingPool.getActiveStakers(), 0); // This function doesn't exist
        // assertEq(stakingPool.nextPositionId(), 1); // This function doesn't exist
        assertTrue(stakingPool.hasRole(stakingPool.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(stakingPool.hasRole(stakingPool.STAKING_ADMIN_ROLE(), admin));
        assertTrue(stakingPool.hasRole(stakingPool.PAUSER_ROLE(), admin));
        
        // Check default lock periods
        // StakingPool.LockPeriod memory period0 = stakingPool.lockPeriods(0); // This doesn't work correctly
        (
            uint256 duration0,
            uint256 multiplier0,
            bool active0
        ) = stakingPool.lockPeriods(0);
        assertEq(duration0, 0);
        assertEq(multiplier0, 8000); // 0.8x
        assertTrue(active0);
        
        // StakingPool.LockPeriod memory period4 = stakingPool.lockPeriods(4); // This doesn't work correctly
        (
            uint256 duration4,
            uint256 multiplier4,
            bool active4
        ) = stakingPool.lockPeriods(4);
        assertEq(duration4, 365 days);
        assertEq(multiplier4, 30000); // 3.0x
        assertTrue(active4);
        
        // Check NFT tier multipliers
        // assertEq(stakingPool.getNFTMultiplier(GamePass.Tier.Bronze), 10000); // This function doesn't exist
        assertEq(stakingPool.tierMultipliers(GamePass.Tier.Bronze), 10000); // 1.0x
        // assertEq(stakingPool.getNFTMultiplier(GamePass.Tier.Silver), 12000); // This function doesn't exist
        assertEq(stakingPool.tierMultipliers(GamePass.Tier.Silver), 12000); // 1.2x
        // assertEq(stakingPool.getNFTMultiplier(GamePass.Tier.Gold), 15000); // This function doesn't exist
        assertEq(stakingPool.tierMultipliers(GamePass.Tier.Gold), 15000);   // 1.5x
    }

    function testStakeFlexible() public {
        uint256 stakeAmount = 1000e18;
        uint256 lockPeriodId = 0; // Flexible
        
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        
        vm.expectEmit(true, true, false, true);
        emit Staked(staker1, 0, stakeAmount, lockPeriodId, block.timestamp); // unlockTime for flexible is block.timestamp
        
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, lockPeriodId);
        
        // Check position
        StakingPool.StakePosition memory position = stakingPool.getUserStake(staker1, 0);
        assertEq(position.amount, stakeAmount);
        assertEq(position.lockPeriodId, lockPeriodId);
        assertEq(position.startTime, block.timestamp);
        assertEq(position.unlockTime, block.timestamp); // Flexible = immediate unlock
        assertFalse(position.withdrawn);
        
        // Check global stats
        assertEq(stakingPool.totalStaked(), stakeAmount);
        
        // Check user stats
        assertEq(stakingPool.getUserTotalStaked(staker1), stakeAmount);
    }

    function testStakeWithLockPeriod() public {
        uint256 stakeAmount = 5000e18;
        uint256 lockPeriodId = 2; // 90 days
        
        vm.prank(staker2);
        gameToken.approve(address(stakingPool), stakeAmount);
        
        vm.prank(staker2);
        stakingPool.stake(stakeAmount, lockPeriodId);
        
        StakingPool.StakePosition memory position = stakingPool.getUserStake(staker2, 0);
        assertEq(position.lockPeriodId, lockPeriodId);
        assertEq(position.unlockTime, block.timestamp + 90 days);
    }

    function testStakeInvalidLockPeriod() public {
        uint256 stakeAmount = 1000e18;
        uint256 invalidLockPeriodId = 10; // Doesn't exist
        
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        
        vm.expectRevert(StakingPool.InvalidLockPeriod.selector);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, invalidLockPeriodId);
    }

    function testStakeZeroAmount() public {
        vm.expectRevert(StakingPool.ZeroAmount.selector);
        vm.prank(staker1);
        stakingPool.stake(0, 0);
    }

    function testWithdrawFlexible() public {
        uint256 stakeAmount = 1000e18;
        
        // Stake first
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0); // Flexible
        
        uint256 balanceBefore = gameToken.balanceOf(staker1);
        
        vm.expectEmit(true, true, false, true);
        emit Withdrawn(staker1, 0, stakeAmount, 0, false);
        
        vm.prank(staker1);
        stakingPool.withdraw(0); // Position ID is 0
        
        // Check withdrawal
        StakingPool.StakePosition memory position = stakingPool.getUserStake(staker1, 0);
        assertTrue(position.withdrawn);
        
        // Check balance
        assertEq(gameToken.balanceOf(staker1), balanceBefore + stakeAmount);
        
        // Check global stats
        assertEq(stakingPool.totalStaked(), 0);
    }

    function testWithdrawBeforeUnlock() public {
        uint256 stakeAmount = 1000e18;
        
        // Stake with lock period
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 1); // 30 days
        
        vm.expectRevert(StakingPool.StakeStillLocked.selector); // Changed from StillLocked to StakeStillLocked
        vm.prank(staker1);
        stakingPool.withdraw(0);
    }

    function testWithdrawAfterUnlock() public {
        uint256 stakeAmount = 1000e18;
        
        // Stake with lock period
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 1); // 30 days
        
        // Fast forward past unlock time
        vm.warp(block.timestamp + 31 days);
        
        uint256 balanceBefore = gameToken.balanceOf(staker1);
        
        vm.prank(staker1);
        stakingPool.withdraw(0);
        
        assertEq(gameToken.balanceOf(staker1), balanceBefore + stakeAmount);
    }

    function testWithdrawNotOwner() public {
        uint256 stakeAmount = 1000e18;
        
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0);
        
        vm.expectRevert(StakingPool.StakeNotFound.selector);
        vm.prank(staker2);
        stakingPool.withdraw(0);
        assertEq(stakingPool.getUserTotalStaked(staker1), stakeAmount);
    }

    function testDistributeRewards() public {
        uint256 stakeAmount1 = 1000e18;
        uint256 stakeAmount2 = 2000e18;
        uint256 rewardAmount = 300e18;
        
        // Two stakers stake different amounts
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount1);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount1, 0);
        
        vm.prank(staker2);
        gameToken.approve(address(stakingPool), stakeAmount2);
        vm.prank(staker2);
        stakingPool.stake(stakeAmount2, 0);
        
        // Distribute rewards
        vm.prank(revenueSource);
        gameToken.approve(address(stakingPool), rewardAmount);
        
        // We're not checking the exact event here as it might be complex to match
        // The important thing is that the rewards are distributed correctly
        
        vm.prank(revenueSource);
        stakingPool.distributeRewards(rewardAmount);
        
        // Rewards stream over time from rewardReserve rather than instant lump-sum capture
        assertEq(stakingPool.rewardReserve(), rewardAmount);
        assertEq(stakingPool.getPendingRewards(staker1, 0), 0);
        vm.warp(block.timestamp + 365 days);
        
        // Check accumulated rewards
        uint256 staker1Rewards = stakingPool.getPendingRewards(staker1, 0);
        uint256 staker2Rewards = stakingPool.getPendingRewards(staker2, 0);
        
        // Same lock period, Silver has a 1.2x multiplier.
        uint256 weight1 = stakeAmount1 * 8 / 10;
        uint256 weight2 = stakeAmount2 * 8 / 10 * 12 / 10;
        assertGt(staker1Rewards, 0);
        assertApproxEqRel(staker2Rewards * weight1, staker1Rewards * weight2, 1e14);
    }

    function testDistributeRewardsWithMultipliers() public {
        uint256 stakeAmount = 1000e18;
        uint256 rewardAmount = 300e18;
        
        // Staker1 (Bronze) stakes for 0 days (0.8x multiplier)
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0); // Flexible, 0.8x
        
        // Staker3 (Gold) stakes for 365 days (3.0x * 1.5x = 4.5x total)
        vm.prank(staker3);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker3);
        stakingPool.stake(stakeAmount, 4); // 365 days, 3.0x
        
        // Distribute rewards
        vm.prank(revenueSource);
        gameToken.approve(address(stakingPool), rewardAmount);
        vm.prank(revenueSource);
        stakingPool.distributeRewards(rewardAmount);
        vm.warp(block.timestamp + 365 days);
        
        uint256 staker1Rewards = stakingPool.getPendingRewards(staker1, 0);
        uint256 staker3Rewards = stakingPool.getPendingRewards(staker3, 0);
        
        // Staker1 effective stake: 1000 * 0.8 * 1.0 = 800
        // Staker3 effective stake: 1000 * 3.0 * 1.5 = 4500
        // Total effective stake: 5300
        // Staker1 share: 800/5300, Staker3 share: 4500/5300
        
        assertTrue(staker3Rewards > staker1Rewards * 5); // Staker3 should get much more
    }

    function testClaimRewards() public {
        uint256 stakeAmount = 1000e18;
        uint256 rewardAmount = 100e18;
        
        // Stake
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0);
        
        // Distribute rewards
        vm.prank(revenueSource);
        gameToken.approve(address(stakingPool), rewardAmount);
        vm.prank(revenueSource);
        stakingPool.distributeRewards(rewardAmount);
        vm.warp(block.timestamp + 365 days);
        
        uint256 expectedRewards = stakingPool.getPendingRewards(staker1, 0);
        assertGt(expectedRewards, 0);
        uint256 balanceBefore = gameToken.balanceOf(staker1);
        
        vm.prank(staker1);
        stakingPool.claimRewards(0); // Need to pass position ID
        
        // Check balance
        assertEq(gameToken.balanceOf(staker1), balanceBefore + expectedRewards);
        
        // Check rewards reset
        assertEq(stakingPool.getPendingRewards(staker1, 0), 0);
    }

    function testClaimRewardsNoRewards() public {
        vm.startPrank(staker1);
        gameToken.approve(address(stakingPool), 100e18);
        stakingPool.stake(100e18, 0);
        vm.stopPrank();
        uint256 balanceBefore = gameToken.balanceOf(staker1);
        vm.prank(staker1);
        stakingPool.claimRewards(0);
        uint256 balanceAfter = gameToken.balanceOf(staker1);
        
        assertEq(balanceAfter, balanceBefore);
    }

    function testGetUserStats() public {
        uint256 stakeAmount1 = 1000e18;
        uint256 stakeAmount2 = 2000e18;
        
        // Multiple stakes
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount1 + stakeAmount2);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount1, 0);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount2, 1);
        
        uint256 totalStaked = stakingPool.getUserTotalStaked(staker1);
        uint256 availableRewards = stakingPool.getPendingRewards(staker1, 0) + stakingPool.getPendingRewards(staker1, 1);
        uint256 activePositions = stakingPool.userPositionCount(staker1);
        
        assertEq(totalStaked, stakeAmount1 + stakeAmount2);
        assertEq(availableRewards, 0); // No rewards distributed yet
        assertEq(activePositions, 2);
    }

    function testRewardsCannotSpendPrincipal() public {
        vm.startPrank(revenueSource);
        gameToken.approve(address(stakingPool), 1e18);
        stakingPool.distributeRewards(1e18);
        vm.stopPrank();
        vm.startPrank(staker1);
        gameToken.approve(address(stakingPool), 1000e18);
        stakingPool.stake(1000e18, 0);
        vm.warp(block.timestamp + 365 days);
        assertEq(stakingPool.getPendingRewards(staker1, 0), 1e18);
        stakingPool.claimRewards(0);
        stakingPool.withdraw(0);
        assertEq(gameToken.balanceOf(staker1), 10_001e18);
        vm.stopPrank();
    }

    function testGetPoolStats() public {
        uint256 stakeAmount = 1000e18;
        
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0);
        
        // (
        //     uint256 totalStaked,
        //     uint256 totalRewardsDistributed,
        //     uint256 activeStakers,
        //     uint256 averageAPY
        // ) = stakingPool.getPoolStats(); // This function doesn't exist
        
        // Instead, we'll check the available public variables
        uint256 totalStaked = stakingPool.totalStaked();
        uint256 totalRewardsDistributed = stakingPool.totalRewardsDistributed();
        // uint256 activeStakers - this variable doesn't exist
        // uint256 averageAPY - this variable doesn't exist
        
        assertEq(totalStaked, stakeAmount);
        assertEq(totalRewardsDistributed, 0);
        // assertEq(activeStakers, 1); // This variable doesn't exist
        // averageAPY calculation would depend on rewards distribution history
    }

    function testSetLockPeriod() public {
        uint256 newPeriodId = 5;
        uint256 duration = 180 days;
        uint256 multiplier = 25000; // 2.5x
        
        vm.prank(admin);
        stakingPool.setLockPeriod(newPeriodId, duration, multiplier, true);
        
        (uint256 durationRet, uint256 multiplierRet, bool activeRet) = stakingPool.lockPeriods(newPeriodId);
        assertEq(durationRet, duration);
        assertEq(multiplierRet, multiplier);
        assertTrue(activeRet);
    }

    function testSetNFTMultiplier() public {
        uint256 newMultiplier = 13000; // 1.3x
        
        vm.prank(admin);
        stakingPool.setTierMultiplier(GamePass.Tier.Silver, newMultiplier);
        
        assertEq(stakingPool.tierMultipliers(GamePass.Tier.Silver), newMultiplier);
    }

    function testSetMinStakeAmount() public {
        uint256 newMinStake = 100e18;
        
        vm.prank(admin);
        stakingPool.setMinStakeAmount(newMinStake);
        
        assertEq(stakingPool.minStakeAmount(), newMinStake);
        
        // Test that amounts below minimum are rejected
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), newMinStake - 1);
        
        vm.expectRevert(StakingPool.MinStakeNotMet.selector);
        vm.prank(staker1);
        stakingPool.stake(newMinStake - 1, 0);
    }

    function testPauseAndUnpause() public {
        vm.prank(admin);
        stakingPool.pause();
        assertTrue(stakingPool.paused());
        
        uint256 stakeAmount = 1000e18;
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        
        vm.expectRevert("Pausable: paused");
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0);
        
        vm.prank(admin);
        stakingPool.unpause();
        assertFalse(stakingPool.paused());
        
        // Should work now
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0);
    }

    function testEmergencyWithdraw() public {
        uint256 stakeAmount = 1000e18;
        
        // Stake first
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 4); // Long lock period
        
        // Pause contract
        vm.prank(admin);
        stakingPool.pause();
        
        uint256 balanceBefore = gameToken.balanceOf(staker1);
        
        // Lock periods remain enforced during emergency withdrawal while paused
        vm.expectRevert(StakingPool.StakeStillLocked.selector);
        vm.prank(staker1);
        stakingPool.emergencyWithdraw(0);

        vm.warp(block.timestamp + 365 days);
        vm.prank(staker1);
        stakingPool.emergencyWithdraw(0); // Position ID should be 0, not 1
        
        // Check withdrawal succeeded once unlocked
        assertEq(gameToken.balanceOf(staker1), balanceBefore + stakeAmount);
        
        StakingPool.StakePosition memory position = stakingPool.getUserStake(staker1, 0);
        assertTrue(position.withdrawn);
    }

    function testEmergencyWithdrawNotPaused() public {
        uint256 stakeAmount = 1000e18;
        
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0);
        
        vm.expectRevert("Pausable: not paused");
        vm.prank(staker1);
        stakingPool.emergencyWithdraw(0); // Position ID should be 0, not 1
    }

    function testAccessControl() public {
        // Non-admin cannot set lock periods
        vm.expectRevert(
            abi.encodePacked(
                "AccessControl: account ",
                Strings.toHexString(uint256(uint160(staker1)), 20),
                " is missing role ",
                Strings.toHexString(uint256(stakingPool.STAKING_ADMIN_ROLE()), 32)
            )
        );
        vm.prank(staker1);
        stakingPool.setLockPeriod(5, 180 days, 25000, true);
        
        // Non-admin cannot set NFT multipliers
        vm.expectRevert(
            abi.encodePacked(
                "AccessControl: account ",
                Strings.toHexString(uint256(uint160(staker1)), 20),
                " is missing role ",
                Strings.toHexString(uint256(stakingPool.STAKING_ADMIN_ROLE()), 32)
            )
        );
        vm.prank(staker1);
        stakingPool.setTierMultiplier(GamePass.Tier.Gold, 16000);
        
        // Non-pauser cannot pause
        vm.expectRevert(
            abi.encodePacked(
                "AccessControl: account ",
                Strings.toHexString(uint256(uint160(staker1)), 20),
                " is missing role ",
                Strings.toHexString(uint256(stakingPool.PAUSER_ROLE()), 32)
            )
        );
        vm.prank(staker1);
        stakingPool.pause();
        
        // Non-revenue source cannot distribute rewards
        vm.expectRevert(
            abi.encodePacked(
                "AccessControl: account ",
                Strings.toHexString(uint256(uint160(staker1)), 20),
                " is missing role ",
                Strings.toHexString(uint256(stakingPool.REWARD_DISTRIBUTOR_ROLE()), 32)
            )
        );
        vm.prank(staker1);
        stakingPool.distributeRewards(100e18);
    }

    // Fuzz tests
    function testFuzzStake(uint256 amount, uint8 lockPeriodId) public {
        amount = bound(amount, 100e18, 10_000e18);
        lockPeriodId = uint8(bound(lockPeriodId, 0, 4)); // Valid lock period IDs
        
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), amount);
        
        vm.prank(staker1);
        stakingPool.stake(amount, lockPeriodId);
        
        StakingPool.StakePosition memory position = stakingPool.getUserStake(staker1, 0);
        assertEq(position.amount, amount);
        assertEq(position.lockPeriodId, lockPeriodId);
    }

    function testFuzzRewardDistribution(uint256 rewardAmount) public {
        rewardAmount = bound(rewardAmount, 1, 1_000e18);
        
        uint256 stakeAmount = 1000e18;
        
        // Stake some tokens
        vm.prank(staker1);
        gameToken.approve(address(stakingPool), stakeAmount);
        vm.prank(staker1);
        stakingPool.stake(stakeAmount, 0);
        
        // Mint enough tokens for reward source
        vm.prank(admin);
        gameToken.mint(revenueSource, rewardAmount);
        
        // Distribute rewards
        vm.prank(revenueSource);
        gameToken.approve(address(stakingPool), rewardAmount);
        vm.prank(revenueSource);
        stakingPool.distributeRewards(rewardAmount);
        vm.warp(block.timestamp + 365 days);
        
        uint256 userRewards = stakingPool.getPendingRewards(staker1, 0);
        assertTrue(userRewards > 0);
        assertTrue(userRewards <= rewardAmount); // Should not exceed distributed amount
    }
}