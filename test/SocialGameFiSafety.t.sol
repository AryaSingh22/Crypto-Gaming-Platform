// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/GameToken.sol";
import "../src/social/SocialGameFi.sol";

contract SocialGameFiSafetyTest is Test {
    GameToken internal token;
    SocialGameFi internal soc;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal charlie = address(0xC0FFEE);
    address internal treasury = address(0x7EA);

    event PoolContributionRefunded(uint256 indexed poolId, address indexed contributor, uint256 amount);

    function setUp() public {
        vm.warp(1_700_000_000);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        soc = new SocialGameFi(address(token), treasury, address(0));

        address[3] memory users = [alice, bob, charlie];
        for (uint256 i = 0; i < 3; i++) {
            token.transfer(users[i], 20_000e18);
            vm.prank(users[i]);
            token.approve(address(soc), type(uint256).max);
        }
    }

    function _createProfileAndPool(
        uint256 target,
        uint256 duration,
        uint256 minContribution
    ) internal returns (uint256 poolId) {
        vm.startPrank(alice);
        soc.createProfile("alice", "", "", "");
        poolId = soc.createCommunityPool(
            "p",
            "",
            SocialGameFi.CommunityPoolType.Gaming,
            target,
            duration,
            true,
            10,
            minContribution
        );
        vm.stopPrank();
    }

    // Flipped proof for PocFunds test_3_CommunityPoolMissedTargetLocksForever
    function test_3_CommunityPoolMissedTargetRefundsContributorEvenWhilePaused() public {
        uint256 bobBefore = token.balanceOf(bob);
        uint256 start = block.timestamp;
        uint256 poolId = _createProfileAndPool(1000e18, 7 days, 1);

        vm.prank(bob);
        soc.contributeToPool(poolId, 600e18);
        assertEq(soc.getPoolContribution(poolId, bob), 600e18);
        assertEq(token.balanceOf(address(soc)), 600e18);

        // One second before expiry: contribution refund reverts, pool still open
        vm.warp(start + 7 days - 1);
        vm.prank(bob);
        vm.expectRevert(SocialGameFi.PoolNotExpired.selector);
        soc.claimPoolRefund(poolId);

        // At exact endTime: contributing is closed, refund works even while paused
        vm.warp(start + 7 days);
        vm.prank(alice);
        vm.expectRevert(SocialGameFi.PoolEnded.selector);
        soc.contributeToPool(poolId, 400e18);
        vm.prank(bob);
        vm.expectRevert(SocialGameFi.PoolStillActive.selector);
        soc.claimPoolCompletionReward(poolId);

        soc.pause();
        vm.expectEmit(true, true, false, true);
        emit PoolContributionRefunded(poolId, bob, 600e18);
        vm.prank(bob);
        soc.claimPoolRefund(poolId);

        assertEq(token.balanceOf(bob), bobBefore, "bob must receive full refund");
        assertEq(token.balanceOf(address(soc)), 0, "no funds left stuck in SocialGameFi");
        assertEq(soc.getPoolContribution(poolId, bob), 0);
        (, , , , uint256 totalContributions, , , bool isActive, ) = soc.getCommunityPool(poolId);
        assertEq(totalContributions, 0);
        assertTrue(isActive);

        // Double refund and non-contributor refund revert
        vm.prank(bob);
        vm.expectRevert(SocialGameFi.NoContribution.selector);
        soc.claimPoolRefund(poolId);
        vm.prank(alice);
        vm.expectRevert(SocialGameFi.NoContribution.selector);
        soc.claimPoolRefund(poolId);
    }

    // Flipped proof for PocFunds test_7_FreeReputationFarming
    function test_7_ZeroContributionRejectedAndNoReputationPerContribution() public {
        uint256 poolId = _createProfileAndPool(1000e18, 7 days, 0);
        (, , , uint256 r0, , , , , ) = soc.getProfile(alice);

        vm.startPrank(alice);
        vm.expectRevert(SocialGameFi.ZeroContribution.selector);
        soc.contributeToPool(poolId, 0);

        // Repeated non-zero contributions grant no reputation either
        for (uint256 i = 0; i < 10; i++) {
            soc.contributeToPool(poolId, 1e18);
        }
        (, , , uint256 r1, , , , , ) = soc.getProfile(alice);
        assertEq(r1, r0, "contributing must not grant reputation");
        vm.stopPrank();

        // After pool expires and contributor refunds, reputation is still unchanged
        vm.warp(block.timestamp + 7 days);
        vm.prank(alice);
        soc.claimPoolRefund(poolId);
        (, , , uint256 r2, , , , , ) = soc.getProfile(alice);
        assertEq(r2, r0, "refunded pool must yield zero reputation");
    }

    function test_MultipleContributorsAndMultipleContributionsFullRefund() public {
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);
        uint256 charlieBefore = token.balanceOf(charlie);
        uint256 fee = soc.poolCreationFee();
        uint256 poolId = _createProfileAndPool(1000e18, 10 days, 10e18);

        vm.prank(bob);
        soc.contributeToPool(poolId, 200e18);
        vm.prank(charlie);
        soc.contributeToPool(poolId, 300e18);
        vm.prank(bob);
        soc.contributeToPool(poolId, 150e18);
        vm.prank(alice);
        soc.contributeToPool(poolId, 100e18);

        assertEq(token.balanceOf(address(soc)), 750e18);
        assertEq(soc.getPoolContribution(poolId, bob), 350e18);

        vm.warp(block.timestamp + 10 days);
        vm.prank(bob);
        soc.claimPoolRefund(poolId);
        assertEq(token.balanceOf(bob), bobBefore);
        assertEq(token.balanceOf(address(soc)), 400e18);

        vm.prank(charlie);
        soc.claimPoolRefund(poolId);
        assertEq(token.balanceOf(charlie), charlieBefore);
        assertEq(token.balanceOf(address(soc)), 100e18);

        vm.prank(alice);
        soc.claimPoolRefund(poolId);
        assertEq(token.balanceOf(alice), aliceBefore - fee);
        assertEq(token.balanceOf(address(soc)), 0);
    }

    function test_CompletedAndNonexistentPoolsCannotBeRefunded() public {
        uint256 poolId = _createProfileAndPool(500e18, 7 days, 1);

        vm.expectRevert(SocialGameFi.PoolDoesNotExist.selector);
        soc.claimPoolRefund(0);
        vm.expectRevert(SocialGameFi.PoolDoesNotExist.selector);
        soc.claimPoolRefund(99);

        vm.prank(bob);
        soc.contributeToPool(poolId, 500e18);
        (, , , uint256 bobRepBeforeClaim, , , , , ) = soc.getProfile(bob);
        assertEq(bobRepBeforeClaim, 0, "no reputation before claiming completion reward");

        // Even after endTime, a finalized pool cannot be refunded
        vm.warp(block.timestamp + 30 days);
        vm.prank(bob);
        vm.expectRevert(SocialGameFi.PoolNotActive.selector);
        soc.claimPoolRefund(poolId);

        // Completion reward grants +50 reputation exactly once
        vm.prank(bob);
        soc.claimPoolCompletionReward(poolId);
        (, , , uint256 bobRepAfterClaim, , , , , ) = soc.getProfile(bob);
        assertEq(bobRepAfterClaim, 50);
    }

    function test_PoolDurationBoundsAndNoFeeChargedOnInvalidParams() public {
        vm.startPrank(alice);
        soc.createProfile("alice", "", "", "");
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 treBefore = token.balanceOf(treasury);

        vm.expectRevert(SocialGameFi.InvalidDuration.selector);
        soc.createCommunityPool("p", "", SocialGameFi.CommunityPoolType.Gaming, 100e18, 0, true, 10, 1);

        uint256 maxDur = soc.MAX_POOL_DURATION();
        assertEq(maxDur, 90 days);
        vm.expectRevert(SocialGameFi.InvalidDuration.selector);
        soc.createCommunityPool("p", "", SocialGameFi.CommunityPoolType.Gaming, 100e18, maxDur + 1, true, 10, 1);

        // Invalid parameters must not charge poolCreationFee
        assertEq(token.balanceOf(alice), aliceBefore);
        assertEq(token.balanceOf(treasury), treBefore);

        // Exact boundary (90 days) succeeds
        uint256 poolId = soc.createCommunityPool(
            "p",
            "",
            SocialGameFi.CommunityPoolType.Gaming,
            100e18,
            maxDur,
            true,
            10,
            1
        );
        assertEq(poolId, 1);
        (, , , , , , uint256 endTime, , ) = soc.getCommunityPool(poolId);
        assertEq(endTime, block.timestamp + 90 days);
        vm.stopPrank();
    }

    function test_RefundRetrySucceedsAfterTokenUnpause() public {
        uint256 bobBefore = token.balanceOf(bob);
        uint256 poolId = _createProfileAndPool(1000e18, 7 days, 1);

        vm.prank(bob);
        soc.contributeToPool(poolId, 400e18);
        vm.warp(block.timestamp + 7 days);

        token.pause();
        vm.prank(bob);
        vm.expectRevert("Pausable: paused");
        soc.claimPoolRefund(poolId);
        assertEq(soc.getPoolContribution(poolId, bob), 400e18, "contribution preserved on failed transfer");

        token.unpause();
        vm.prank(bob);
        soc.claimPoolRefund(poolId);
        assertEq(token.balanceOf(bob), bobBefore);
        assertEq(soc.getPoolContribution(poolId, bob), 0);
    }

    function testFuzz_PoolDurationAndRefund(uint256 duration, uint256 target, uint256 contrib) public {
        duration = bound(duration, 1, 90 days);
        target = bound(target, 2, 10_000e18);
        contrib = bound(contrib, 1, target - 1);

        uint256 poolId = _createProfileAndPool(target, duration, 1);
        uint256 bobBefore = token.balanceOf(bob);

        vm.prank(bob);
        soc.contributeToPool(poolId, contrib);
        vm.warp(block.timestamp + duration);

        soc.pause();
        vm.prank(bob);
        soc.claimPoolRefund(poolId);
        assertEq(token.balanceOf(bob), bobBefore);
        assertEq(token.balanceOf(address(soc)), 0);
    }
}

contract SocialGameFiHandler is Test {
    SocialGameFi internal soc;
    GameToken internal token;
    address internal alice;
    address internal bob;
    address internal charlie;

    mapping(uint256 => mapping(address => uint256)) public expectedContributions;
    uint256 public expectedUnrefundedActive;

    constructor(
        SocialGameFi soc_,
        GameToken token_,
        address alice_,
        address bob_,
        address charlie_
    ) {
        soc = soc_;
        token = token_;
        alice = alice_;
        bob = bob_;
        charlie = charlie_;
    }

    function _user(uint256 seed) internal view returns (address) {
        uint256 idx = seed % 3;
        if (idx == 0) return alice;
        if (idx == 1) return bob;
        return charlie;
    }

    function createPool(uint256 userSeed, uint256 targetSeed, uint256 durationSeed) external {
        if (soc.poolCount() >= 12) return;
        address user = _user(userSeed);
        uint256 target = bound(targetSeed, 10e18, 1_000e18);
        uint256 duration = bound(durationSeed, 1, 90 days);
        vm.prank(user);
        try soc.createCommunityPool(
            "pool",
            "desc",
            SocialGameFi.CommunityPoolType.Gaming,
            target,
            duration,
            true,
            10,
            1
        ) {} catch {}
    }

    function contribute(uint256 userSeed, uint256 poolSeed, uint256 amountSeed) external {
        uint256 count = soc.poolCount();
        if (count == 0) return;
        uint256 poolId = (poolSeed % count) + 1;
        address user = _user(userSeed);
        uint256 amount = bound(amountSeed, 0, 600e18);

        (, , , , uint256 totalBefore, , , bool activeBefore, ) = soc.getCommunityPool(poolId);
        vm.prank(user);
        try soc.contributeToPool(poolId, amount) {
            (, , , , , , , bool activeAfter, ) = soc.getCommunityPool(poolId);
            if (activeAfter) {
                expectedContributions[poolId][user] += amount;
                expectedUnrefundedActive += amount;
            } else if (activeBefore) {
                // Pool finalized during this contribution; remove prior active contributions from expectation
                expectedUnrefundedActive -= totalBefore;
                expectedContributions[poolId][alice] = 0;
                expectedContributions[poolId][bob] = 0;
                expectedContributions[poolId][charlie] = 0;
            }
        } catch {}
    }

    function claimRefund(uint256 userSeed, uint256 poolSeed, bool pauseToken) external {
        uint256 count = soc.poolCount();
        if (count == 0) return;
        uint256 poolId = (poolSeed % count) + 1;
        address user = _user(userSeed);

        bool wasPaused = token.paused();
        if (pauseToken && !wasPaused) token.pause();

        uint256 prev = expectedContributions[poolId][user];
        vm.prank(user);
        try soc.claimPoolRefund(poolId) {
            expectedContributions[poolId][user] = 0;
            expectedUnrefundedActive -= prev;
        } catch {}

        if (pauseToken && !wasPaused) token.unpause();
    }

    function claimReward(uint256 userSeed, uint256 poolSeed) external {
        uint256 count = soc.poolCount();
        if (count == 0) return;
        uint256 poolId = (poolSeed % count) + 1;
        vm.prank(_user(userSeed));
        try soc.claimPoolCompletionReward(poolId) {} catch {}
    }

    function warpTime(uint256 delta) external {
        vm.warp(block.timestamp + bound(delta, 0, 30 days));
    }

    function togglePause() external {
        if (soc.paused()) soc.unpause();
        else soc.pause();
    }
}

contract SocialGameFiSolvencyInvariantTest is Test {
    GameToken internal token;
    SocialGameFi internal soc;
    SocialGameFiHandler internal handler;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal charlie = address(0xC0FFEE);
    address internal treasury = address(0x7EA);

    function setUp() public {
        vm.warp(1_700_000_000);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        soc = new SocialGameFi(address(token), treasury, address(0));

        address[3] memory users = [alice, bob, charlie];
        string[3] memory names = ["alice", "bob", "charlie"];
        for (uint256 i = 0; i < 3; i++) {
            token.transfer(users[i], 100_000e18);
            vm.startPrank(users[i]);
            token.approve(address(soc), type(uint256).max);
            soc.createProfile(names[i], "", "", "");
            vm.stopPrank();
        }

        handler = new SocialGameFiHandler(soc, token, alice, bob, charlie);
        token.grantRole(token.PAUSER_ROLE(), address(handler));
        soc.grantRole(soc.SOCIAL_ADMIN_ROLE(), address(handler));
        targetContract(address(handler));
    }

    function invariant_BalanceCoversUnrefundedContributions() public view {
        uint256 count = soc.poolCount();
        uint256 sumActive;

        for (uint256 id = 1; id <= count; id++) {
            (, , , , uint256 totalContributions, , , bool isActive, ) = soc.getCommunityPool(id);
            if (isActive) {
                uint256 userSum =
                    soc.getPoolContribution(id, alice) +
                    soc.getPoolContribution(id, bob) +
                    soc.getPoolContribution(id, charlie);
                assertEq(totalContributions, userSum, "active pool total matches contributor sum");
                assertEq(
                    soc.getPoolContribution(id, alice),
                    handler.expectedContributions(id, alice),
                    "alice contribution matches ledger"
                );
                assertEq(
                    soc.getPoolContribution(id, bob),
                    handler.expectedContributions(id, bob),
                    "bob contribution matches ledger"
                );
                assertEq(
                    soc.getPoolContribution(id, charlie),
                    handler.expectedContributions(id, charlie),
                    "charlie contribution matches ledger"
                );
                sumActive += totalContributions;
            }
        }

        assertEq(sumActive, handler.expectedUnrefundedActive(), "active pool sum matches expected ledger");
        assertGe(
            token.balanceOf(address(soc)),
            sumActive,
            "SocialGameFi balance must cover all unrefunded contributions"
        );
    }
}
