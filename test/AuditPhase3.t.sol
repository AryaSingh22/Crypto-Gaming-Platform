// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;
import "forge-std/Test.sol";
import "@openzeppelin/contracts/utils/Strings.sol";
import "../src/GameToken.sol"; import "../src/MonitoringSystem.sol"; import "../src/analytics/AIAnalyticsEngine.sol"; import "../src/social/SocialGameFi.sol";
import "../src/governance/GameFiDAO.sol"; import "../src/tokenomics/AdvancedTokenomics.sol"; import "../src/tournaments/TournamentSystem.sol"; import "../src/bridge/CrossChainBridge.sol";

contract P3Test is Test {
    GameToken t; MonitoringSystem mon; AIAnalyticsEngine ai; SocialGameFi soc; GovernanceToken g; GameFiDAO dao; AdvancedTokenomics tok; TournamentSystem tour;
    address a = address(0xA11CE); address b = address(0xB0B); address c = address(0xCA11); address d = address(0xDA11); address tre = address(0x7EA);
    receive() external payable {}
    function setUp() public {
        vm.warp(1_700_000_000);
        t = new GameToken("G","G",1_000_000e18,10_000_000e18,address(this),address(this));
        mon = new MonitoringSystem(address(this));
        ai = new AIAnalyticsEngine(address(mon));
        soc = new SocialGameFi(address(t),tre,address(mon));
        g = new GovernanceToken();
        dao = new GameFiDAO(address(g),tre,1 days,7 days,1_000_000e18,10);
        tok = new AdvancedTokenomics(address(t),address(this),address(t),address(mon));
        tour = new TournamentSystem(address(t),tre,address(mon));

        // Match DeployAllLocal role wiring
        mon.grantRole(mon.MONITOR_ROLE(), address(ai));
        mon.grantRole(mon.MONITOR_ROLE(), address(tour));
        mon.grantRole(mon.MONITOR_ROLE(), address(soc));
        mon.grantRole(mon.MONITOR_ROLE(), address(tok));
        tok.grantRole(tok.TOKENOMICS_ADMIN_ROLE(), address(dao));

        t.transfer(a,100_000e18); t.transfer(b,100_000e18);
        vm.prank(a); t.approve(address(soc),type(uint256).max);
        vm.prank(b); t.approve(address(soc),type(uint256).max);
    }
    function _pool(address u,uint256 target,uint256 maxM,bool pub) internal returns(uint256){
        vm.prank(u); return soc.createCommunityPool("n","d",SocialGameFi.CommunityPoolType.Gaming,target,7 days,pub,maxM,0);
    }
    function test_SecondPoolAlwaysReverts() public {
        vm.prank(a); soc.createProfile("alice","","","");
        uint256 id1 = _pool(a,1e18,10,true);
        uint256 id2 = _pool(a,1e18,10,true);
        assertEq(id1, 1);
        assertEq(id2, 2);
        // Pool Creator achievement (id 2) is awarded only once
        uint256[] memory achs = soc.getUserAchievements(a);
        uint256 poolCreatorCount = 0;
        for (uint256 i; i < achs.length; i++) {
            if (achs[i] == 2) poolCreatorCount++;
        }
        assertEq(poolCreatorCount, 1);
    }
    function test_CreateCommunityPoolERC20OnlyNoTrappedETH() public {
        vm.prank(a); soc.createProfile("alice","","","");
        uint256 treBefore = t.balanceOf(tre);
        uint256 fee = soc.poolCreationFee();
        vm.deal(a, 20 ether);
        // Low-level call with ETH must revert because createCommunityPool is non-payable
        vm.prank(a);
        (bool ok, ) = address(soc).call{value: fee}(
            abi.encodeWithSelector(
                soc.createCommunityPool.selector,
                "n", "d", SocialGameFi.CommunityPoolType.Gaming, 1e18, 7 days, true, 10, 0
            )
        );
        assertFalse(ok, "ETH value must be rejected");
        assertEq(address(soc).balance, 0, "no ETH trapped in SocialGameFi");
        // ERC20 fee is collected and forwarded directly to treasury
        uint256 id = _pool(a, 1e18, 10, true);
        assertEq(id, 1);
        assertEq(t.balanceOf(tre) - treBefore, fee);
        assertEq(t.balanceOf(address(soc)), 0);
        // Setting fee to 0 skips ERC20 transfer cleanly
        soc.updatePoolCreationFee(0);
        uint256 id2 = _pool(a, 1e18, 10, true);
        assertEq(id2, 2);
        assertEq(t.balanceOf(tre) - treBefore, fee);
    }
    function test_PrivatePoolOpenToAnyone() public {
        vm.prank(a); soc.createProfile("alice","","","");
        uint256 id = _pool(a,10e18,10,false);
        vm.prank(b); vm.expectRevert(SocialGameFi.InviteRequired.selector); soc.contributeToPool(id,1e18);
        assertEq(soc.getPoolMembers(id).length, 1);
        // Creator cannot invite from unauthorized account
        vm.prank(b); vm.expectRevert(SocialGameFi.NotAuthorizedToInvite.selector); soc.inviteToPool(id,b);
        // Invited user can join; revoked user cannot join before contributing
        vm.prank(a); soc.inviteToPool(id,b);
        vm.prank(a); soc.revokePoolInvite(id,b);
        vm.prank(b); vm.expectRevert(SocialGameFi.InviteRequired.selector); soc.contributeToPool(id,1e18);
        vm.prank(a); soc.inviteToPool(id,b);
        vm.prank(b); soc.contributeToPool(id,1e18);
        assertEq(soc.getPoolMembers(id).length, 2);
    }
    function test_FinalizeGasPerMember() public {
        vm.prank(a); soc.createProfile("alice","","","");
        uint256 id = _pool(a,1000e18,100000,true);
        uint256 n = 300;
        for (uint256 i; i < n; i++) {
            address u = address(uint160(0x100000 + i));
            t.transfer(u, 1);
            vm.startPrank(u); t.approve(address(soc), 1); soc.contributeToPool(id, 1); vm.stopPrank();
        }
        vm.prank(b); uint256 x = gasleft(); soc.contributeToPool(id, 1000e18); uint256 used = x - gasleft();
        emit log_named_uint("finalize gas (O(1) pull-claim), 300 members", used);
        emit log_named_uint("per member", used / n);
        assertLt(used, 250_000, "pool finalization must be O(1)");
        // Contributor pull-claims completion reputation reward exactly once
        vm.prank(b); soc.claimPoolCompletionReward(id);
        vm.prank(b); vm.expectRevert(SocialGameFi.RewardAlreadyClaimed.selector); soc.claimPoolCompletionReward(id);
        (,,, uint256 rep,,,,,) = soc.getProfile(b);
        assertEq(rep, 50, "50 completion reward");
    }
    function test_MonitoringGoesBlindWhenPaused() public {
        mon.raiseSecurityAlert(MonitoringSystem.AlertSeverity.Emergency,"x",address(0),"first");
        assertTrue(mon.paused());
        // Monitoring remains operational while paused (including another Emergency alert)
        mon.raiseSecurityAlert(MonitoringSystem.AlertSeverity.Critical,"y",a,"second");
        mon.raiseSecurityAlert(MonitoringSystem.AlertSeverity.Emergency,"z",address(0),"third");
        mon.recordMetric(MonitoringSystem.MetricType.LiquidityHealth,1,"emergency drop");
        assertEq(mon.getUnresolvedAlerts().length, 4, "3 raised + 1 low liquidity threshold alert");
        // Unauthenticated callers cannot spam monitoring events
        vm.prank(a); vm.expectRevert(MonitoringSystem.UnauthorizedSource.selector); mon.recordSecurityEvent("spam",0,b);
        vm.prank(a); vm.expectRevert(MonitoringSystem.UnauthorizedSource.selector); mon.recordEvent("spam",0,b);
        vm.prank(a); vm.expectRevert(MonitoringSystem.UnauthorizedSource.selector); mon.recordGameEvent("spam",0,b);
        vm.prank(a); vm.expectRevert(MonitoringSystem.UnauthorizedSource.selector); mon.recordTransaction("spam",0,b);
    }
    function test_LiquidityAlertInverted() public {
        mon.recordMetric(MonitoringSystem.MetricType.LiquidityHealth,95,"95% - healthy");
        assertEq(mon.getUnresolvedAlerts().length, 0, "healthy liquidity must not alert");
        mon.recordMetric(MonitoringSystem.MetricType.LiquidityHealth,50,"50% - at threshold");
        assertEq(mon.getUnresolvedAlerts().length, 0, "at-threshold liquidity must not alert");
        mon.recordMetric(MonitoringSystem.MetricType.LiquidityHealth,5,"5% - nearly insolvent");
        assertEq(mon.getUnresolvedAlerts().length, 1, "low liquidity must raise alert");
    }
    function test_EveryActiveUserIsHighRisk() public {
        uint16[10] memory gaps = [uint16(60),3600,120,9000,30,20000,500,7200,45,15000];
        uint256 clk = 1_700_000_000;
        for (uint256 i; i < 10; i++) {
            clk += gaps[i];
            vm.warp(clk);
            ai.recordUserAction(a, AIAnalyticsEngine.ActionType.GamePlay, 0, "");
        }
        (, uint256 score, AIAnalyticsEngine.RiskLevel lvl, bool isBot, uint256 wr) = ai.getUserBehaviorSummary(a);
        emit log_named_uint("score for ordinary irregular player", score);
        assertEq(uint8(lvl), uint8(AIAnalyticsEngine.RiskLevel.Low), "ordinary player must be Low risk");
        assertLt(score, 40);
        assertFalse(isBot);
        assertEq(wr, 0);
        ai.generatePersonalizedInsights(a);
        AIAnalyticsEngine.PersonalizedInsight[] memory insights = ai.getUserInsights(a);
        for (uint256 i; i < insights.length; i++) {
            assertTrue(
                keccak256(bytes(insights[i].insight)) !=
                keccak256(bytes("Your win rate is below average. Consider studying game strategies.")),
                "must not emit bogus win-rate insight without game outcomes"
            );
        }
        // Once real game outcomes are recorded, low win-rate insight works accurately
        for (uint256 i; i < 10; i++) ai.recordGameOutcome(a, i < 1); // 10% win rate
        ai.generatePersonalizedInsights(a);
        insights = ai.getUserInsights(a);
        bool foundWinRateInsight = false;
        for (uint256 i; i < insights.length; i++) {
            if (keccak256(bytes(insights[i].insight)) == keccak256(bytes("Your win rate is below average. Consider studying game strategies."))) {
                foundWinRateInsight = true;
            }
        }
        assertTrue(foundWinRateInsight);
    }
    function test_AnalyticsBurstPanicsAndGas() public {
        // 10 same-timestamp burst actions must not divide-by-zero panic and should flag bot activity
        for (uint256 i; i < 10; i++) {
            ai.recordUserAction(b, AIAnalyticsEngine.ActionType.GamePlay, 0, "");
        }
        (,,, bool isBot,) = ai.getUserBehaviorSummary(b);
        assertTrue(isBot, "same-block burst should flag bot without panicking");
        // Gas for action 101 must remain bounded with the ring buffer
        uint256 clk = 1_700_000_000;
        for (uint256 i; i < 100; i++) {
            clk += 600 + (i % 7) * 300;
            vm.warp(clk);
            ai.recordUserAction(a, AIAnalyticsEngine.ActionType.GamePlay, 0, "");
        }
        clk += 999;
        vm.warp(clk);
        uint256 x = gasleft();
        ai.recordUserAction(a, AIAnalyticsEngine.ActionType.GamePlay, 0, "");
        uint256 used101 = x - gasleft();
        for (uint256 i; i < 99; i++) {
            clk += 600 + (i % 7) * 300;
            vm.warp(clk);
            ai.recordUserAction(a, AIAnalyticsEngine.ActionType.GamePlay, 0, "");
        }
        clk += 999;
        vm.warp(clk);
        x = gasleft();
        ai.recordUserAction(a, AIAnalyticsEngine.ActionType.GamePlay, 0, "");
        uint256 used201 = x - gasleft();
        emit log_named_uint("gas for action 101 (ring buffer)", used101);
        emit log_named_uint("gas for action 201 (ring buffer)", used201);
        assertLt(used101, 200_000, "ring buffer action gas must stay bounded");
        assertLt(used201, used101 + 25_000, "per-action gas must not grow linearly");
    }
    function test_DaoStaleProposalAndNoDelegation() public {
        vm.expectRevert("Below proposal threshold");
        dao.propose("t","d",GameFiDAO.ProposalType.Treasury,address(0),0,"");
        g.delegate(address(this));
        vm.roll(block.number + 1);
        vm.deal(address(dao), 5 ether);
        uint256 id = dao.propose("t","d",GameFiDAO.ProposalType.Treasury,a,5 ether,"");
        vm.warp(block.timestamp + 1 days);
        dao.castVote(id, 1, "");
        vm.warp(block.timestamp + 3650 days);
        assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Expired));
        vm.expectRevert("Proposal not succeeded");
        dao.execute(id);
        assertEq(a.balance, 0, "expired proposal must not execute");
    }
    function test_DaoCannotRunItsOwnScriptedProposal() public {
        g.delegate(address(this));
        vm.roll(block.number + 1);
        // Scripted AdvancedTokenomics proposal
        uint256 id = dao.propose(
            "t","d",GameFiDAO.ProposalType.Treasury,
            address(tok),0,
            abi.encodeWithSignature("updateBuybackConfig(uint256,uint256,uint256,uint256,bool)",1500,200_000e18,43200,4000,true)
        );
        vm.warp(block.timestamp + 1 days);
        dao.castVote(id, 1, "");
        vm.warp(dao.getProposal(id).endTime + dao.EXECUTION_DELAY());
        dao.execute(id);
        (uint256 triggerThreshold, uint256 maxBuyback, uint256 freq, uint256 burnPct, bool active,) = tok.buybackConfig();
        assertEq(triggerThreshold, 1500);
        assertEq(maxBuyback, 200_000e18);
        assertEq(freq, 43200);
        assertEq(burnPct, 4000);
        assertTrue(active);
        // Self-governance proposal targeting the DAO itself
        uint256 id2 = dao.propose(
            "treasury","update treasury",GameFiDAO.ProposalType.Parameter,
            address(dao),0,
            abi.encodeWithSignature("updateTreasury(address)", b)
        );
        vm.warp(block.timestamp + 1 days);
        dao.castVote(id2, 1, "");
        vm.warp(dao.getProposal(id2).endTime + dao.EXECUTION_DELAY());
        dao.execute(id2);
        assertEq(dao.treasury(), b);
    }
    function test_DaoDoubleVote() public {
        g.transfer(a, 2_000_000e18);
        vm.prank(a); g.delegate(a);
        vm.prank(b); g.delegate(b);
        g.delegate(address(this));
        vm.roll(block.number + 1);
        uint256 id = dao.propose("t","d",GameFiDAO.ProposalType.Treasury,address(0),0,"");
        vm.warp(block.timestamp + 1 days);
        vm.prank(a); dao.castVote(id, 1, "");
        vm.prank(a); g.transfer(b, 2_000_000e18);
        vm.prank(b); vm.expectRevert("No voting power"); dao.castVote(id, 1, "");
        assertEq(dao.getProposal(id).forVotes, 2_000_000e18);
    }
    function test_BuybackPriceRiseOnlyReverts() public {
        tok.updateTokenPrice(100);
        tok.updateTokenPrice(200);
        t.approve(address(tok), type(uint256).max);
        uint256 x = t.balanceOf(address(this));
        vm.expectRevert("Buyback conditions not met");
        tok.executeBuyback();
        assertEq(t.balanceOf(address(this)), x);
    }
    function test_BuybackStrandsHalf() public {
        tok.updateTokenPrice(200);
        tok.updateTokenPrice(100);
        t.approve(address(tok), type(uint256).max);
        uint256 sup = t.totalSupply();
        uint256 treBefore = t.balanceOf(address(this));
        vm.prank(a); tok.executeBuyback();
        assertEq(t.balanceOf(address(tok)), 0, "no tokens stranded in tokenomics contract");
        assertEq(t.totalSupply(), sup - 50_000e18, "burn must reduce totalSupply");
        assertEq(t.balanceOf(address(this)), treBefore - 50_000e18, "non-burned half stays in treasury");
        assertEq(tok.getTokenMetrics().totalBurned, 50_000e18);
    }
    function test_TournamentResultReverts() public {
        uint256 id = tour.createTournament("n","d",TournamentSystem.GameType.Chess,0,4,block.timestamp+1 days,1 days,false,0);
        tour.openRegistration(id);
        vm.prank(a); tour.registerForTournament(id);
        vm.prank(b); tour.registerForTournament(id);
        vm.warp(block.timestamp + 1 days);
        tour.startTournament(id);
        tour.recordGameResult(id, a, b, a, 1, 0);
        (uint256 aWins, uint256 aLosses, uint256 aRating,,) = tour.getPlayerStats(a);
        (uint256 bWins, uint256 bLosses, uint256 bRating,,) = tour.getPlayerStats(b);
        assertEq(aWins, 1); assertEq(aLosses, 0); assertEq(aRating, 1016);
        assertEq(bWins, 0); assertEq(bLosses, 1); assertEq(bRating, 984);
        // Draws must not award a win/loss
        tour.recordGameResult(id, a, b, address(0), 1, 1);
        (aWins, aLosses,,,) = tour.getPlayerStats(a);
        (bWins, bLosses,,,) = tour.getPlayerStats(b);
        assertEq(aWins, 1); assertEq(aLosses, 0);
        assertEq(bWins, 0); assertEq(bLosses, 1);
    }
    function test_TournamentOneEntrantFeeStuck() public {
        uint256 id = tour.createTournament("n","d",TournamentSystem.GameType.Chess,10e18,4,block.timestamp+1 days,1 days,false,0);
        tour.openRegistration(id);
        vm.startPrank(a); t.approve(address(tour), 10e18); tour.registerForTournament(id); vm.stopPrank();
        uint256 balBefore = t.balanceOf(a);
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert("Not enough participants");
        tour.startTournament(id);
        // Stuck entrant can cancel trustlessly and pull-claim full entry fee refund
        vm.prank(a); tour.cancelTournament(id);
        vm.prank(a); tour.claimRefund(id);
        assertEq(t.balanceOf(a) - balBefore, 10e18);
        assertEq(t.balanceOf(address(tour)), 0);
        vm.prank(a); vm.expectRevert("Refund already claimed"); tour.claimRefund(id);
    }
    function test_BridgeSingleValidatorDrainWhilePaused() public {
        CrossChainBridge br = new CrossChainBridge();
        t.transfer(address(br), 500e18);
        br.grantRole(br.VALIDATOR_ROLE(), b);
        br.grantRole(br.VALIDATOR_ROLE(), c);
        br.grantRole(br.VALIDATOR_ROLE(), d);
        bytes32 reqHash = keccak256("source-req-1");
        br.pause();
        // While paused, neither approveRelease nor releaseBridgedAsset can execute
        vm.prank(b); vm.expectRevert("Pausable: paused"); br.approveRelease(b, address(t), 0, false, 500e18, reqHash);
        vm.prank(b); vm.expectRevert("Pausable: paused"); br.releaseBridgedAsset(b, address(t), 0, false, 500e18, reqHash);
        assertEq(t.balanceOf(address(br)), 500e18);
        // Once unpaused, 1 or 2 validator approvals are insufficient
        br.unpause();
        vm.prank(b); br.approveRelease(b, address(t), 0, false, 500e18, reqHash);
        vm.prank(b); vm.expectRevert("Insufficient validator approvals"); br.releaseBridgedAsset(b, address(t), 0, false, 500e18, reqHash);
        vm.prank(c); br.approveRelease(b, address(t), 0, false, 500e18, reqHash);
        vm.prank(c); vm.expectRevert("Insufficient validator approvals"); br.releaseBridgedAsset(b, address(t), 0, false, 500e18, reqHash);
        assertEq(t.balanceOf(address(br)), 500e18);
        // 3rd approval satisfies quorum, but revoking one drops live approvals below quorum
        vm.prank(d); br.approveRelease(b, address(t), 0, false, 500e18, reqHash);
        br.revokeRole(br.VALIDATOR_ROLE(), d);
        vm.prank(b); vm.expectRevert("Insufficient validator approvals"); br.releaseBridgedAsset(b, address(t), 0, false, 500e18, reqHash);
        // Re-granting restores quorum and release executes exactly once (no replay)
        br.grantRole(br.VALIDATOR_ROLE(), d);
        vm.prank(b); br.releaseBridgedAsset(b, address(t), 0, false, 500e18, reqHash);
        assertEq(t.balanceOf(address(br)), 0);
        assertEq(t.balanceOf(b), 100_500e18);
        vm.prank(b); vm.expectRevert("Release already processed"); br.releaseBridgedAsset(b, address(t), 0, false, 500e18, reqHash);
    }
    function test_TournamentRegisterERC20OnlyNoTrappedETH() public {
        uint256 id = tour.createTournament("n","d",TournamentSystem.GameType.Chess,10e18,4,block.timestamp+1 days,1 days,false,0);
        tour.openRegistration(id);
        vm.deal(a, 1 ether);
        vm.prank(a); t.approve(address(tour), 10e18);
        // Low-level call with ETH must revert because registerForTournament is non-payable
        vm.prank(a);
        (bool ok, ) = address(tour).call{value: 1 ether}(
            abi.encodeWithSelector(tour.registerForTournament.selector, id)
        );
        assertFalse(ok, "ETH value must be rejected");
        assertEq(address(tour).balance, 0, "no ETH trapped in TournamentSystem");
        // Standard ERC20 registration succeeds
        vm.prank(a); tour.registerForTournament(id);
        assertEq(tour.getTournamentParticipants(id).length, 1);
        assertEq(t.balanceOf(address(tour)), 10e18);
    }
    function test_Phase3PauseControlsGuardedAndAllowRecovery() public {
        // SocialGameFi: non-admin rejected, admin pause blocks mutating flows while leaving claim callable
        vm.prank(a); vm.expectRevert(); soc.pause();
        soc.pause();
        vm.prank(a); vm.expectRevert("Pausable: paused"); soc.createProfile("alice","","","");
        vm.prank(a); vm.expectRevert(); soc.unpause();
        soc.unpause();
        vm.prank(a); soc.createProfile("alice","","","");
        uint256 poolId = _pool(a, 10e18, 10, true);
        vm.prank(b); soc.contributeToPool(poolId, 10e18);
        soc.pause();
        vm.prank(b); soc.claimPoolCompletionReward(poolId);
        (,,, uint256 rep,,,,,) = soc.getProfile(b);
        assertEq(rep, 50);
        soc.unpause();

        // TournamentSystem: non-pauser rejected, pauser pause blocks registration/creation while leaving cancel/refund callable
        uint256 tId = tour.createTournament("n","d",TournamentSystem.GameType.Chess,10e18,4,block.timestamp+1 days,1 days,false,0);
        tour.openRegistration(tId);
        vm.startPrank(a); t.approve(address(tour), 10e18); tour.registerForTournament(tId); vm.stopPrank();
        bytes memory missingPauserErr = abi.encodePacked(
            "AccessControl: account ",
            Strings.toHexString(uint256(uint160(a)), 20),
            " is missing role ",
            Strings.toHexString(uint256(tour.PAUSER_ROLE()), 32)
        );
        vm.prank(a); vm.expectRevert(missingPauserErr); tour.pause();
        tour.pause();
        vm.prank(b); vm.expectRevert("Pausable: paused"); tour.registerForTournament(tId);
        vm.prank(a); vm.expectRevert(missingPauserErr); tour.unpause();
        tour.cancelTournament(tId);
        uint256 aBefore = t.balanceOf(a);
        vm.prank(a); tour.claimRefund(tId);
        assertEq(t.balanceOf(a) - aBefore, 10e18);
        tour.unpause();

        // AIAnalyticsEngine: non-admin rejected, admin pause blocks telemetry while leaving investigation active
        vm.prank(a); vm.expectRevert(); ai.pause();
        ai.pause();
        vm.expectRevert("Pausable: paused"); ai.recordUserAction(a, AIAnalyticsEngine.ActionType.GamePlay, 0, "");
        vm.expectRevert("Pausable: paused"); ai.recordGameOutcome(a, true);
        vm.expectRevert("Pausable: paused"); ai.recordSessionDuration(a, 60);
        vm.expectRevert("Pausable: paused"); ai.generatePersonalizedInsights(a);
        ai.blacklistUser(b);
        assertTrue(ai.isBlacklisted(b));
        vm.prank(a); vm.expectRevert(); ai.unpause();
        ai.unpause();
        ai.recordUserAction(a, AIAnalyticsEngine.ActionType.GamePlay, 0, "");
    }
}
