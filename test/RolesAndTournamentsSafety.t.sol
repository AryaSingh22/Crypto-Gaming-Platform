// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "@openzeppelin/contracts/utils/Strings.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import "../src/GameToken.sol";
import "../src/GamePass.sol";
import "../src/PvPBetting.sol";
import "../src/MonitoringSystem.sol";
import "../src/tournaments/TournamentSystem.sol";
import "../src/social/SocialGameFi.sol";
import "../src/analytics/AIAnalyticsEngine.sol";
import "../src/tokenomics/AdvancedTokenomics.sol";

contract RolesAndTournamentsSafetyTest is Test {
    GameToken internal token;
    GamePass internal pass;
    MonitoringSystem internal mon;
    VRFCoordinatorV2_5Mock internal vrf;
    PvPBetting internal pvp;
    TournamentSystem internal tour;
    SocialGameFi internal soc;
    AIAnalyticsEngine internal ai;
    AdvancedTokenomics internal tok;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal charlie = address(0xC0FFEE);
    address internal treasury = address(0x7EA);
    address internal pauser = address(0x9A05);
    address internal bettingAdmin = address(0xBE77);
    address internal resolver = address(0xD159);
    address internal provider1 = address(0x9001);
    address internal provider2 = address(0x9002);

    function setUp() public {
        vm.warp(1_700_000_000);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        pass = new GamePass("P", "P", "uri/", treasury, address(this));
        mon = new MonitoringSystem(address(this));
        vrf = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        uint256 sub = vrf.createSubscription();
        vrf.fundSubscription(sub, 10 ether);

        pvp = new PvPBetting(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(token),
            address(pass),
            treasury,
            10e18,
            10_000e18,
            address(this)
        );
        vrf.addConsumer(sub, address(pvp));
        pvp.setTrustedProvider(provider1, true);
        pvp.setTrustedProvider(provider2, true);

        tour = new TournamentSystem(address(token), treasury, address(mon));
        soc = new SocialGameFi(address(token), treasury, address(mon));
        ai = new AIAnalyticsEngine(address(mon));
        tok = new AdvancedTokenomics(address(token), treasury, address(token), address(mon));

        mon.grantRole(mon.MONITOR_ROLE(), address(tour));
        mon.grantRole(mon.MONITOR_ROLE(), address(soc));
        mon.grantRole(mon.MONITOR_ROLE(), address(ai));
        mon.grantRole(mon.MONITOR_ROLE(), address(tok));

        address[3] memory users = [alice, bob, charlie];
        for (uint256 i = 0; i < 3; i++) {
            token.transfer(users[i], 100_000e18);
            pass.adminMint(users[i], GamePass.Tier.Bronze);
            vm.startPrank(users[i]);
            token.approve(address(pvp), type(uint256).max);
            token.approve(address(tour), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _missingRoleErr(address account, bytes32 role) internal pure returns (bytes memory) {
        return abi.encodePacked(
            "AccessControl: account ",
            Strings.toHexString(uint256(uint160(account)), 20),
            " is missing role ",
            Strings.toHexString(uint256(role), 32)
        );
    }

    function _createDisputedBet(uint256 amount) internal returns (uint256 betId) {
        betId = pvp.nextBetId();
        vm.prank(alice);
        pvp.createBet(amount, PvPBetting.BetType.SkillBased, "match", bytes32(0), true);
        vm.prank(bob);
        pvp.acceptBet(betId, false);
        vm.prank(provider1);
        pvp.submitResult(betId, keccak256("r1"), alice);
        vm.prank(provider2);
        pvp.submitResult(betId, keccak256("r2"), bob);
    }

    function _createOpenTournament(uint256 entryFee, uint256 startDelay, uint256 duration)
        internal
        returns (uint256 id, uint256 startTime, uint256 endTime)
    {
        uint256 reqStart = block.timestamp + startDelay;
        id = tour.createTournament(
            "Cup",
            "Desc",
            TournamentSystem.GameType.Chess,
            entryFee,
            8,
            reqStart,
            duration,
            false,
            0
        );
        tour.openRegistration(id);
        // Read stored times back from storage so solc 0.8.19 via-IR cannot rematerialize
        // `block.timestamp + startDelay` after subsequent vm.warp calls.
        (,,,,,, startTime, endTime,,,,,) = tour.tournaments(id);
    }

    function test_PvPDisputeResolverRoleSeparatedFromBettingAdmin() public {
        pvp.grantRole(pvp.BETTING_ADMIN_ROLE(), bettingAdmin);
        pvp.grantRole(pvp.DISPUTE_RESOLVER_ROLE(), resolver);

        uint256 betId = _createDisputedBet(100e18);
        bytes memory missingResolverErr = _missingRoleErr(bettingAdmin, pvp.DISPUTE_RESOLVER_ROLE());
        bytes memory missingBettingAdminErr = _missingRoleErr(resolver, pvp.BETTING_ADMIN_ROLE());

        // BETTING_ADMIN_ROLE without DISPUTE_RESOLVER_ROLE cannot resolve disputes
        vm.prank(bettingAdmin);
        vm.expectRevert(missingResolverErr);
        pvp.resolveDispute(betId, alice);

        // DISPUTE_RESOLVER_ROLE cannot change fee/limits/maxActiveBets/trustedProvider
        vm.startPrank(resolver);
        vm.expectRevert(missingBettingAdminErr);
        pvp.setPlatformFee(500);
        vm.expectRevert(missingBettingAdminErr);
        pvp.setBetLimits(20e18, 5000e18);
        vm.expectRevert(missingBettingAdminErr);
        pvp.setMaxActiveBets(5);
        vm.expectRevert(missingBettingAdminErr);
        pvp.setTrustedProvider(charlie, true);

        // DISPUTE_RESOLVER_ROLE can resolve disputes
        pvp.resolveDispute(betId, alice);
        vm.stopPrank();

        assertEq(uint8(pvp.getBet(betId).status), uint8(PvPBetting.BetStatus.Completed));
        assertEq(pvp.getBet(betId).winner, alice);

        // BETTING_ADMIN_ROLE still controls fee and limits
        vm.startPrank(bettingAdmin);
        pvp.setPlatformFee(300);
        pvp.setBetLimits(20e18, 5000e18);
        pvp.setMaxActiveBets(5);
        pvp.setTrustedProvider(charlie, true);
        vm.stopPrank();

        assertEq(pvp.platformFeeBps(), 300);
        assertEq(pvp.minBetAmount(), 20e18);
        assertEq(pvp.maxBetAmount(), 5000e18);
        assertEq(pvp.maxActiveBetsPerUser(), 5);
        assertTrue(pvp.trustedProviders(charlie));
    }

    function test_TournamentSystemPauserRoleSeparated() public {
        tour.grantRole(tour.PAUSER_ROLE(), pauser);
        tour.revokeRole(tour.PAUSER_ROLE(), address(this));

        vm.expectRevert(_missingRoleErr(address(this), tour.PAUSER_ROLE()));
        tour.pause();

        vm.prank(pauser);
        vm.expectRevert("Not tournament admin");
        tour.createTournament("t", "d", TournamentSystem.GameType.Chess, 10e18, 4, block.timestamp + 1 days, 1 days, false, 0);

        vm.prank(pauser);
        tour.pause();
        assertTrue(tour.paused());

        vm.expectRevert(_missingRoleErr(address(this), tour.PAUSER_ROLE()));
        tour.unpause();

        vm.prank(pauser);
        tour.unpause();
        assertFalse(tour.paused());
    }

    function test_SocialGameFiPauserRoleSeparated() public {
        soc.grantRole(soc.PAUSER_ROLE(), pauser);
        soc.revokeRole(soc.PAUSER_ROLE(), address(this));

        bytes memory missingSelfPauserErr = _missingRoleErr(address(this), soc.PAUSER_ROLE());
        bytes memory missingSocialAdminErr = _missingRoleErr(pauser, soc.SOCIAL_ADMIN_ROLE());

        vm.expectRevert(missingSelfPauserErr);
        soc.pause();

        vm.prank(pauser);
        vm.expectRevert(missingSocialAdminErr);
        soc.updatePoolCreationFee(0);

        vm.prank(pauser);
        soc.pause();
        assertTrue(soc.paused());

        vm.expectRevert(missingSelfPauserErr);
        soc.unpause();

        vm.prank(pauser);
        soc.unpause();
        assertFalse(soc.paused());
    }

    function test_AIAnalyticsEnginePauserRoleSeparated() public {
        ai.grantRole(ai.PAUSER_ROLE(), pauser);
        ai.revokeRole(ai.PAUSER_ROLE(), address(this));

        bytes memory missingSelfPauserErr = _missingRoleErr(address(this), ai.PAUSER_ROLE());
        bytes memory missingAnalyticsAdminErr = _missingRoleErr(pauser, ai.ANALYTICS_ADMIN_ROLE());

        vm.expectRevert(missingSelfPauserErr);
        ai.pause();

        uint256[] memory weights = new uint256[](4);
        vm.prank(pauser);
        vm.expectRevert(missingAnalyticsAdminErr);
        ai.updateMLModel("fraud_detection", weights, 0, 600, 90);

        vm.prank(pauser);
        ai.pause();
        assertTrue(ai.paused());

        vm.expectRevert(missingSelfPauserErr);
        ai.unpause();

        vm.prank(pauser);
        ai.unpause();
        assertFalse(ai.paused());
    }

    function test_AdvancedTokenomicsPauserRoleSeparated() public {
        tok.grantRole(tok.PAUSER_ROLE(), pauser);
        tok.revokeRole(tok.PAUSER_ROLE(), address(this));

        vm.expectRevert(_missingRoleErr(address(this), tok.PAUSER_ROLE()));
        tok.pause();

        vm.prank(pauser);
        vm.expectRevert("Not tokenomics admin");
        tok.setGameContractFee(address(0x123), 100, 0, 0, 0, false);

        vm.prank(pauser);
        tok.pause();
        assertTrue(tok.paused());

        vm.expectRevert(_missingRoleErr(address(this), tok.PAUSER_ROLE()));
        tok.unpause();

        vm.prank(pauser);
        tok.unpause();
        assertFalse(tok.paused());
    }

    function test_AbandonedCreatedTournamentPublicCancelAt7Days() public {
        uint256 id = tour.createTournament("t", "d", TournamentSystem.GameType.Chess, 10e18, 4, block.timestamp + 1 days, 2 days, false, 0);
        (,,,,,, uint256 startTime,,,,,,) = tour.tournaments(id);

        vm.warp(startTime + tour.START_TIMEOUT() - 1);
        vm.prank(charlie);
        vm.expectRevert("Not authorized to cancel");
        tour.cancelTournament(id);

        vm.warp(startTime + tour.START_TIMEOUT());
        tour.pause();
        vm.prank(charlie);
        tour.cancelTournament(id);
        tour.unpause();

        (,,,,,,,, TournamentSystem.TournamentStatus status,,,,) = tour.tournaments(id);
        assertEq(uint8(status), uint8(TournamentSystem.TournamentStatus.Cancelled));
    }

    function test_AbandonedRegistrationTournamentPublicCancelAt7DaysAndRefundWhilePaused() public {
        uint256 entryFee = 50e18;
        (uint256 id, uint256 startTime,) = _createOpenTournament(entryFee, 1 days, 2 days);

        vm.prank(alice);
        tour.registerForTournament(id);
        vm.prank(bob);
        tour.registerForTournament(id);

        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);

        // At startTime with >= 2 entrants, public cancel is rejected
        vm.warp(startTime);
        vm.prank(charlie);
        vm.expectRevert("Not authorized to cancel");
        tour.cancelTournament(id);

        // 1 second before START_TIMEOUT, public cancel is rejected
        vm.warp(startTime + tour.START_TIMEOUT() - 1);
        vm.prank(charlie);
        vm.expectRevert("Not authorized to cancel");
        tour.cancelTournament(id);

        // At START_TIMEOUT, startTournament is blocked and anyone can cancel even while paused
        vm.warp(startTime + tour.START_TIMEOUT());
        vm.expectRevert("Start deadline passed");
        tour.startTournament(id);

        tour.pause();
        vm.prank(charlie);
        tour.cancelTournament(id);

        vm.prank(alice);
        tour.claimRefund(id);
        vm.prank(bob);
        tour.claimRefund(id);
        tour.unpause();

        assertEq(token.balanceOf(alice) - aliceBefore, entryFee);
        assertEq(token.balanceOf(bob) - bobBefore, entryFee);
        assertEq(token.balanceOf(address(tour)), 0);

        (,,,,,,,,, uint256 prizePool,,,) = tour.tournaments(id);
        assertEq(prizePool, 0);

        vm.prank(alice);
        vm.expectRevert("Refund already claimed");
        tour.claimRefund(id);
    }

    function test_RegistrationWithUnderTwoEntrantsStillCancellableAtStartTime() public {
        (uint256 id, uint256 startTime,) = _createOpenTournament(25e18, 1 days, 2 days);
        vm.prank(alice);
        tour.registerForTournament(id);

        vm.warp(startTime);
        vm.prank(charlie);
        tour.cancelTournament(id);

        vm.prank(alice);
        tour.claimRefund(id);
        assertEq(token.balanceOf(address(tour)), 0);
    }

    function test_AbandonedInProgressTournamentPublicCancelAt30DaysAndRefundWhilePaused() public {
        uint256 entryFee = 75e18;
        (uint256 id, uint256 startTime, uint256 endTime) = _createOpenTournament(entryFee, 1 days, 3 days);

        vm.prank(alice);
        tour.registerForTournament(id);
        vm.prank(bob);
        tour.registerForTournament(id);

        vm.warp(startTime);
        tour.startTournament(id);

        uint256 aliceBefore = token.balanceOf(alice);
        uint256 bobBefore = token.balanceOf(bob);

        // 1 second before COMPLETION_TIMEOUT, public cancel is rejected
        vm.warp(endTime + tour.COMPLETION_TIMEOUT() - 1);
        vm.prank(charlie);
        vm.expectRevert("Not authorized to cancel");
        tour.cancelTournament(id);

        // At COMPLETION_TIMEOUT, completeTournament is blocked and anyone can cancel even while paused
        vm.warp(endTime + tour.COMPLETION_TIMEOUT());
        uint256[] memory rankings = new uint256[](0);
        vm.expectRevert("Completion deadline passed");
        tour.completeTournament(id, alice, rankings);

        tour.pause();
        vm.prank(charlie);
        tour.cancelTournament(id);

        vm.prank(alice);
        tour.claimRefund(id);
        vm.prank(bob);
        tour.claimRefund(id);
        tour.unpause();

        assertEq(token.balanceOf(alice) - aliceBefore, entryFee);
        assertEq(token.balanceOf(bob) - bobBefore, entryFee);
        assertEq(token.balanceOf(address(tour)), 0);

        (,,,,,,,,, uint256 prizePool,,,) = tour.tournaments(id);
        assertEq(prizePool, 0);
    }

    function testFuzz_TournamentPublicCancelAndRefund(uint256 duration, uint256 entryFee) public {
        duration = bound(duration, 0, 365 days);
        entryFee = bound(entryFee, 1, 1_000e18);

        (uint256 id1, uint256 start1,) = _createOpenTournament(entryFee, 1 days, duration);
        vm.prank(alice);
        tour.registerForTournament(id1);
        vm.prank(bob);
        tour.registerForTournament(id1);

        (uint256 id2, uint256 start2, uint256 end2) = _createOpenTournament(entryFee, 1 days, duration);
        vm.prank(alice);
        tour.registerForTournament(id2);
        vm.prank(bob);
        tour.registerForTournament(id2);

        vm.warp(start2);
        tour.startTournament(id2);

        // Cancel id1 right at startTime + 7 days
        vm.warp(start1 + tour.START_TIMEOUT());
        vm.prank(charlie);
        tour.cancelTournament(id1);

        // Cancel id2 right at endTime + 30 days
        if (block.timestamp < end2 + tour.COMPLETION_TIMEOUT()) {
            vm.warp(end2 + tour.COMPLETION_TIMEOUT());
        }
        vm.prank(charlie);
        tour.cancelTournament(id2);

        tour.pause();
        vm.prank(alice);
        tour.claimRefund(id1);
        vm.prank(bob);
        tour.claimRefund(id1);
        vm.prank(alice);
        tour.claimRefund(id2);
        vm.prank(bob);
        tour.claimRefund(id2);
        tour.unpause();

        assertEq(token.balanceOf(address(tour)), 0);
    }
}

contract TournamentHandler is Test {
    TournamentSystem internal tour;
    GameToken internal token;
    address internal alice;
    address internal bob;
    address internal charlie;

    constructor(TournamentSystem _tour, GameToken _token, address _alice, address _bob, address _charlie) {
        tour = _tour;
        token = _token;
        alice = _alice;
        bob = _bob;
        charlie = _charlie;
    }

    function _user(uint256 seed) internal view returns (address) {
        uint256 idx = seed % 3;
        if (idx == 0) return alice;
        if (idx == 1) return bob;
        return charlie;
    }

    function createAndOpen(uint256 feeSeed, uint256 durationSeed) external {
        if (tour.tournamentCount() >= 12) return;
        uint256 fee = bound(feeSeed, 0, 200e18);
        uint256 duration = bound(durationSeed, 0, 14 days);
        try tour.createTournament(
            "t",
            "d",
            TournamentSystem.GameType.Chess,
            fee,
            3,
            block.timestamp + 1 days,
            duration,
            false,
            0
        ) returns (uint256 id) {
            try tour.openRegistration(id) {} catch {}
        } catch {}
    }

    function register(uint256 userSeed, uint256 idSeed) external {
        uint256 count = tour.tournamentCount();
        if (count == 0) return;
        uint256 id = (idSeed % count) + 1;
        vm.prank(_user(userSeed));
        try tour.registerForTournament(id) {} catch {}
    }

    function start(uint256 idSeed) external {
        uint256 count = tour.tournamentCount();
        if (count == 0) return;
        uint256 id = (idSeed % count) + 1;
        try tour.startTournament(id) {} catch {}
    }

    function complete(uint256 idSeed, uint256 winnerSeed) external {
        uint256 count = tour.tournamentCount();
        if (count == 0) return;
        uint256 id = (idSeed % count) + 1;
        uint256[] memory rankings = new uint256[](0);
        try tour.completeTournament(id, _user(winnerSeed), rankings) {} catch {}
    }

    function cancelPublic(uint256 idSeed) external {
        uint256 count = tour.tournamentCount();
        if (count == 0) return;
        uint256 id = (idSeed % count) + 1;
        vm.prank(charlie);
        try tour.cancelTournament(id) {} catch {}
    }

    function claimRefund(uint256 userSeed, uint256 idSeed) external {
        uint256 count = tour.tournamentCount();
        if (count == 0) return;
        uint256 id = (idSeed % count) + 1;
        vm.prank(_user(userSeed));
        try tour.claimRefund(id) {} catch {}
    }

    function warpTime(uint256 delta) external {
        vm.warp(block.timestamp + bound(delta, 0, 20 days));
    }

    function togglePause() external {
        if (tour.paused()) tour.unpause();
        else tour.pause();
    }
}

contract TournamentSolvencyInvariantTest is Test {
    GameToken internal token;
    TournamentSystem internal tour;
    TournamentHandler internal handler;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal charlie = address(0xC0FFEE);
    address internal treasury = address(0x7EA);

    function setUp() public {
        vm.warp(1_700_000_000);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        tour = new TournamentSystem(address(token), treasury, address(0));

        address[3] memory users = [alice, bob, charlie];
        for (uint256 i = 0; i < 3; i++) {
            token.transfer(users[i], 100_000e18);
            vm.prank(users[i]);
            token.approve(address(tour), type(uint256).max);
        }

        handler = new TournamentHandler(tour, token, alice, bob, charlie);
        tour.grantRole(tour.TOURNAMENT_ADMIN_ROLE(), address(handler));
        tour.grantRole(tour.PAUSER_ROLE(), address(handler));
        targetContract(address(handler));
    }

    function invariant_BalanceCoversUnpaidPrizePools() public view {
        uint256 count = tour.tournamentCount();
        uint256 owed;

        for (uint256 id = 1; id <= count; id++) {
            (,,,,,,,, TournamentSystem.TournamentStatus status, uint256 prizePool,,,) = tour.tournaments(id);
            if (status != TournamentSystem.TournamentStatus.Completed) {
                owed += prizePool;
            }
        }

        assertEq(token.balanceOf(address(tour)), owed, "tournament balance must equal unpaid prize pools and refunds");
    }
}
