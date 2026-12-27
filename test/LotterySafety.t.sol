// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "../src/GameToken.sol";
import "../src/GamePass.sol";
import "../src/PrizePool.sol";
import "../src/Lottery.sol";
import "../src/ReferralSystem.sol";
import "../src/VRFGameBase.sol";

/// @dev Minimal ERC20 helper that selectively fails or returns non-standard ABI responses
///      to exercise VRFGameBase._tryTransferOrOwe in Lottery callbacks.
contract LotteryFlakyERC20 is ERC20 {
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
                assembly {
                    mstore(0x00, 2)
                    return(0x00, 0x20)
                }
            }
            if (mode == 4) {
                _transfer(msg.sender, to, amount);
                assembly {
                    return(0x00, 0x00)
                }
            }
        }
        return super.transfer(to, amount);
    }
}

contract LotterySafetyTest is Test {
    VRFCoordinatorV2_5Mock internal vrf;
    uint256 internal sub;
    GameToken internal token;
    GamePass internal pass;
    PrizePool internal pool;
    Lottery internal lot;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal charlie = address(0xC0FFEE);
    address internal treasury = address(0x7EA);

    function setUp() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        vrf = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        sub = vrf.createSubscription();
        vrf.fundSubscription(sub, 100 ether);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        pass = new GamePass("P", "P", "", treasury, address(this));
        pool = new PrizePool(address(token), treasury, 200, address(this));
        lot = new Lottery(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(token),
            address(pool),
            address(pass),
            treasury,
            50e18,
            address(this)
        );
        vrf.addConsumer(sub, address(lot));
        token.transfer(address(pool), 100_000e18);

        address[3] memory users = [alice, bob, charlie];
        for (uint256 i = 0; i < 3; i++) {
            token.transfer(users[i], 20_000e18);
            vm.prank(users[i]);
            token.approve(address(lot), type(uint256).max);
        }
        pass.adminMint(alice, GamePass.Tier.Bronze);
        pass.adminMint(bob, GamePass.Tier.Bronze);
        pass.adminMint(charlie, GamePass.Tier.Bronze);
    }

    function _lotteryStuck() internal returns (uint256 req) {
        vm.prank(alice);
        lot.buyTickets(10);
        vm.prank(bob);
        lot.buyTickets(10);
        vm.warp(block.timestamp + 7 days);
        lot.drawLottery();
        req = lot.getCurrentLottery().vrfRequestId;
    }

    function _fulfill(address coordinator, uint256 req, address consumer, uint256 word) internal {
        uint256[] memory words = new uint256[](1);
        words[0] = word;
        VRFCoordinatorV2_5Mock(coordinator).fulfillRandomWordsWithOverride(req, consumer, words);
    }

    // Flipped regression test for PocFunds test_1a
    function test_1a_LotteryDrawCompletesWhenTokenPausedAndRecordsOwed() public {
        lot.setPrizeDistribution(Lottery.PrizeDistribution(4000, 2500, 1500, 1000, 1000));
        uint256 poolBefore = token.balanceOf(address(pool));
        uint256 req = _lotteryStuck();
        (, , , uint256 prizePot, , , ) = lot.lotteryRounds(1);
        uint256 expectedPoolShare = (prizePot * 1000) / 10000;
        uint256 expectedTreasuryShare = (prizePot * 1000) / 10000;

        token.pause();
        vrf.fulfillRandomWords(req, address(lot));
        token.unpause();

        assertEq(lot.currentRound(), 2, "round must advance even when token paused");
        (, , , , bool drawn, , ) = lot.lotteryRounds(1);
        assertTrue(drawn, "round 1 must be marked drawn");
        assertEq(lot.owed(address(pool)), expectedPoolShare);
        assertEq(lot.owed(treasury), expectedTreasuryShare);
        assertEq(lot.totalOwed(), expectedPoolShare + expectedTreasuryShare);

        // Anyone can withdraw owed balances even while Lottery is paused
        lot.pause();
        vm.prank(charlie);
        lot.withdrawOwed(address(pool));
        vm.prank(charlie);
        lot.withdrawOwed(treasury);

        assertEq(lot.owed(address(pool)), 0);
        assertEq(lot.owed(treasury), 0);
        assertEq(lot.totalOwed(), 0);
        assertEq(token.balanceOf(address(pool)), poolBefore + expectedPoolShare);
        assertEq(token.balanceOf(treasury), expectedTreasuryShare);

        vm.expectRevert(VRFGameBase.NoOwedBalance.selector);
        lot.withdrawOwed(address(pool));

        // Winners can still claim prizes while Lottery is paused
        (address[] memory winners, ) = lot.getRoundWinners(1);
        assertEq(winners.length, 3);
        bool aliceWon;
        bool bobWon;
        for (uint256 i = 0; i < winners.length; i++) {
            if (winners[i] == alice) aliceWon = true;
            if (winners[i] == bob) bobWon = true;
        }
        if (aliceWon) {
            vm.prank(alice);
            lot.claimPrize(1);
        }
        if (bobWon) {
            vm.prank(bob);
            lot.claimPrize(1);
        }
        assertEq(token.balanceOf(address(lot)), 0);
    }

    // Flipped regression test for PocFunds test_1b (includes multi-discount exact refund + late callback guard)
    function test_1b_LotteryVoidableAfter48HoursWithExactRefunds() public {
        lot.setPrizeDistribution(Lottery.PrizeDistribution(4000, 2500, 1500, 1000, 1000));
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);

        // Alice buys 5 tickets with Bronze discount (1%), upgrades to Gold (5%), buys 5 more
        vm.prank(alice);
        lot.buyTickets(5);
        pass.adminMint(alice, GamePass.Tier.Gold);
        vm.prank(alice);
        lot.buyTickets(5);
        uint256 aliceExpectedSpend = (5 * 50e18 * 99) / 100 + (5 * 50e18 * 95) / 100;
        assertEq(lot.userSpent(1, alice), aliceExpectedSpend);

        vm.prank(bob);
        lot.buyTickets(10);
        uint256 bobExpectedSpend = (10 * 50e18 * 99) / 100;
        assertEq(lot.userSpent(1, bob), bobExpectedSpend);

        vm.warp(block.timestamp + 7 days);
        uint256 reqTime = block.timestamp;
        lot.drawLottery();
        uint256 req = lot.getCurrentLottery().vrfRequestId;
        assertEq(lot.drawRequestedAt(1), reqTime);
        assertEq(lot.requestCoordinator(req), address(vrf));

        // 1 second before 48h delay: cannot void yet
        vm.warp(reqTime + lot.VRF_REFUND_DELAY() - 1);
        assertFalse(lot.canVoidDraw(1));
        vm.prank(charlie);
        vm.expectRevert(Lottery.TooEarlyToVoid.selector);
        lot.voidDraw(1);

        // At exact 48h delay: anyone can void even while paused
        vm.warp(reqTime + lot.VRF_REFUND_DELAY());
        assertTrue(lot.canVoidDraw(1));
        lot.pause();
        vm.prank(charlie);
        lot.voidDraw(1);

        assertTrue(lot.roundVoided(1));
        assertFalse(lot.canVoidDraw(1));
        assertEq(lot.currentRound(), 2);
        (, , , , bool drawn, , ) = lot.lotteryRounds(1);
        assertFalse(drawn);

        // Cannot void again or claim prize on voided round
        vm.expectRevert(Lottery.RoundAlreadyVoided.selector);
        lot.voidDraw(1);
        vm.prank(alice);
        vm.expectRevert(Lottery.LotteryNotEnded.selector);
        lot.claimPrize(1);

        // Late callback for voided round is ignored (does not draw round 1 or skip round 2)
        _fulfill(address(vrf), req, address(lot), 42);
        assertEq(lot.currentRound(), 2);
        (, , , , drawn, , ) = lot.lotteryRounds(1);
        assertFalse(drawn);
        (address[] memory winners, ) = lot.getRoundWinners(1);
        assertEq(winners.length, 0);
        assertEq(lot.totalOwed(), 0);

        // Exact refunds work while Lottery is paused
        vm.prank(alice);
        lot.claimRefund(1);
        vm.prank(bob);
        lot.claimRefund(1);
        assertEq(token.balanceOf(alice), aliceBefore);
        assertEq(token.balanceOf(bob), bobBefore);
        assertEq(token.balanceOf(address(lot)), 0);

        vm.prank(alice);
        vm.expectRevert(Lottery.NoRefundAvailable.selector);
        lot.claimRefund(1);
    }

    // Flipped regression test for PocFunds test_1c
    function test_1c_CoordinatorSwapCannotPickWinner() public {
        uint256 req = _lotteryStuck();
        uint256 w;
        while (uint256(keccak256(abi.encode(w, uint256(0)))) % 20 < 10) w++;

        lot.setCoordinator(address(this));
        uint256[] memory words = new uint256[](1);
        words[0] = w;
        lot.rawFulfillRandomWords(req, words);

        (address[] memory winners, ) = lot.getRoundWinners(1);
        assertEq(winners.length, 0, "swapped coordinator must not pick winners");
        assertEq(lot.currentRound(), 1, "round must remain live");
        assertEq(lot.totalOwed(), 0);

        // Original coordinator reverts until restored (known non-virtual setCoordinator risk)
        vm.prank(address(vrf));
        vm.expectRevert(
            abi.encodeWithSelector(
                VRFConsumerBaseV2Plus.OnlyCoordinatorCanFulfill.selector,
                address(vrf),
                address(this)
            )
        );
        lot.rawFulfillRandomWords(req, words);

        // Restoring original coordinator lets genuine callback settle
        lot.setCoordinator(address(vrf));
        _fulfill(address(vrf), req, address(lot), w);
        assertEq(lot.currentRound(), 2);
        (, , , , bool drawn, , ) = lot.lotteryRounds(1);
        assertTrue(drawn);
    }

    function test_UnknownRequestIdAndDuplicateCallbackReturnEarly() public {
        vm.prank(alice);
        lot.buyTickets(2);
        vm.prank(bob);
        lot.buyTickets(2);

        uint256[] memory words = new uint256[](1);
        words[0] = 77;
        vm.prank(address(vrf));
        lot.rawFulfillRandomWords(999_999, words);

        assertEq(lot.currentRound(), 1, "unknown request id must not skip live round");
        (, , , , bool drawn0, , ) = lot.lotteryRounds(0);
        (, , , , bool drawn1, , ) = lot.lotteryRounds(1);
        assertFalse(drawn0);
        assertFalse(drawn1);
        assertEq(lot.totalOwed(), 0);

        // Draw round 1 normally, then replay rawFulfillRandomWords directly
        vm.warp(block.timestamp + 7 days);
        lot.drawLottery();
        uint256 req = lot.getCurrentLottery().vrfRequestId;
        _fulfill(address(vrf), req, address(lot), 77);
        assertEq(lot.currentRound(), 2);

        vm.prank(address(vrf));
        lot.rawFulfillRandomWords(req, words);
        assertEq(lot.currentRound(), 2, "duplicate callback must not skip round 2");
    }

    function test_DrawLotteryPermissionlessAfter24HoursIncludingEmptyRound() public {
        // Round 1 has tickets
        vm.prank(alice);
        lot.buyTickets(1);
        (, uint256 end1, , , , , ) = lot.lotteryRounds(1);

        // Before endTime: both admin and non-admin revert LotteryNotEnded
        vm.expectRevert(Lottery.LotteryNotEnded.selector);
        lot.drawLottery();
        vm.prank(charlie);
        vm.expectRevert(Lottery.LotteryNotEnded.selector);
        lot.drawLottery();

        // At endTime and 24h - 1: non-admin reverts UnauthorizedDraw
        vm.warp(end1);
        vm.prank(charlie);
        vm.expectRevert(Lottery.UnauthorizedDraw.selector);
        lot.drawLottery();

        vm.warp(end1 + lot.PERMISSIONLESS_DRAW_DELAY() - 1);
        vm.prank(charlie);
        vm.expectRevert(Lottery.UnauthorizedDraw.selector);
        lot.drawLottery();

        // At endTime + 24h: anyone can draw
        vm.warp(end1 + lot.PERMISSIONLESS_DRAW_DELAY());
        vm.prank(charlie);
        lot.drawLottery();
        uint256 req = lot.getCurrentLottery().vrfRequestId;
        assertGt(req, 0);
        assertEq(lot.drawRequestedAt(1), block.timestamp);
        assertEq(lot.requestCoordinator(req), address(vrf));

        // Already requested: non-admin gets AlreadyDrawn
        vm.prank(charlie);
        vm.expectRevert(Lottery.AlreadyDrawn.selector);
        lot.drawLottery();

        _fulfill(address(vrf), req, address(lot), 1);
        assertEq(lot.currentRound(), 2);

        // Round 2 has 0 tickets: still gated for 24h, then permissionless
        (, uint256 end2, , , , , ) = lot.lotteryRounds(2);
        vm.warp(end2);
        vm.prank(charlie);
        vm.expectRevert(Lottery.UnauthorizedDraw.selector);
        lot.drawLottery();

        vm.warp(end2 + lot.PERMISSIONLESS_DRAW_DELAY() - 1);
        vm.prank(charlie);
        vm.expectRevert(Lottery.UnauthorizedDraw.selector);
        lot.drawLottery();

        vm.warp(end2 + lot.PERMISSIONLESS_DRAW_DELAY());
        vm.prank(charlie);
        lot.drawLottery();
        assertEq(lot.currentRound(), 3);
        (, , , , bool drawn2, , uint256 req2) = lot.lotteryRounds(2);
        assertFalse(drawn2);
        assertEq(req2, 0);

        // Round 3 has 0 tickets: admin can still advance immediately at endTime
        (, uint256 end3, , , , , ) = lot.lotteryRounds(3);
        vm.warp(end3);
        lot.drawLottery();
        assertEq(lot.currentRound(), 4);
    }

    function test_CallbackNonStandardAndFailingTransfersNeverRevert() public {
        LotteryFlakyERC20 flaky = new LotteryFlakyERC20();
        PrizePool flakyPool = new PrizePool(address(flaky), treasury, 200, address(this));
        Lottery flakyLot = new Lottery(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(flaky),
            address(flakyPool),
            address(pass),
            treasury,
            50e18,
            address(this)
        );
        vrf.addConsumer(sub, address(flakyLot));
        flaky.transfer(alice, 10_000e18);
        vm.prank(alice);
        flaky.approve(address(flakyLot), type(uint256).max);
        flakyLot.setPrizeDistribution(Lottery.PrizeDistribution(4000, 2500, 1500, 1000, 1000));

        uint256 expectedOwedPool;
        uint256 expectedOwedTreasury;
        // Modes 1 (revert), 2 (return false), 3 (malformed bool word) record owed without reverting
        for (uint8 mode = 1; mode <= 3; mode++) {
            uint256 roundId = mode;
            vm.prank(alice);
            flakyLot.buyTickets(2);
            (, uint256 endTime, , uint256 pot, , , ) = flakyLot.lotteryRounds(roundId);
            vm.warp(endTime);
            flakyLot.drawLottery();
            uint256 req = flakyLot.getCurrentLottery().vrfRequestId;

            flaky.setMode(address(flakyPool), mode);
            flaky.setMode(treasury, mode);
            _fulfill(address(vrf), req, address(flakyLot), mode);

            expectedOwedPool += (pot * 1000) / 10000;
            expectedOwedTreasury += (pot * 1000) / 10000;
            assertEq(flakyLot.currentRound(), roundId + 1);
            assertEq(flakyLot.owed(address(flakyPool)), expectedOwedPool);
            assertEq(flakyLot.owed(treasury), expectedOwedTreasury);
            assertEq(flakyLot.totalOwed(), expectedOwedPool + expectedOwedTreasury);
        }

        // Mode 4 (empty return data) succeeds immediately without adding to owed
        vm.prank(alice);
        flakyLot.buyTickets(2);
        (, uint256 end4, , uint256 pot4, , , ) = flakyLot.lotteryRounds(4);
        vm.warp(end4);
        flakyLot.drawLottery();
        uint256 req4 = flakyLot.getCurrentLottery().vrfRequestId;
        flaky.setMode(address(flakyPool), 4);
        flaky.setMode(treasury, 4);
        uint256 poolBalBefore = flaky.balanceOf(address(flakyPool));
        uint256 treBalBefore = flaky.balanceOf(treasury);
        _fulfill(address(vrf), req4, address(flakyLot), 4);
        assertEq(flaky.balanceOf(address(flakyPool)), poolBalBefore + (pot4 * 1000) / 10000);
        assertEq(flaky.balanceOf(treasury), treBalBefore + (pot4 * 1000) / 10000);
        assertEq(flakyLot.totalOwed(), expectedOwedPool + expectedOwedTreasury);

        // Changing treasury does not strand owed balance accrued to old treasury
        address newTreasury = address(0xBEEF);
        flakyLot.setTreasury(newTreasury);
        flaky.setMode(address(flakyPool), 0);
        flaky.setMode(treasury, 0);
        vm.prank(charlie);
        flakyLot.withdrawOwed(address(flakyPool));
        vm.prank(charlie);
        flakyLot.withdrawOwed(treasury);
        assertEq(flakyLot.totalOwed(), 0);
        assertEq(flaky.balanceOf(treasury), treBalBefore + (pot4 * 1000) / 10000 + expectedOwedTreasury);
    }

    function test_ReferralRewardsComeFromTreasurySoVoidRefundStaysFull() public {
        ReferralSystem ref = new ReferralSystem(address(token), address(pass), treasury, address(this));
        ref.grantRole(ref.ACTIVITY_RECORDER_ROLE(), address(lot));
        lot.setReferrals(ref);

        token.transfer(treasury, 50_000e18);
        vm.prank(treasury);
        token.approve(address(ref), type(uint256).max);

        vm.prank(bob);
        ref.registerWithReferral("", "BOBCODE");
        vm.prank(alice);
        ref.registerWithReferral("BOBCODE", "ALICECODE");

        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);
        uint256 treasuryBefore = token.balanceOf(treasury);

        vm.prank(alice);
        lot.buyTickets(4);
        uint256 aliceCost = (4 * 50e18 * 99) / 100;
        assertGt(token.balanceOf(bob), bobBefore, "referrer paid by treasury");
        assertLt(token.balanceOf(treasury), treasuryBefore, "treasury funded referral");

        vm.warp(block.timestamp + 7 days);
        lot.drawLottery();
        vm.warp(block.timestamp + lot.VRF_REFUND_DELAY());
        vm.prank(charlie);
        lot.voidDraw(1);

        vm.prank(alice);
        lot.claimRefund(1);
        assertEq(token.balanceOf(alice), aliceBefore, "alice still receives full ticket refund");
        assertEq(token.balanceOf(address(lot)), 0);
        assertEq(lot.userSpent(1, alice), 0);
        assertGt(aliceCost, 0);
    }

    function test_VoidDrawAndClaimRefundValidation() public {
        vm.expectRevert(Lottery.RoundNotFound.selector);
        lot.voidDraw(0);
        vm.expectRevert(Lottery.RoundNotFound.selector);
        lot.voidDraw(99);
        vm.expectRevert(Lottery.DrawNotRequested.selector);
        lot.voidDraw(1);
        vm.expectRevert(Lottery.RoundNotVoided.selector);
        lot.claimRefund(0);
        vm.expectRevert(Lottery.RoundNotVoided.selector);
        lot.claimRefund(1);
        assertFalse(lot.canVoidDraw(0));
        assertFalse(lot.canVoidDraw(1));
        assertFalse(lot.canVoidDraw(99));

        // Draw and fulfill round 1 -> voidDraw(1) must revert AlreadyDrawn
        vm.prank(alice);
        lot.buyTickets(1);
        vm.warp(block.timestamp + 7 days);
        lot.drawLottery();
        uint256 req = lot.getCurrentLottery().vrfRequestId;
        _fulfill(address(vrf), req, address(lot), 1);

        vm.expectRevert(Lottery.AlreadyDrawn.selector);
        lot.voidDraw(1);
        vm.expectRevert(Lottery.RoundNotVoided.selector);
        lot.claimRefund(1);

        // Round 2 voided -> non-buyer charlie has no refund
        vm.prank(alice);
        lot.buyTickets(1);
        vm.warp(block.timestamp + 7 days);
        lot.drawLottery();
        vm.warp(block.timestamp + lot.VRF_REFUND_DELAY());
        lot.voidDraw(2);

        vm.prank(charlie);
        vm.expectRevert(Lottery.NoRefundAvailable.selector);
        lot.claimRefund(2);
    }
}

contract LotteryHandler is Test {
    VRFCoordinatorV2_5Mock public vrf;
    GameToken public token;
    PrizePool public pool;
    Lottery public lot;
    address public treasury;
    address[] public players;

    constructor(
        VRFCoordinatorV2_5Mock vrf_,
        GameToken token_,
        PrizePool pool_,
        Lottery lot_,
        address treasury_,
        address[] memory players_
    ) {
        vrf = vrf_;
        token = token_;
        pool = pool_;
        lot = lot_;
        treasury = treasury_;
        players = players_;
    }

    function buyTickets(uint256 playerSeed, uint256 rawCount) external {
        if (lot.paused() || token.paused()) return;
        uint256 roundId = lot.currentRound();
        (, uint256 endTime, , , , , ) = lot.lotteryRounds(roundId);
        if (block.timestamp >= endTime) return;

        address player = players[playerSeed % players.length];
        uint256 owned = lot.userTickets(roundId, player);
        if (owned >= lot.MAX_TICKETS_PER_USER()) return;
        uint256 count = bound(rawCount, 1, lot.MAX_TICKETS_PER_USER() - owned);
        if (count > 5) count = 5;
        (uint256 cost, ) = lot.quoteTickets(player, count);
        if (token.balanceOf(player) < cost) return;

        vm.prank(player);
        lot.buyTickets(count);
    }

    function drawLottery(bool asAdmin) external {
        uint256 roundId = lot.currentRound();
        (, uint256 endTime, , , bool drawn, , uint256 reqId) = lot.lotteryRounds(roundId);
        if (drawn || reqId != 0 || block.timestamp < endTime) return;
        if (!asAdmin && block.timestamp < endTime + lot.PERMISSIONLESS_DRAW_DELAY()) return;

        if (!asAdmin) vm.prank(players[0]);
        lot.drawLottery();
    }

    function fulfillRound(uint256 roundSeed, uint256 word) external {
        uint256 maxRound = lot.currentRound();
        uint256 roundId = (roundSeed % maxRound) + 1;
        (, , , , , , uint256 reqId) = lot.lotteryRounds(roundId);
        if (reqId == 0) return;

        uint256[] memory words = new uint256[](1);
        words[0] = word;
        try vrf.fulfillRandomWordsWithOverride(reqId, address(lot), words) {} catch {}
    }

    function voidDraw(uint256 roundSeed) external {
        uint256 maxRound = lot.currentRound();
        uint256 roundId = (roundSeed % maxRound) + 1;
        if (!lot.canVoidDraw(roundId)) return;

        vm.prank(players[roundSeed % players.length]);
        lot.voidDraw(roundId);
    }

    function claimPrize(uint256 roundSeed, uint256 playerSeed) external {
        if (token.paused()) return;
        uint256 roundId = (roundSeed % lot.currentRound()) + 1;
        (, , , , bool drawn, , ) = lot.lotteryRounds(roundId);
        if (!drawn) return;

        address player = players[playerSeed % players.length];
        (address[] memory winners, uint256[] memory prizes) = lot.getRoundWinners(roundId);
        uint256 total;
        for (uint256 i = 0; i < winners.length; i++) {
            if (winners[i] == player) total += prizes[i];
        }
        if (total == 0) return;

        vm.prank(player);
        lot.claimPrize(roundId);
    }

    function claimRefund(uint256 roundSeed, uint256 playerSeed) external {
        if (token.paused()) return;
        uint256 roundId = (roundSeed % lot.currentRound()) + 1;
        if (!lot.roundVoided(roundId)) return;

        address player = players[playerSeed % players.length];
        if (lot.userSpent(roundId, player) == 0) return;

        vm.prank(player);
        lot.claimRefund(roundId);
    }

    function withdrawOwed(bool forPool) external {
        if (token.paused()) return;
        address recipient = forPool ? address(pool) : treasury;
        if (lot.owed(recipient) == 0) return;

        vm.prank(players[0]);
        lot.withdrawOwed(recipient);
    }

    function setDistribution(uint16 poolBps, uint16 treasuryBps) external {
        uint256 roundId = lot.currentRound();
        (, , uint256 totalTickets, , , , ) = lot.lotteryRounds(roundId);
        if (totalTickets > 0) return;

        uint16 pBps = uint16(bound(uint256(poolBps), 0, 2000));
        uint16 tBps = uint16(bound(uint256(treasuryBps), 0, 2000));
        uint16 remain = 10000 - pBps - tBps;
        uint16 first = remain / 2;
        uint16 second = remain / 4;
        uint16 third = remain - first - second;
        lot.setPrizeDistribution(Lottery.PrizeDistribution(first, second, third, pBps, tBps));
    }

    function toggleLotteryPause() external {
        if (lot.paused()) lot.unpause();
        else lot.pause();
    }

    function toggleTokenPause() external {
        if (token.paused()) token.unpause();
        else token.pause();
    }

    function warpTime(uint32 delta) external {
        vm.warp(block.timestamp + bound(uint256(delta), 0, 4 days));
    }
}

contract LotterySolvencyInvariantTest is Test {
    VRFCoordinatorV2_5Mock internal vrf;
    GameToken internal token;
    GamePass internal pass;
    PrizePool internal pool;
    Lottery internal lot;
    LotteryHandler internal handler;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal charlie = address(0xC0FFEE);
    address internal treasury = address(0x7EA);
    address[] internal players;

    function setUp() public {
        vm.warp(1_700_000_000);
        vrf = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        uint256 sub = vrf.createSubscription();
        vrf.fundSubscription(sub, 100 ether);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        pass = new GamePass("P", "P", "", treasury, address(this));
        pool = new PrizePool(address(token), treasury, 200, address(this));
        lot = new Lottery(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(token),
            address(pool),
            address(pass),
            treasury,
            50e18,
            address(this)
        );
        vrf.addConsumer(sub, address(lot));
        lot.setPrizeDistribution(Lottery.PrizeDistribution(4000, 2500, 1500, 1000, 1000));

        players.push(alice);
        players.push(bob);
        players.push(charlie);
        for (uint256 i = 0; i < players.length; i++) {
            pass.adminMint(players[i], i == 0 ? GamePass.Tier.Bronze : i == 1 ? GamePass.Tier.Silver : GamePass.Tier.Gold);
            token.transfer(players[i], 100_000e18);
            vm.prank(players[i]);
            token.approve(address(lot), type(uint256).max);
        }

        handler = new LotteryHandler(vrf, token, pool, lot, treasury, players);
        token.grantRole(token.PAUSER_ROLE(), address(handler));
        lot.grantRole(lot.PAUSER_ROLE(), address(handler));
        lot.grantRole(lot.LOTTERY_ADMIN_ROLE(), address(handler));

        targetContract(address(handler));
    }

    function invariant_BalanceCoversOpenRoundPrizesRefundsAndOwed() public view {
        uint256 current = lot.currentRound();
        uint256 required;

        for (uint256 r = 1; r <= current; r++) {
            (, , , uint256 prizeAmount, bool drawn, , ) = lot.lotteryRounds(r);
            bool voided = lot.roundVoided(r);
            assertFalse(drawn && voided, "round cannot be both drawn and voided");

            if (drawn) {
                (, uint256[] memory prizes) = lot.getRoundWinners(r);
                for (uint256 i = 0; i < prizes.length; i++) {
                    required += prizes[i];
                }
            } else if (voided) {
                for (uint256 i = 0; i < players.length; i++) {
                    required += lot.userSpent(r, players[i]);
                }
            } else {
                required += prizeAmount;
            }
        }

        uint256 owedTotal = lot.totalOwed();
        assertEq(
            lot.owed(address(pool)) + lot.owed(treasury),
            owedTotal,
            "only pool and treasury can be owed in Lottery"
        );
        required += owedTotal;

        assertGe(token.balanceOf(address(lot)), required, "Lottery insolvent");
    }
}
