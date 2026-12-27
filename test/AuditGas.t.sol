// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;
import "./AuditCore.t.sol";
interface ILastFrameGas {
    struct Gas {
        uint64 gasLimit;
        uint64 gasTotalUsed;
        uint64 gasMemoryUsed;
        int64 gasRefunded;
        uint64 gasRemaining;
        int64 gasStateUsed;
    }

    function lastFrameGas() external view returns (Gas memory gas);
}

contract GasTest is CoreTest {
    function _run(uint256 id, address c, uint256 w, string memory label) internal {
        vm.recordLogs();
        _ful(id, c, w);
        uint64 g = ILastFrameGas(address(vm)).lastFrameGas().gasTotalUsed;
        Vm.Log[] memory l = vm.getRecordedLogs();
        (,,, bool ok,) = abi.decode(l[l.length - 1].data, (uint256, uint96, bool, bool, bool));
        emit log_named_uint(string.concat(label, ok ? " OK, whole tx gas" : " CALLBACK FAILED, whole tx gas"), g);
        assertTrue(ok, string.concat(label, " coordinator callback failed"));
    }

    function test_Gas_CoinFlip() public {
        for (uint256 i; i < 4; i++) {
            vm.prank(i % 2 == 0 ? a : b);
            flip.placeBet(ICoinFlip.Side.Heads, 100e18);
        }
        _assertCallbackGas(address(flip), flip.getBet(1).requestId, 2, COINFLIP_CALLBACK_GAS_LIMIT, a, address(0), "first-ever win, empty treasury");
        assertTrue(flip.getBet(1).settled, "bet 1 settled");
        _assertCallbackGas(address(flip), flip.getBet(2).requestId, 2, COINFLIP_CALLBACK_GAS_LIMIT, b, address(0), "second win");
        assertTrue(flip.getBet(2).settled, "bet 2 settled");
        _assertCallbackGas(address(flip), flip.getBet(3).requestId, 1, COINFLIP_CALLBACK_GAS_LIMIT, a, address(0), "loss");
        assertTrue(flip.getBet(3).settled, "bet 3 settled");
        pool.pause();
        _assertCallbackGas(address(flip), flip.getBet(4).requestId, 2, COINFLIP_CALLBACK_GAS_LIMIT, b, address(0), "deferred win");
        assertEq(flip.pendingPayouts(4), 200e18, "bet 4 deferred payout");
        pool.unpause();

        // Also confirm coordinator path succeeds end-to-end (whole-tx gas logged only, not capped at 75%).
        vm.prank(a);
        flip.placeBet(ICoinFlip.Side.Heads, 100e18);
        _run(flip.getBet(5).requestId, address(flip), 2, "coordinator coinflip win");
    }

    function test_Gas_WinnerWithZeroBalance() public {
        t.transfer(tre, 1);
        vm.prank(a);
        flip.placeBet(ICoinFlip.Side.Heads, 1000e18);
        uint256 r = flip.getBet(1).requestId;
        uint256 bal = t.balanceOf(a);
        vm.prank(a);
        t.transfer(b, bal);
        _assertCallbackGas(address(flip), r, 2, COINFLIP_CALLBACK_GAS_LIMIT, a, address(0), "first win, winner balance 0, funded treasury");
        assertTrue(flip.getBet(1).settled, "settled");
    }

    function test_Gas_AllCold() public {
        vm.prank(a);
        flip.placeBet(ICoinFlip.Side.Heads, 1000e18);
        uint256 r = flip.getBet(1).requestId;
        uint256 bal = t.balanceOf(a);
        vm.prank(a);
        t.transfer(b, bal);
        _assertCallbackGas(address(flip), r, 2, COINFLIP_CALLBACK_GAS_LIMIT, a, address(0), "first win, winner balance 0, empty treasury");
        assertTrue(flip.getBet(1).settled, "settled");
    }

    function test_Gas_PvP_Lottery() public {
        // Worst-case PvP win: winner has 0 balance and treasury has 0 balance.
        vm.prank(a);
        pvp.createBet(100e18, PvPBetting.BetType.CoinFlip, "", 0, true);
        uint256 aBal = t.balanceOf(a);
        vm.prank(a);
        t.transfer(address(0xDEAD), aBal);
        vm.prank(b);
        pvp.acceptBet(1, false);
        _assertCallbackGas(address(pvp), pvp.getBet(1).vrfRequestId, 2, PVP_CALLBACK_GAS_LIMIT, a, b, "pvp win cold");

        // Three-winner Lottery draw with pool and treasury shares (empty treasury).
        _resetTreasury();
        address c = address(0xC0FFEE);
        p.adminMint(c, GamePass.Tier.Bronze);
        t.transfer(c, 50_000e18);
        vm.prank(c);
        t.approve(address(lot), type(uint256).max);
        lot.setPrizeDistribution(Lottery.PrizeDistribution(4000, 2500, 1500, 1000, 1000));
        vm.prank(address(0xDEAD));
        t.transfer(a, aBal);
        vm.prank(a);
        lot.buyTickets(1);
        vm.prank(b);
        lot.buyTickets(1);
        vm.prank(c);
        lot.buyTickets(1);
        vm.warp(block.timestamp + 8 days);
        lot.drawLottery();
        uint256 poolBefore = t.balanceOf(address(pool));
        vm.cool(c);
        _assertCallbackGas(address(lot), lot.getCurrentLottery().vrfRequestId, 2, LOTTERY_CALLBACK_GAS_LIMIT, a, b, "lottery 3-winner pool+treasury cold");
        (address[] memory winners, ) = lot.getRoundWinners(1);
        assertEq(winners.length, 3, "lottery selected 3 winners");
        assertGt(t.balanceOf(address(pool)), poolBefore, "lottery paid prize pool share");
        assertGt(t.balanceOf(tre), 0, "lottery paid treasury share");
    }

    function test_Gas_LotteryWorstCases() public {
        address c = address(0xC0FFEE);
        p.adminMint(c, GamePass.Tier.Bronze);
        t.transfer(c, 50_000e18);
        vm.prank(c);
        t.approve(address(lot), type(uint256).max);
        lot.setPrizeDistribution(Lottery.PrizeDistribution(4000, 2500, 1500, 1000, 1000));

        // Case 1: 3-winner draw with empty treasury AND empty prize pool (worst transfer path)
        _resetTreasury();
        PrizePool emptyPool = new PrizePool(address(t), tre, 200, address(this));
        Lottery emptyPoolLot = new Lottery(
            address(vrf),
            lot.subscriptionId(),
            bytes32("k"),
            address(t),
            address(emptyPool),
            address(p),
            tre,
            50e18,
            address(this)
        );
        vrf.addConsumer(lot.subscriptionId(), address(emptyPoolLot));
        emptyPoolLot.setPrizeDistribution(Lottery.PrizeDistribution(4000, 2500, 1500, 1000, 1000));
        vm.prank(a);
        t.approve(address(emptyPoolLot), type(uint256).max);
        vm.prank(b);
        t.approve(address(emptyPoolLot), type(uint256).max);
        vm.prank(c);
        t.approve(address(emptyPoolLot), type(uint256).max);
        vm.prank(a);
        emptyPoolLot.buyTickets(1);
        vm.prank(b);
        emptyPoolLot.buyTickets(1);
        vm.prank(c);
        emptyPoolLot.buyTickets(1);
        vm.warp(block.timestamp + 8 days);
        emptyPoolLot.drawLottery();
        vm.cool(address(emptyPoolLot));
        vm.cool(address(emptyPool));
        vm.cool(c);
        _assertCallbackGas(
            address(emptyPoolLot),
            emptyPoolLot.getCurrentLottery().vrfRequestId,
            2,
            LOTTERY_CALLBACK_GAS_LIMIT,
            a,
            b,
            "lottery 3-winner empty pool+treasury cold"
        );
        assertGt(t.balanceOf(address(emptyPool)), 0, "empty pool paid");
        assertGt(t.balanceOf(tre), 0, "empty treasury paid");

        // Case 2: 3-winner draw with token paused (both pool and treasury shares recorded as owed)
        lot.drawLottery(); // advance past expired empty round 1 so round 2 is live
        vm.prank(a);
        lot.buyTickets(1);
        vm.prank(b);
        lot.buyTickets(1);
        vm.prank(c);
        lot.buyTickets(1);
        vm.warp(block.timestamp + 8 days);
        lot.drawLottery();
        t.pause();
        vm.cool(c);
        _assertCallbackGas(
            address(lot),
            lot.getCurrentLottery().vrfRequestId,
            2,
            LOTTERY_CALLBACK_GAS_LIMIT,
            a,
            b,
            "lottery 3-winner token paused (owed x2) cold"
        );
        t.unpause();
        assertGt(lot.owed(address(pool)), 0, "pool share owed");
        assertGt(lot.owed(tre), 0, "treasury share owed");
    }

    function test_Gas_PvPWorstCases() public {
        // Case 1: CoinFlip win with token paused (both winner payout and treasury fee recorded as owed)
        vm.prank(a);
        pvp.createBet(100e18, PvPBetting.BetType.CoinFlip, "", 0, true);
        vm.prank(b);
        pvp.acceptBet(1, false);
        uint256 req1 = pvp.getBet(1).vrfRequestId;

        t.pause();
        _assertCallbackGas(
            address(pvp),
            req1,
            2,
            PVP_CALLBACK_GAS_LIMIT,
            a,
            b,
            "pvp win token paused (owed x2) cold"
        );
        t.unpause();

        assertEq(uint256(pvp.getBet(1).status), uint256(PvPBetting.BetStatus.Completed), "pvp paused win settled");
        assertEq(pvp.owed(a), 195e18, "winner payout owed");
        assertEq(pvp.owed(tre), 5e18, "treasury fee owed");
    }
}
