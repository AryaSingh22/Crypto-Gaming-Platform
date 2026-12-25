// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;
import "forge-std/Test.sol";
import "../src/GameToken.sol"; import "../src/MonitoringSystem.sol"; import "../src/analytics/AIAnalyticsEngine.sol"; import "../src/social/SocialGameFi.sol";
import "../src/governance/GameFiDAO.sol"; import "../src/tokenomics/AdvancedTokenomics.sol"; import "../src/tournaments/TournamentSystem.sol"; import "../src/bridge/CrossChainBridge.sol";
contract P3Test is Test {
    GameToken t; MonitoringSystem mon; AIAnalyticsEngine ai; SocialGameFi soc; GovernanceToken g; GameFiDAO dao; AdvancedTokenomics tok; TournamentSystem tour;
    address a = address(0xA11CE); address b = address(0xB0B); address tre=address(0x7EA);
    receive() external payable {}
    function setUp() public {
        vm.warp(1_700_000_000);
        t = new GameToken("G","G",1_000_000e18,10_000_000e18,address(this),address(this)); mon=new MonitoringSystem(address(this)); ai=new AIAnalyticsEngine(address(mon));
        soc=new SocialGameFi(address(t),tre,address(mon)); g=new GovernanceToken(); dao=new GameFiDAO(address(g),tre,1 days,7 days,1_000_000e18,10);
        tok=new AdvancedTokenomics(address(t),address(this),address(t),address(mon)); tour=new TournamentSystem(address(t),tre,address(mon));
        t.transfer(a,100_000e18); t.transfer(b,100_000e18); vm.prank(a); t.approve(address(soc),type(uint256).max); vm.prank(b); t.approve(address(soc),type(uint256).max);
    }
    function _pool(address u,uint256 target,uint256 maxM,bool pub) internal returns(uint256){ vm.prank(u); return soc.createCommunityPool("n","d",SocialGameFi.CommunityPoolType.Gaming,target,7 days,pub,maxM,0); }
    function test_SecondPoolAlwaysReverts() public {
        vm.prank(a); soc.createProfile("alice","","",""); _pool(a,1e18,10,true);
        vm.expectRevert("Already earned"); vm.prank(a); soc.createCommunityPool("n2","d",SocialGameFi.CommunityPoolType.Gaming,1e18,7 days,true,10,0);
    }
    function test_PrivatePoolOpenToAnyone() public { vm.prank(a); soc.createProfile("alice","","",""); uint256 id=_pool(a,10e18,10,false); vm.prank(b); soc.contributeToPool(id,1e18); assertEq(soc.getPoolMembers(id).length,2); }
    function test_FinalizeGasPerMember() public {
        vm.prank(a); soc.createProfile("alice","","",""); uint256 id=_pool(a,1000e18,100000,true); uint256 n=300;
        for(uint i;i<n;i++){ address u=address(uint160(0x100000+i)); t.transfer(u,1); vm.startPrank(u); t.approve(address(soc),1); soc.contributeToPool(id,1); vm.stopPrank(); }
        vm.prank(b); uint256 x=gasleft(); soc.contributeToPool(id,1000e18); uint256 used=x-gasleft(); emit log_named_uint("finalize gas, warm storage, 300 members",used); emit log_named_uint("per member",used/n);
    }
    function test_MonitoringGoesBlindWhenPaused() public {
        mon.raiseSecurityAlert(MonitoringSystem.AlertSeverity.Emergency,"x",address(0),"first"); assertTrue(mon.paused());
        vm.expectRevert("Pausable: paused"); mon.raiseSecurityAlert(MonitoringSystem.AlertSeverity.Critical,"y",a,"second");
        vm.expectRevert("Pausable: paused"); mon.recordMetric(MonitoringSystem.MetricType.LiquidityHealth,1,"");
        vm.prank(a); mon.recordSecurityEvent("spam",0,b); // anyone still can
    }
    function test_LiquidityAlertInverted() public {
        mon.recordMetric(MonitoringSystem.MetricType.LiquidityHealth,5,"5% - nearly insolvent"); assertEq(mon.getUnresolvedAlerts().length,0);
        mon.recordMetric(MonitoringSystem.MetricType.LiquidityHealth,95,"95% - healthy"); assertEq(mon.getUnresolvedAlerts().length,1);
    }
    function test_EveryActiveUserIsHighRisk() public {
        uint16[10] memory gaps=[uint16(60),3600,120,9000,30,20000,500,7200,45,15000]; uint256 clk=1_700_000_000; for(uint i;i<10;i++){ clk+=gaps[i]; vm.warp(clk); ai.recordUserAction(a,AIAnalyticsEngine.ActionType.GamePlay,0,""); }
        (,uint256 score,AIAnalyticsEngine.RiskLevel lvl,,uint256 wr)=ai.getUserBehaviorSummary(a); emit log_named_uint("score for ordinary irregular player",score); assertEq(uint8(lvl),2); assertEq(wr,0);
        ai.generatePersonalizedInsights(a); assertEq(ai.getUserInsights(a)[0].insight,"Your win rate is below average. Consider studying game strategies.");
    }
    function test_AnalyticsBurstPanicsAndGas() public {
        for(uint i;i<9;i++) ai.recordUserAction(b,AIAnalyticsEngine.ActionType.GamePlay,0,""); vm.expectRevert(stdError.divisionError); ai.recordUserAction(b,AIAnalyticsEngine.ActionType.GamePlay,0,"");
        uint256 clk=1_700_000_000; for(uint i;i<100;i++){ clk+=600+(i%7)*300; vm.warp(clk); ai.recordUserAction(a,AIAnalyticsEngine.ActionType.GamePlay,0,""); }
        vm.warp(clk+999); uint256 x=gasleft(); ai.recordUserAction(a,AIAnalyticsEngine.ActionType.GamePlay,0,""); emit log_named_uint("gas for action 101 (warm slots)",x-gasleft());
    }
    function test_DaoStaleProposalAndNoDelegation() public {
        vm.expectRevert("Below proposal threshold"); dao.propose("t","d",GameFiDAO.ProposalType.Treasury,address(0),0,"");
        g.delegate(address(this)); vm.roll(block.number+1); vm.deal(address(dao),5 ether);
        uint256 id=dao.propose("t","d",GameFiDAO.ProposalType.Treasury,a,5 ether,""); vm.warp(block.timestamp+1 days); dao.castVote(id,1,""); vm.warp(block.timestamp+3650 days); dao.execute(id); assertEq(a.balance,5 ether,"executed 10 years later");
    }
    function test_DaoCannotRunItsOwnScriptedProposal() public {
        g.delegate(address(this)); uint256 id=dao.propose("t","d",GameFiDAO.ProposalType.Treasury,address(tok),0,abi.encodeWithSignature("updateBuybackConfig(uint256,uint256,uint256,uint256,bool)",1000,100000e18,86400,5000,true));
        vm.warp(block.timestamp+1 days); dao.castVote(id,1,""); vm.warp(block.timestamp+8 days); vm.expectRevert("Execution failed"); dao.execute(id);
    }
    function test_DaoDoubleVote() public {
        g.transfer(a,2_000_000e18); vm.prank(a); g.delegate(a); vm.prank(b); g.delegate(b); g.delegate(address(this)); uint256 id=dao.propose("t","d",GameFiDAO.ProposalType.Treasury,address(0),0,""); vm.warp(block.timestamp+1 days);
        vm.prank(a); dao.castVote(id,1,""); vm.prank(a); g.transfer(b,2_000_000e18); vm.prank(b); dao.castVote(id,1,""); assertEq(dao.getProposal(id).forVotes,4_000_000e18);
    }
    function test_BuybackPriceRiseOnlyReverts() public { tok.updateTokenPrice(100); tok.updateTokenPrice(200); t.approve(address(tok),type(uint256).max); uint256 x=t.balanceOf(address(this)); vm.expectRevert(stdError.arithmeticError); tok.executeBuyback(); assertEq(t.balanceOf(address(this)),x); }
    function test_BuybackStrandsHalf() public { tok.updateTokenPrice(200); tok.updateTokenPrice(100); t.approve(address(tok),type(uint256).max); uint256 sup=t.totalSupply(); vm.prank(a); tok.executeBuyback(); assertEq(t.balanceOf(address(tok)),50_000e18); assertEq(t.totalSupply(),sup,"burn does not reduce supply"); }
    function test_TournamentResultReverts() public {
        uint256 id=tour.createTournament("n","d",TournamentSystem.GameType.Chess,0,4,block.timestamp+1 days,1 days,false,0); tour.openRegistration(id); vm.prank(a); tour.registerForTournament(id); vm.prank(b); tour.registerForTournament(id); vm.warp(block.timestamp+1 days); tour.startTournament(id);
        vm.expectRevert(stdError.arithmeticError); tour.recordGameResult(id,a,b,a,1,0);
    }
    function test_TournamentOneEntrantFeeStuck() public {
        uint256 id=tour.createTournament("n","d",TournamentSystem.GameType.Chess,10e18,4,block.timestamp+1 days,1 days,false,0); tour.openRegistration(id); vm.startPrank(a); t.approve(address(tour),10e18); tour.registerForTournament(id); vm.stopPrank(); vm.warp(block.timestamp+365 days);
        vm.expectRevert("Not enough participants"); tour.startTournament(id); assertEq(t.balanceOf(address(tour)),10e18);
    }
    function test_BridgeSingleValidatorDrainWhilePaused() public { CrossChainBridge br=new CrossChainBridge(); t.transfer(address(br),500e18); br.grantRole(br.VALIDATOR_ROLE(),b); br.pause(); vm.prank(b); br.releaseBridgedAsset(b,address(t),0,false,500e18,bytes32(0)); assertEq(t.balanceOf(address(br)),0); }
}
