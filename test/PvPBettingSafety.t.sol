// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "../src/GameToken.sol";
import "../src/GamePass.sol";
import "../src/PvPBetting.sol";
import "../src/VRFGameBase.sol";

/// @dev Minimal ERC20 helper that selectively fails or returns non-standard ABI responses
///      to exercise VRFGameBase._tryTransferOrOwe in PvPBetting payouts and refunds.
contract PvPFlakyERC20 is ERC20 {
    mapping(address => uint8) public modeFor; // 0 = normal, 1 = revert, 2 = return false, 3 = malformed word, 4 = empty return

    constructor() ERC20("Flaky", "FLK") {
        _mint(msg.sender, 1_000_000e18);
    }

    function setMode(address recipient, uint8 mode) external {
        modeFor[recipient] = mode;
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        uint8 mode = modeFor[to];
        if (mode != 0) {
            if (mode == 1) revert("blocked transfer");
            if (mode == 2) return false;
            if (mode == 3) {
                assembly ("memory-safe") {
                    mstore(0x00, 2)
                    return(0x00, 0x20)
                }
            }
            if (mode == 4) {
                _transfer(msg.sender, to, amount);
                assembly ("memory-safe") {
                    return(0x00, 0x00)
                }
            }
        }
        return super.transfer(to, amount);
    }
}

contract PvPBettingSafetyTest is Test {
    VRFCoordinatorV2_5Mock internal vrf;
    uint256 internal sub;
    GameToken internal token;
    GamePass internal pass;
    PvPBetting internal pvp;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal charlie = address(0xC0FFEE);
    address internal provider1 = address(0xF100);
    address internal provider2 = address(0xF200);
    address internal treasury = address(0x7EA);

    event BetRefunded(
        uint256 indexed betId,
        address indexed creator,
        address indexed opponent,
        uint256 amountPerPlayer
    );

    function setUp() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        vrf = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        sub = vrf.createSubscription();
        vrf.fundSubscription(sub, 100 ether);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        pass = new GamePass("P", "P", "", treasury, address(this));
        pvp = new PvPBetting(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(token),
            address(pass),
            treasury,
            10e18,
            1000e18,
            address(this)
        );
        vrf.addConsumer(sub, address(pvp));
        pvp.setTrustedProvider(provider1, true);
        pvp.setTrustedProvider(provider2, true);

        address[3] memory users = [alice, bob, charlie];
        for (uint256 i = 0; i < 3; i++) {
            token.transfer(users[i], 20_000e18);
            vm.prank(users[i]);
            token.approve(address(pvp), type(uint256).max);
        }
        pass.adminMint(alice, GamePass.Tier.Bronze);
        pass.adminMint(bob, GamePass.Tier.Bronze);
        pass.adminMint(charlie, GamePass.Tier.Bronze);
    }

    function _createAndAccept(
        uint256 amount,
        PvPBetting.BetType betType
    ) internal returns (uint256 betId) {
        betId = pvp.nextBetId();
        vm.prank(alice);
        pvp.createBet(amount, betType, "bet", bytes32(0), true);
        vm.prank(bob);
        pvp.acceptBet(betId, false);
    }

    function _fulfill(uint256 req, uint256 word) internal {
        _fulfillFor(address(pvp), req, word);
    }

    function _fulfillFor(address consumer, uint256 req, uint256 word) internal {
        uint256[] memory words = new uint256[](1);
        words[0] = word;
        vrf.fulfillRandomWordsWithOverride(req, consumer, words);
    }

    // Flipped regression test for PocFunds test_2_PvPCoinFlipStuckAfterFailedCallback
    function test_2_PvPCoinFlipCompletesWhenTokenPausedAndRecordsOwed() public {
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);
        uint256 betId = _createAndAccept(1000e18, PvPBetting.BetType.CoinFlip);
        uint256 req = pvp.getBet(betId).vrfRequestId;

        token.pause();
        _fulfill(req, 0); // Heads -> alice wins
        token.unpause();

        PvPBetting.Bet memory bet = pvp.getBet(betId);
        assertEq(uint256(bet.status), uint256(PvPBetting.BetStatus.Completed), "bet must complete when token paused");
        assertEq(bet.winner, alice, "winner must be recorded");
        assertEq(pvp.userActiveBets(alice), 0, "alice active bets decremented");
        assertEq(pvp.userActiveBets(bob), 0, "bob active bets decremented");
        assertFalse(pvp.canRefundBet(betId));

        uint256 expectedFee = (2000e18 * uint256(pvp.platformFeeBps())) / 10000;
        uint256 expectedPayout = 2000e18 - expectedFee;
        assertEq(pvp.owed(alice), expectedPayout);
        assertEq(pvp.owed(treasury), expectedFee);
        assertEq(pvp.totalOwed(), 2000e18);

        // Anyone can withdraw owed balances even while PvPBetting is paused
        pvp.pause();
        vm.prank(charlie);
        pvp.withdrawOwed(alice);
        vm.prank(charlie);
        pvp.withdrawOwed(treasury);

        assertEq(pvp.owed(alice), 0);
        assertEq(pvp.owed(treasury), 0);
        assertEq(pvp.totalOwed(), 0);
        assertEq(token.balanceOf(alice), aliceBefore - 1000e18 + expectedPayout);
        assertEq(token.balanceOf(bob), bobBefore - 1000e18);
        assertEq(token.balanceOf(treasury), expectedFee);
        assertEq(token.balanceOf(address(pvp)), 0);

        vm.expectRevert(VRFGameBase.NoOwedBalance.selector);
        pvp.withdrawOwed(alice);
    }

    function test_CoinFlipRefundAfter48HoursNoFeeAndLateCallbackIgnored() public {
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);
        uint256 acceptTime = block.timestamp;
        uint256 betId = _createAndAccept(500e18, PvPBetting.BetType.CoinFlip);
        uint256 req = pvp.getBet(betId).vrfRequestId;

        assertEq(pvp.betAcceptedAt(betId), acceptTime);
        assertEq(pvp.requestCoordinator(req), address(vrf));

        // 1 second before 48 hours: cannot refund
        vm.warp(acceptTime + pvp.VRF_REFUND_DELAY() - 1);
        assertFalse(pvp.canRefundBet(betId));
        vm.prank(charlie);
        vm.expectRevert(PvPBetting.TooEarlyToRefund.selector);
        pvp.refundExpiredBet(betId);

        // At exact 48 hours: anyone can refund while paused, with zero fee
        vm.warp(acceptTime + pvp.VRF_REFUND_DELAY());
        assertTrue(pvp.canRefundBet(betId));
        pvp.pause();

        vm.expectEmit(true, true, true, true);
        emit BetRefunded(betId, alice, bob, 500e18);
        vm.prank(charlie);
        pvp.refundExpiredBet(betId);

        assertEq(uint256(pvp.getBet(betId).status), uint256(PvPBetting.BetStatus.Cancelled));
        assertEq(token.balanceOf(alice), aliceBefore);
        assertEq(token.balanceOf(bob), bobBefore);
        assertEq(token.balanceOf(treasury), 0);
        assertEq(token.balanceOf(address(pvp)), 0);
        assertEq(pvp.userActiveBets(alice), 0);
        assertEq(pvp.userActiveBets(bob), 0);
        assertEq(pvp.getUserActiveBets(alice).length, 0);
        assertEq(pvp.getUserActiveBets(bob).length, 0);
        assertFalse(pvp.canRefundBet(betId));

        // Double refund reverts
        vm.expectRevert(PvPBetting.BetNotRefundable.selector);
        pvp.refundExpiredBet(betId);

        // Late VRF callback does nothing
        _fulfill(req, 0);
        PvPBetting.Bet memory bet = pvp.getBet(betId);
        assertEq(uint256(bet.status), uint256(PvPBetting.BetStatus.Cancelled));
        assertEq(bet.winner, address(0));
        assertEq(pvp.totalOwed(), 0);
    }

    function test_SkillAndCustomRefundAfter7DaysNoResultAndRejectLateSubmit() public {
        PvPBetting.BetType[2] memory types = [
            PvPBetting.BetType.SkillBased,
            PvPBetting.BetType.CustomProp
        ];

        for (uint256 i = 0; i < types.length; i++) {
            uint256 aliceBefore = token.balanceOf(alice);
            uint256 bobBefore = token.balanceOf(bob);
            uint256 acceptTime = block.timestamp;
            uint256 betId = _createAndAccept(250e18, types[i]);

            assertEq(pvp.betAcceptedAt(betId), acceptTime);
            assertEq(pvp.betDisputedAt(betId), 0);

            vm.warp(acceptTime + pvp.RESULT_TIMEOUT() - 1);
            assertFalse(pvp.canRefundBet(betId));
            vm.prank(charlie);
            vm.expectRevert(PvPBetting.TooEarlyToRefund.selector);
            pvp.refundExpiredBet(betId);

            // At exact 7 days: first submitResult must revert so loser cannot race a refund
            vm.warp(acceptTime + pvp.RESULT_TIMEOUT());
            assertTrue(pvp.canRefundBet(betId));
            vm.prank(provider1);
            vm.expectRevert(PvPBetting.ResultDeadlinePassed.selector);
            pvp.submitResult(betId, keccak256("late"), alice);

            pvp.pause();
            vm.prank(charlie);
            pvp.refundExpiredBet(betId);
            pvp.unpause();

            assertEq(uint256(pvp.getBet(betId).status), uint256(PvPBetting.BetStatus.Cancelled));
            assertEq(token.balanceOf(alice), aliceBefore);
            assertEq(token.balanceOf(bob), bobBefore);
            assertEq(token.balanceOf(treasury), 0);
            assertEq(pvp.userActiveBets(alice), 0);
            assertEq(pvp.userActiveBets(bob), 0);

            // Subsequent submitResult still rejected
            vm.prank(provider1);
            vm.expectRevert(PvPBetting.BetNotAccepted.selector);
            pvp.submitResult(betId, keccak256("late2"), alice);
        }
    }

    function test_UndisputedResultIsFinalizableOnlyNeverRefundable() public {
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);
        uint256 acceptTime = block.timestamp;
        uint256 betId = _createAndAccept(400e18, PvPBetting.BetType.SkillBased);

        // First result submitted 1 second before RESULT_TIMEOUT succeeds
        vm.warp(acceptTime + pvp.RESULT_TIMEOUT() - 1);
        bytes32 resHash = keccak256("fair-result");
        vm.prank(provider1);
        pvp.submitResult(betId, resHash, alice);

        // Confirming duplicate result leaves it WaitingResult and undisputed
        vm.prank(provider2);
        pvp.submitResult(betId, resHash, alice);
        assertEq(uint256(pvp.getBet(betId).status), uint256(PvPBetting.BetStatus.WaitingResult));

        // Even far past 7 days and 30 days, an undisputed result cannot be refunded
        vm.warp(acceptTime + 365 days);
        assertFalse(pvp.canRefundBet(betId));
        vm.prank(charlie);
        vm.expectRevert(PvPBetting.BetNotRefundable.selector);
        pvp.refundExpiredBet(betId);

        // Dispute window has closed
        vm.prank(bob);
        vm.expectRevert(PvPBetting.DisputeWindowClosed.selector);
        pvp.disputeBet(betId);

        // Only finalizeResult settles it (works while paused)
        pvp.pause();
        vm.prank(charlie);
        pvp.finalizeResult(betId);

        uint256 expectedFee = (800e18 * uint256(pvp.platformFeeBps())) / 10000;
        uint256 expectedPayout = 800e18 - expectedFee;
        assertEq(uint256(pvp.getBet(betId).status), uint256(PvPBetting.BetStatus.Completed));
        assertEq(token.balanceOf(alice), aliceBefore - 400e18 + expectedPayout);
        assertEq(token.balanceOf(bob), bobBefore - 400e18);
        assertEq(token.balanceOf(treasury), expectedFee);
        assertEq(pvp.userActiveBets(alice), 0);
        assertEq(pvp.userActiveBets(bob), 0);
    }

    function test_DisputedBetsRefundAfter30DaysAndRejectLateResolve() public {
        // Case 1: SkillBased disputed via participant disputeBet()
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);
        uint256 betId1 = _createAndAccept(300e18, PvPBetting.BetType.SkillBased);

        // First result submitted at day 6, disputed at day 6 + 30 min
        vm.warp(block.timestamp + 6 days);
        vm.prank(provider1);
        pvp.submitResult(betId1, keccak256("r1"), alice);
        vm.warp(block.timestamp + 30 minutes);
        uint256 disputeTime1 = block.timestamp;
        vm.prank(bob);
        pvp.disputeBet(betId1);
        assertEq(pvp.betDisputedAt(betId1), disputeTime1);

        // Still not refundable 1 second before 30 days
        vm.warp(disputeTime1 + pvp.DISPUTE_RESOLUTION_TIMEOUT() - 1);
        assertFalse(pvp.canRefundBet(betId1));
        vm.expectRevert(PvPBetting.TooEarlyToRefund.selector);
        pvp.refundExpiredBet(betId1);

        // At exact 30 days: resolveDispute rejected, refund succeeds with no fee while paused
        vm.warp(disputeTime1 + pvp.DISPUTE_RESOLUTION_TIMEOUT());
        assertTrue(pvp.canRefundBet(betId1));
        vm.expectRevert(PvPBetting.DisputeResolutionDeadlinePassed.selector);
        pvp.resolveDispute(betId1, alice);

        pvp.pause();
        vm.prank(charlie);
        pvp.refundExpiredBet(betId1);
        pvp.unpause();

        assertEq(uint256(pvp.getBet(betId1).status), uint256(PvPBetting.BetStatus.Cancelled));
        assertEq(token.balanceOf(alice), aliceBefore);
        assertEq(token.balanceOf(bob), bobBefore);
        assertEq(token.balanceOf(treasury), 0);
        assertEq(pvp.userActiveBets(alice), 0);
        assertEq(pvp.userActiveBets(bob), 0);

        // Case 2: CustomProp disputed via conflicting submitResult()
        uint256 betId2 = _createAndAccept(200e18, PvPBetting.BetType.CustomProp);
        vm.prank(provider1);
        pvp.submitResult(betId2, keccak256("p1"), alice);
        vm.warp(block.timestamp + 10 minutes);
        uint256 disputeTime2 = block.timestamp;
        vm.prank(provider2);
        pvp.submitResult(betId2, keccak256("p2"), bob);
        assertEq(pvp.betDisputedAt(betId2), disputeTime2);

        // resolveDispute still works 1 second before 30-day deadline
        vm.warp(disputeTime2 + pvp.DISPUTE_RESOLUTION_TIMEOUT() - 1);
        pvp.resolveDispute(betId2, bob);
        assertEq(uint256(pvp.getBet(betId2).status), uint256(PvPBetting.BetStatus.Completed));
        assertEq(pvp.getBet(betId2).winner, bob);
        assertEq(pvp.userActiveBets(alice), 0);
        assertEq(pvp.userActiveBets(bob), 0);

        // Case 3: CustomProp disputed via conflicting submitResult() expires after 30 days
        aliceBefore = token.balanceOf(alice);
        bobBefore = token.balanceOf(bob);
        uint256 betId3 = _createAndAccept(150e18, PvPBetting.BetType.CustomProp);
        vm.prank(provider1);
        pvp.submitResult(betId3, keccak256("c1"), alice);
        uint256 disputeTime3 = block.timestamp;
        vm.prank(provider2);
        pvp.submitResult(betId3, keccak256("c2"), bob);

        vm.warp(disputeTime3 + pvp.DISPUTE_RESOLUTION_TIMEOUT());
        vm.expectRevert(PvPBetting.DisputeResolutionDeadlinePassed.selector);
        pvp.resolveDispute(betId3, bob);
        vm.prank(charlie);
        pvp.refundExpiredBet(betId3);

        assertEq(token.balanceOf(alice), aliceBefore);
        assertEq(token.balanceOf(bob), bobBefore);
        assertEq(pvp.userActiveBets(alice), 0);
        assertEq(pvp.userActiveBets(bob), 0);
    }

    function test_FinalizeAndResolveDrawUseTryElseOweWhenTokenPaused() public {
        // Draw via finalizeResult with odd 1-wei fee dropped
        pvp.setBetLimits(1, 1000e18);
        uint256 betId1 = _createAndAccept(30, PvPBetting.BetType.SkillBased);
        vm.prank(provider1);
        pvp.submitResult(betId1, keccak256("draw"), address(0));
        vm.warp(block.timestamp + 2 hours);

        token.pause();
        pvp.finalizeResult(betId1);
        assertEq(pvp.owed(alice), 30);
        assertEq(pvp.owed(bob), 30);
        assertEq(pvp.owed(treasury), 0);
        assertEq(pvp.totalOwed(), 60);

        // Win via resolveDispute while token paused
        token.unpause();
        uint256 betId2 = _createAndAccept(100e18, PvPBetting.BetType.CustomProp);
        vm.prank(provider1);
        pvp.submitResult(betId2, keccak256("r1"), alice);
        vm.prank(bob);
        pvp.disputeBet(betId2);

        token.pause();
        pvp.resolveDispute(betId2, bob);
        token.unpause();

        uint256 fee = (200e18 * uint256(pvp.platformFeeBps())) / 10000;
        assertEq(pvp.owed(alice), 30);
        assertEq(pvp.owed(bob), 30 + (200e18 - fee));
        assertEq(pvp.owed(treasury), fee);
        assertEq(pvp.totalOwed(), 60 + 200e18);

        pvp.withdrawOwed(alice);
        pvp.withdrawOwed(bob);
        pvp.withdrawOwed(treasury);
        assertEq(pvp.totalOwed(), 0);
        assertEq(token.balanceOf(address(pvp)), 0);
    }

    function test_FlakyERC20TryElseOweOnRefundAndPayout() public {
        PvPFlakyERC20 flaky = new PvPFlakyERC20();
        PvPBetting fpvp = new PvPBetting(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(flaky),
            address(pass),
            treasury,
            10e18,
            1000e18,
            address(this)
        );
        vrf.addConsumer(sub, address(fpvp));
        flaky.transfer(alice, 5_000e18);
        flaky.transfer(bob, 5_000e18);
        vm.prank(alice);
        flaky.approve(address(fpvp), type(uint256).max);
        vm.prank(bob);
        flaky.approve(address(fpvp), type(uint256).max);

        // Refund: creator reverts (mode 1), opponent succeeds normally -> opponent is NOT blocked
        uint256 bobBefore = flaky.balanceOf(bob);
        vm.prank(alice);
        fpvp.createBet(100e18, PvPBetting.BetType.CoinFlip, "", 0, true);
        vm.prank(bob);
        fpvp.acceptBet(1, false);
        vm.warp(block.timestamp + fpvp.VRF_REFUND_DELAY());

        flaky.setMode(alice, 1);
        vm.prank(charlie);
        fpvp.refundExpiredBet(1);
        assertEq(flaky.balanceOf(bob), bobBefore);
        assertEq(fpvp.owed(alice), 100e18);
        assertEq(fpvp.owed(bob), 0);
        assertEq(fpvp.userActiveBets(alice), 0);
        assertEq(fpvp.userActiveBets(bob), 0);

        flaky.setMode(alice, 0);
        uint256 aliceBeforeWithdraw = flaky.balanceOf(alice);
        fpvp.withdrawOwed(alice);
        assertEq(flaky.balanceOf(alice), aliceBeforeWithdraw + 100e18);

        // Callback payout: winner returns false (mode 2), treasury malformed word (mode 3) -> both owed
        vm.prank(alice);
        fpvp.createBet(100e18, PvPBetting.BetType.CoinFlip, "", 0, true);
        vm.prank(bob);
        fpvp.acceptBet(2, false);
        flaky.setMode(alice, 2);
        flaky.setMode(treasury, 3);
        _fulfillFor(address(fpvp), fpvp.getBet(2).vrfRequestId, 0); // Heads -> alice wins
        uint256 fee = (200e18 * uint256(fpvp.platformFeeBps())) / 10000;
        assertEq(fpvp.owed(alice), 200e18 - fee);
        assertEq(fpvp.owed(treasury), fee);

        // Callback payout: winner empty return (mode 4) succeeds immediately, treasury normal
        flaky.setMode(alice, 4);
        flaky.setMode(treasury, 0);
        uint256 aliceBeforeEmpty = flaky.balanceOf(alice);
        uint256 treBeforeEmpty = flaky.balanceOf(treasury);
        vm.prank(alice);
        fpvp.createBet(100e18, PvPBetting.BetType.CoinFlip, "", 0, true);
        vm.prank(bob);
        fpvp.acceptBet(3, false);
        _fulfillFor(address(fpvp), fpvp.getBet(3).vrfRequestId, 0); // Heads -> alice wins
        assertEq(flaky.balanceOf(alice), aliceBeforeEmpty - 100e18 + (200e18 - fee));
        assertEq(flaky.balanceOf(treasury), treBeforeEmpty + fee);
        assertEq(fpvp.owed(alice), 200e18 - fee); // unchanged from bet 2
        assertEq(fpvp.owed(treasury), fee); // unchanged from bet 2
    }

    function test_RefundWhileTokenPausedRecordsOwedAndReleasesSlots() public {
        pvp.setMaxActiveBets(1);
        uint256 betId = _createAndAccept(100e18, PvPBetting.BetType.CoinFlip);
        assertEq(pvp.userActiveBets(alice), 1);
        assertEq(pvp.userActiveBets(bob), 1);

        vm.warp(block.timestamp + pvp.VRF_REFUND_DELAY());
        token.pause();
        vm.prank(charlie);
        pvp.refundExpiredBet(betId);
        token.unpause();

        assertEq(pvp.owed(alice), 100e18);
        assertEq(pvp.owed(bob), 100e18);
        assertEq(pvp.totalOwed(), 200e18);
        assertEq(pvp.userActiveBets(alice), 0);
        assertEq(pvp.userActiveBets(bob), 0);

        // Players can immediately open a new bet after refund
        vm.prank(alice);
        pvp.createBet(50e18, PvPBetting.BetType.CoinFlip, "new", bytes32(0), true);
        assertEq(pvp.userActiveBets(alice), 1);

        pvp.withdrawOwed(alice);
        pvp.withdrawOwed(bob);
        assertEq(pvp.totalOwed(), 0);
        assertEq(token.balanceOf(address(pvp)), 50e18);
    }

    function test_CoordinatorSwapAndUnknownRequestIgnored() public {
        uint256 betId = _createAndAccept(200e18, PvPBetting.BetType.CoinFlip);
        uint256 req = pvp.getBet(betId).vrfRequestId;

        // Owner swaps coordinator and attempts to fulfill old request with chosen outcome
        pvp.setCoordinator(address(this));
        uint256[] memory words = new uint256[](1);
        words[0] = 1; // Tails -> would pick bob
        pvp.rawFulfillRandomWords(req, words);

        // Bet must remain WaitingResult (swap cannot force an outcome)
        PvPBetting.Bet memory bet = pvp.getBet(betId);
        assertEq(uint256(bet.status), uint256(PvPBetting.BetStatus.WaitingResult));
        assertEq(bet.winner, address(0));

        // Unknown request ID also returns cleanly without reverting or mutating state
        pvp.rawFulfillRandomWords(999999, words);
        assertEq(uint256(pvp.getBet(0).status), 0);

        // After 48 hours both players recover full stakes with no fee
        vm.warp(block.timestamp + pvp.VRF_REFUND_DELAY());
        vm.prank(charlie);
        pvp.refundExpiredBet(betId);
        assertEq(uint256(pvp.getBet(betId).status), uint256(PvPBetting.BetStatus.Cancelled));
        assertEq(pvp.userActiveBets(alice), 0);
        assertEq(pvp.userActiveBets(bob), 0);
    }

    function test_NonexistentOpenAndCompletedBetsNotRefundable() public {
        assertFalse(pvp.canRefundBet(999));
        vm.expectRevert(PvPBetting.BetNotFound.selector);
        pvp.refundExpiredBet(999);

        // Open bet
        vm.prank(alice);
        pvp.createBet(100e18, PvPBetting.BetType.CoinFlip, "open", bytes32(0), true);
        vm.warp(block.timestamp + 365 days);
        assertFalse(pvp.canRefundBet(1));
        vm.expectRevert(PvPBetting.BetNotRefundable.selector);
        pvp.refundExpiredBet(1);
        vm.prank(alice);
        pvp.cancelBet(1);

        // Completed bet
        uint256 betId = _createAndAccept(100e18, PvPBetting.BetType.CoinFlip);
        _fulfill(pvp.getBet(betId).vrfRequestId, 0);
        vm.warp(block.timestamp + 365 days);
        assertFalse(pvp.canRefundBet(betId));
        vm.expectRevert(PvPBetting.BetNotRefundable.selector);
        pvp.refundExpiredBet(betId);
    }
}

contract PvPBettingHandler is Test {
    VRFCoordinatorV2_5Mock internal vrf;
    GameToken internal token;
    PvPBetting internal pvp;
    address internal alice;
    address internal bob;
    address internal charlie;
    address internal provider1;
    address internal provider2;
    address internal treasury;

    constructor(
        VRFCoordinatorV2_5Mock vrf_,
        GameToken token_,
        PvPBetting pvp_,
        address alice_,
        address bob_,
        address charlie_,
        address provider1_,
        address provider2_,
        address treasury_
    ) {
        vrf = vrf_;
        token = token_;
        pvp = pvp_;
        alice = alice_;
        bob = bob_;
        charlie = charlie_;
        provider1 = provider1_;
        provider2 = provider2_;
        treasury = treasury_;
    }

    function _player(uint256 seed) internal view returns (address) {
        uint256 idx = seed % 3;
        if (idx == 0) return alice;
        if (idx == 1) return bob;
        return charlie;
    }

    function createBet(uint256 playerSeed, uint256 amountSeed, uint256 typeSeed) external {
        address player = _player(playerSeed);
        uint256 amount = bound(amountSeed, 10e18, 500e18);
        PvPBetting.BetType betType = PvPBetting.BetType(typeSeed % 3);
        vm.prank(player);
        try pvp.createBet(amount, betType, "inv", bytes32(0), (amountSeed & 1) == 0) {} catch {}
    }

    function acceptBet(uint256 playerSeed, uint256 betSeed) external {
        uint256 total = pvp.totalBets();
        if (total == 0) return;
        uint256 betId = (betSeed % total) + 1;
        address player = _player(playerSeed);
        vm.prank(player);
        try pvp.acceptBet(betId, (betSeed & 1) == 0) {} catch {}
    }

    function cancelBet(uint256 playerSeed, uint256 betSeed) external {
        uint256 total = pvp.totalBets();
        if (total == 0) return;
        uint256 betId = (betSeed % total) + 1;
        address player = _player(playerSeed);
        vm.prank(player);
        try pvp.cancelBet(betId) {} catch {}
    }

    function fulfillCoinFlip(uint256 betSeed, uint256 word, bool pauseToken) external {
        uint256 total = pvp.totalBets();
        if (total == 0) return;
        uint256 betId = (betSeed % total) + 1;
        PvPBetting.Bet memory bet = pvp.getBet(betId);
        if (bet.betType != PvPBetting.BetType.CoinFlip || bet.vrfRequestId == 0) return;

        bool wasPaused = token.paused();
        if (pauseToken && !wasPaused) token.pause();

        uint256[] memory words = new uint256[](1);
        words[0] = word;
        try vrf.fulfillRandomWordsWithOverride(bet.vrfRequestId, address(pvp), words) {} catch {}

        if (pauseToken && !wasPaused) token.unpause();
    }

    function submitResult(uint256 betSeed, uint256 winnerSeed, bool useProvider2, bool pauseToken) external {
        uint256 total = pvp.totalBets();
        if (total == 0) return;
        uint256 betId = (betSeed % total) + 1;
        PvPBetting.Bet memory bet = pvp.getBet(betId);
        address winner;
        uint256 pick = winnerSeed % 3;
        if (pick == 0) winner = bet.creator;
        else if (pick == 1) winner = bet.opponent;
        else winner = address(0);

        bool wasPaused = token.paused();
        if (pauseToken && !wasPaused) token.pause();

        bytes32 resHash = keccak256(abi.encode(betId, winner, useProvider2));
        vm.prank(useProvider2 ? provider2 : provider1);
        try pvp.submitResult(betId, resHash, winner) {} catch {}

        if (pauseToken && !wasPaused) token.unpause();
    }

    function disputeBet(uint256 playerSeed, uint256 betSeed) external {
        uint256 total = pvp.totalBets();
        if (total == 0) return;
        uint256 betId = (betSeed % total) + 1;
        vm.prank(_player(playerSeed));
        try pvp.disputeBet(betId) {} catch {}
    }

    function finalizeResult(uint256 betSeed, bool pauseToken) external {
        uint256 total = pvp.totalBets();
        if (total == 0) return;
        uint256 betId = (betSeed % total) + 1;

        bool wasPaused = token.paused();
        if (pauseToken && !wasPaused) token.pause();

        try pvp.finalizeResult(betId) {} catch {}

        if (pauseToken && !wasPaused) token.unpause();
    }

    function resolveDispute(uint256 betSeed, uint256 winnerSeed, bool pauseToken) external {
        uint256 total = pvp.totalBets();
        if (total == 0) return;
        uint256 betId = (betSeed % total) + 1;
        PvPBetting.Bet memory bet = pvp.getBet(betId);
        address winner;
        uint256 pick = winnerSeed % 3;
        if (pick == 0) winner = bet.creator;
        else if (pick == 1) winner = bet.opponent;
        else winner = address(0);

        bool wasPaused = token.paused();
        if (pauseToken && !wasPaused) token.pause();

        try pvp.resolveDispute(betId, winner) {} catch {}

        if (pauseToken && !wasPaused) token.unpause();
    }

    function refundExpiredBet(uint256 betSeed, bool pauseToken) external {
        uint256 total = pvp.totalBets();
        if (total == 0) return;
        uint256 betId = (betSeed % total) + 1;

        bool wasPaused = token.paused();
        if (pauseToken && !wasPaused) token.pause();

        try pvp.refundExpiredBet(betId) {} catch {}

        if (pauseToken && !wasPaused) token.unpause();
    }

    function withdrawOwed(uint256 acctSeed) external {
        uint256 idx = acctSeed % 4;
        address acct = idx == 0 ? alice : (idx == 1 ? bob : (idx == 2 ? charlie : treasury));
        try pvp.withdrawOwed(acct) {} catch {}
    }

    function warpTime(uint256 delta) external {
        vm.warp(block.timestamp + bound(delta, 0, 35 days));
    }

    function toggleBettingPause() external {
        if (pvp.paused()) pvp.unpause();
        else pvp.pause();
    }
}

contract PvPBettingSolvencyInvariantTest is Test {
    VRFCoordinatorV2_5Mock internal vrf;
    GameToken internal token;
    GamePass internal pass;
    PvPBetting internal pvp;
    PvPBettingHandler internal handler;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal charlie = address(0xC0FFEE);
    address internal provider1 = address(0xF100);
    address internal provider2 = address(0xF200);
    address internal treasury = address(0x7EA);

    function setUp() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        vrf = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        uint256 sub = vrf.createSubscription();
        vrf.fundSubscription(sub, 100 ether);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        pass = new GamePass("P", "P", "", treasury, address(this));
        pvp = new PvPBetting(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(token),
            address(pass),
            treasury,
            10e18,
            500e18,
            address(this)
        );
        vrf.addConsumer(sub, address(pvp));
        pvp.setTrustedProvider(provider1, true);
        pvp.setTrustedProvider(provider2, true);

        address[3] memory users = [alice, bob, charlie];
        for (uint256 i = 0; i < 3; i++) {
            token.transfer(users[i], 100_000e18);
            vm.prank(users[i]);
            token.approve(address(pvp), type(uint256).max);
            pass.adminMint(users[i], GamePass.Tier.Bronze);
        }

        handler = new PvPBettingHandler(
            vrf,
            token,
            pvp,
            alice,
            bob,
            charlie,
            provider1,
            provider2,
            treasury
        );
        token.grantRole(token.PAUSER_ROLE(), address(handler));
        pvp.grantRole(pvp.PAUSER_ROLE(), address(handler));
        pvp.grantRole(pvp.BETTING_ADMIN_ROLE(), address(handler));
        pvp.grantRole(pvp.DISPUTE_RESOLVER_ROLE(), address(handler));
        targetContract(address(handler));
    }

    function invariant_BalanceCoversActiveStakesAndOwed() public view {
        uint256 total = pvp.totalBets();
        uint256 staked;
        uint256 activeAlice;
        uint256 activeBob;
        uint256 activeCharlie;

        for (uint256 id = 1; id <= total; id++) {
            PvPBetting.Bet memory bet = pvp.getBet(id);
            if (bet.status == PvPBetting.BetStatus.Open) {
                staked += bet.amount;
            } else if (
                bet.status == PvPBetting.BetStatus.Accepted ||
                bet.status == PvPBetting.BetStatus.WaitingResult ||
                bet.status == PvPBetting.BetStatus.Disputed
            ) {
                staked += bet.amount * 2;
            }

            if (bet.status != PvPBetting.BetStatus.Completed && bet.status != PvPBetting.BetStatus.Cancelled) {
                if (bet.creator == alice || bet.opponent == alice) activeAlice++;
                if (bet.creator == bob || bet.opponent == bob) activeBob++;
                if (bet.creator == charlie || bet.opponent == charlie) activeCharlie++;
            }
        }

        uint256 summedOwed =
            pvp.owed(alice) + pvp.owed(bob) + pvp.owed(charlie) + pvp.owed(treasury);
        assertEq(pvp.totalOwed(), summedOwed, "totalOwed matches account ledger");
        assertGe(token.balanceOf(address(pvp)), staked + pvp.totalOwed(), "balance must cover active stakes and owed");
        assertEq(pvp.userActiveBets(alice), activeAlice, "alice active bet count");
        assertEq(pvp.userActiveBets(bob), activeBob, "bob active bet count");
        assertEq(pvp.userActiveBets(charlie), activeCharlie, "charlie active bet count");
        assertEq(pvp.getUserActiveBets(alice).length, activeAlice, "alice active bets list");
        assertEq(pvp.getUserActiveBets(bob).length, activeBob, "bob active bets list");
        assertEq(pvp.getUserActiveBets(charlie).length, activeCharlie, "charlie active bets list");
    }
}
