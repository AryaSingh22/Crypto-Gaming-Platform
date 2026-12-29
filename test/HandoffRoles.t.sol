// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import "../script/HandoffRoles.s.sol";
import "../src/GameToken.sol";
import "../src/GamePass.sol";
import "../src/PrizePool.sol";
import "../src/CoinFlip.sol";
import "../src/Lottery.sol";
import "../src/PvPBetting.sol";
import "../src/StakingPool.sol";
import "../src/NFTMarketplace.sol";
import "../src/PassUpgrade.sol";
import "../src/ReferralSystem.sol";
import "../src/MonitoringSystem.sol";
import "../src/governance/GameFiDAO.sol";
import "../src/tournaments/TournamentSystem.sol";
import "../src/tokenomics/AdvancedTokenomics.sol";
import "../src/analytics/AIAnalyticsEngine.sol";
import "../src/social/SocialGameFi.sol";
import "../src/bridge/CrossChainBridge.sol";

contract HandoffCaller is HandoffRoles {
    function callHandoff(HandoffConfig memory cfg, DeploymentAddresses memory addrs) external {
        vm.startPrank(cfg.deployer);
        handoff(cfg, addrs);
        vm.stopPrank();
    }
}

contract HandoffRolesTest is Test, HandoffRoles {
    address internal deployer = address(0xD001);
    address internal timelock = address(0x7100);
    address internal multisig = address(0xA115);
    address internal guardian = address(0x60A2);
    address internal governanceTokenHolder = address(0x60A0);
    address internal validator1 = address(0x1001);
    address internal validator2 = address(0x1002);
    address internal validator3 = address(0x1003);

    HandoffRoles.DeploymentAddresses internal addrs;

    function setUp() public {
        vm.startPrank(deployer);
        VRFCoordinatorV2_5Mock vrf = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        uint256 subId = vrf.createSubscription();
        bytes32 keyHash = bytes32(uint256(1));

        MonitoringSystem mon = new MonitoringSystem(deployer);
        GameToken gameToken = new GameToken("Game Token", "GAME", 1_000_000e18, 10_000_000e18, deployer, deployer);
        GamePass gamePass = new GamePass("Game Pass", "GPASS", "uri/", deployer, deployer);
        PrizePool prizePool = new PrizePool(address(gameToken), deployer, 200, deployer);
        CoinFlip coinFlip = new CoinFlip(address(vrf), subId, keyHash, address(prizePool), address(gameToken), address(gamePass), 10e18, 1000e18, deployer);
        Lottery lottery = new Lottery(address(vrf), subId, keyHash, address(gameToken), address(prizePool), address(gamePass), deployer, 50e18, deployer);
        PvPBetting pvp = new PvPBetting(address(vrf), subId, keyHash, address(gameToken), address(gamePass), deployer, 10e18, 1000e18, deployer);
        StakingPool staking = new StakingPool(address(gameToken), address(gamePass), deployer, deployer);
        NFTMarketplace market = new NFTMarketplace(address(gameToken), address(gamePass), deployer, deployer);
        PassUpgrade upgrade = new PassUpgrade(address(gameToken), address(gamePass), address(staking), deployer, deployer);
        ReferralSystem referral = new ReferralSystem(address(gameToken), address(gamePass), deployer, deployer);
        AIAnalyticsEngine ai = new AIAnalyticsEngine(address(mon));
        SocialGameFi social = new SocialGameFi(address(gameToken), deployer, address(mon));
        AdvancedTokenomics tok = new AdvancedTokenomics(address(gameToken), deployer, address(gameToken), address(mon));
        TournamentSystem tour = new TournamentSystem(address(gameToken), deployer, address(mon));
        CrossChainBridge bridge = new CrossChainBridge();
        GovernanceToken gov = new GovernanceToken();
        GameFiDAO dao = new GameFiDAO(address(gov), deployer, 1 days, 7 days, 1_000_000e18, 10);

        // Mirror DeployAllLocal inter-contract wiring
        gamePass.grantRole(gamePass.UPGRADER_ROLE(), address(upgrade));
        gov.grantRole(gov.MINTER_ROLE(), address(dao));
        tok.grantRole(tok.TOKENOMICS_ADMIN_ROLE(), address(dao));
        tok.grantRole(tok.FEE_MANAGER_ROLE(), address(tour));
        ai.grantRole(ai.AI_OPERATOR_ROLE(), address(tour));
        ai.grantRole(ai.AI_OPERATOR_ROLE(), address(social));
        mon.grantRole(mon.MONITOR_ROLE(), address(tour));
        mon.grantRole(mon.MONITOR_ROLE(), address(social));
        mon.grantRole(mon.MONITOR_ROLE(), address(tok));
        mon.grantRole(mon.MONITOR_ROLE(), address(ai));
        referral.grantRole(referral.ACTIVITY_RECORDER_ROLE(), address(coinFlip));
        bridge.grantRole(bridge.VALIDATOR_ROLE(), validator1);
        bridge.grantRole(bridge.VALIDATOR_ROLE(), validator2);
        bridge.grantRole(bridge.VALIDATOR_ROLE(), validator3);
        vm.stopPrank();

        addrs = HandoffRoles.DeploymentAddresses({
            gameToken: address(gameToken),
            gamePass: address(gamePass),
            prizePool: address(prizePool),
            coinFlip: address(coinFlip),
            lottery: address(lottery),
            pvpBetting: address(pvp),
            stakingPool: address(staking),
            nftMarketplace: address(market),
            passUpgrade: address(upgrade),
            referralSystem: address(referral),
            monitoringSystem: address(mon),
            governanceToken: address(gov),
            gameFiDAO: address(dao),
            tournamentSystem: address(tour),
            advancedTokenomics: address(tok),
            aiAnalyticsEngine: address(ai),
            socialGameFi: address(social),
            crossChainBridge: address(bridge)
        });
    }

    function _runHandoff(bool grantTimelockDaoAdmin) internal {
        HandoffRoles.HandoffConfig memory cfg = HandoffRoles.HandoffConfig({
            deployer: deployer,
            timelock: timelock,
            multisig: multisig,
            guardian: guardian,
            governanceTokenHolder: governanceTokenHolder,
            grantTimelockDaoAdmin: grantTimelockDaoAdmin
        });
        vm.startPrank(deployer);
        handoff(cfg, addrs);
        vm.stopPrank();
    }

    function test_HandoffRevokesDeployerAndPreservesProtocolRoles() public {
        uint256 handoffBlock = 100;
        vm.roll(handoffBlock);
        _runHandoff(true);

        GovernanceToken gov = GovernanceToken(addrs.governanceToken);
        assertEq(gov.balanceOf(deployer), 0, "deployer kept GDAO balance");
        assertEq(gov.getVotes(deployer), 0, "deployer kept GDAO votes");
        assertEq(gov.balanceOf(governanceTokenHolder), gov.totalSupply(), "holder missing full GDAO supply");

        vm.roll(handoffBlock + 1);
        verifyGovernanceAfterHandoff(deployer, handoffBlock, addrs);

        address[18] memory all = [
            addrs.gameToken, addrs.gamePass, addrs.prizePool, addrs.coinFlip,
            addrs.lottery, addrs.pvpBetting, addrs.stakingPool, addrs.nftMarketplace,
            addrs.passUpgrade, addrs.referralSystem, addrs.monitoringSystem,
            addrs.governanceToken, addrs.gameFiDAO, addrs.tournamentSystem,
            addrs.advancedTokenomics, addrs.aiAnalyticsEngine, addrs.socialGameFi,
            addrs.crossChainBridge
        ];

        for (uint256 i = 0; i < all.length; i++) {
            assertFalse(IAccessControl(all[i]).hasRole(DEFAULT_ADMIN_ROLE, deployer), "deployer kept DEFAULT_ADMIN_ROLE");
            assertTrue(IAccessControl(all[i]).hasRole(DEFAULT_ADMIN_ROLE, timelock), "timelock missing DEFAULT_ADMIN_ROLE");
        }

        // Verify deployer operational roles revoked
        assertFalse(GameToken(addrs.gameToken).hasRole(keccak256("MINTER_ROLE"), deployer));
        assertFalse(GameToken(addrs.gameToken).hasRole(keccak256("PAUSER_ROLE"), deployer));
        assertFalse(GamePass(addrs.gamePass).hasRole(keccak256("MINTER_ROLE"), deployer));
        assertFalse(GamePass(addrs.gamePass).hasRole(keccak256("PAUSER_ROLE"), deployer));
        assertFalse(PvPBetting(addrs.pvpBetting).hasRole(keccak256("BETTING_ADMIN_ROLE"), deployer));
        assertFalse(PvPBetting(addrs.pvpBetting).hasRole(keccak256("DISPUTE_RESOLVER_ROLE"), deployer));
        assertFalse(PvPBetting(addrs.pvpBetting).hasRole(keccak256("PAUSER_ROLE"), deployer));
        assertFalse(GameFiDAO(payable(addrs.gameFiDAO)).hasRole(keccak256("PROPOSER_ROLE"), deployer));
        assertFalse(GameFiDAO(payable(addrs.gameFiDAO)).hasRole(keccak256("EXECUTOR_ROLE"), deployer));
        assertFalse(GameFiDAO(payable(addrs.gameFiDAO)).hasRole(keccak256("GUARDIAN_ROLE"), deployer));
        assertFalse(GovernanceToken(addrs.governanceToken).hasRole(keccak256("MINTER_ROLE"), deployer));
        assertFalse(CrossChainBridge(addrs.crossChainBridge).hasRole(keccak256("VALIDATOR_ROLE"), deployer));
        assertFalse(CrossChainBridge(addrs.crossChainBridge).hasRole(keccak256("OPERATOR_ROLE"), deployer));
        assertFalse(AdvancedTokenomics(addrs.advancedTokenomics).hasRole(keccak256("TOKENOMICS_ADMIN_ROLE"), deployer));
        assertFalse(AdvancedTokenomics(addrs.advancedTokenomics).hasRole(keccak256("FEE_MANAGER_ROLE"), deployer));
        assertFalse(AdvancedTokenomics(addrs.advancedTokenomics).hasRole(keccak256("PAUSER_ROLE"), deployer));
        assertFalse(TournamentSystem(addrs.tournamentSystem).hasRole(keccak256("TOURNAMENT_ADMIN_ROLE"), deployer));
        assertFalse(TournamentSystem(addrs.tournamentSystem).hasRole(keccak256("GAME_OPERATOR_ROLE"), deployer));
        assertFalse(TournamentSystem(addrs.tournamentSystem).hasRole(keccak256("PAUSER_ROLE"), deployer));
        assertFalse(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("ANALYTICS_ADMIN_ROLE"), deployer));
        assertFalse(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("FRAUD_INVESTIGATOR_ROLE"), deployer));
        assertFalse(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("AI_OPERATOR_ROLE"), deployer));
        assertFalse(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("PAUSER_ROLE"), deployer));
        assertFalse(SocialGameFi(addrs.socialGameFi).hasRole(keccak256("SOCIAL_ADMIN_ROLE"), deployer));
        assertFalse(SocialGameFi(addrs.socialGameFi).hasRole(keccak256("MODERATOR_ROLE"), deployer));
        assertFalse(SocialGameFi(addrs.socialGameFi).hasRole(keccak256("CONTENT_MODERATOR_ROLE"), deployer));
        assertFalse(SocialGameFi(addrs.socialGameFi).hasRole(keccak256("PAUSER_ROLE"), deployer));
        assertFalse(MonitoringSystem(addrs.monitoringSystem).hasRole(keccak256("MONITOR_ROLE"), deployer));
        assertFalse(MonitoringSystem(addrs.monitoringSystem).hasRole(keccak256("SECURITY_ROLE"), deployer));
        assertFalse(MonitoringSystem(addrs.monitoringSystem).hasRole(keccak256("PAUSER_ROLE"), deployer));

        // Verify target roles granted
        assertTrue(GameToken(addrs.gameToken).hasRole(keccak256("PAUSER_ROLE"), guardian));
        assertTrue(Lottery(addrs.lottery).hasRole(keccak256("LOTTERY_ADMIN_ROLE"), timelock));
        assertFalse(Lottery(addrs.lottery).hasRole(keccak256("LOTTERY_ADMIN_ROLE"), multisig));
        assertTrue(Lottery(addrs.lottery).hasRole(keccak256("PAUSER_ROLE"), guardian));
        assertTrue(PvPBetting(addrs.pvpBetting).hasRole(keccak256("BETTING_ADMIN_ROLE"), timelock));
        assertFalse(PvPBetting(addrs.pvpBetting).hasRole(keccak256("BETTING_ADMIN_ROLE"), multisig));
        assertTrue(PvPBetting(addrs.pvpBetting).hasRole(keccak256("DISPUTE_RESOLVER_ROLE"), multisig));
        assertFalse(PvPBetting(addrs.pvpBetting).hasRole(keccak256("DISPUTE_RESOLVER_ROLE"), timelock));
        assertTrue(PvPBetting(addrs.pvpBetting).hasRole(keccak256("PAUSER_ROLE"), guardian));
        assertTrue(TournamentSystem(addrs.tournamentSystem).hasRole(keccak256("TOURNAMENT_ADMIN_ROLE"), multisig));
        assertFalse(TournamentSystem(addrs.tournamentSystem).hasRole(keccak256("TOURNAMENT_ADMIN_ROLE"), timelock));
        assertTrue(TournamentSystem(addrs.tournamentSystem).hasRole(keccak256("GAME_OPERATOR_ROLE"), multisig));
        assertTrue(TournamentSystem(addrs.tournamentSystem).hasRole(keccak256("PAUSER_ROLE"), guardian));
        assertTrue(AdvancedTokenomics(addrs.advancedTokenomics).hasRole(keccak256("TOKENOMICS_ADMIN_ROLE"), timelock));
        assertTrue(AdvancedTokenomics(addrs.advancedTokenomics).hasRole(keccak256("FEE_MANAGER_ROLE"), multisig));
        assertTrue(AdvancedTokenomics(addrs.advancedTokenomics).hasRole(keccak256("PAUSER_ROLE"), guardian));
        assertTrue(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("ANALYTICS_ADMIN_ROLE"), timelock));
        assertTrue(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("FRAUD_INVESTIGATOR_ROLE"), multisig));
        assertTrue(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("AI_OPERATOR_ROLE"), multisig));
        assertTrue(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("PAUSER_ROLE"), guardian));
        assertTrue(SocialGameFi(addrs.socialGameFi).hasRole(keccak256("SOCIAL_ADMIN_ROLE"), timelock));
        assertTrue(SocialGameFi(addrs.socialGameFi).hasRole(keccak256("MODERATOR_ROLE"), multisig));
        assertTrue(SocialGameFi(addrs.socialGameFi).hasRole(keccak256("CONTENT_MODERATOR_ROLE"), multisig));
        assertTrue(SocialGameFi(addrs.socialGameFi).hasRole(keccak256("PAUSER_ROLE"), guardian));
        assertTrue(GameFiDAO(payable(addrs.gameFiDAO)).hasRole(keccak256("GUARDIAN_ROLE"), guardian));
        assertTrue(GameFiDAO(payable(addrs.gameFiDAO)).hasRole(DEFAULT_ADMIN_ROLE, addrs.gameFiDAO));
        assertTrue(CrossChainBridge(addrs.crossChainBridge).hasRole(keccak256("OPERATOR_ROLE"), guardian));
        assertTrue(CrossChainBridge(addrs.crossChainBridge).hasRole(keccak256("VALIDATOR_ROLE"), validator1));
        assertTrue(CrossChainBridge(addrs.crossChainBridge).hasRole(keccak256("VALIDATOR_ROLE"), validator2));
        assertTrue(CrossChainBridge(addrs.crossChainBridge).hasRole(keccak256("VALIDATOR_ROLE"), validator3));

        // Verify inter-contract roles stayed intact
        assertTrue(GamePass(addrs.gamePass).hasRole(keccak256("UPGRADER_ROLE"), addrs.passUpgrade));
        assertTrue(GovernanceToken(addrs.governanceToken).hasRole(keccak256("MINTER_ROLE"), addrs.gameFiDAO));
        assertTrue(AdvancedTokenomics(addrs.advancedTokenomics).hasRole(keccak256("TOKENOMICS_ADMIN_ROLE"), addrs.gameFiDAO));
        assertTrue(AdvancedTokenomics(addrs.advancedTokenomics).hasRole(keccak256("FEE_MANAGER_ROLE"), addrs.tournamentSystem));
        assertTrue(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("AI_OPERATOR_ROLE"), addrs.tournamentSystem));
        assertTrue(AIAnalyticsEngine(addrs.aiAnalyticsEngine).hasRole(keccak256("AI_OPERATOR_ROLE"), addrs.socialGameFi));
        assertTrue(MonitoringSystem(addrs.monitoringSystem).hasRole(keccak256("MONITOR_ROLE"), addrs.tournamentSystem));
        assertTrue(MonitoringSystem(addrs.monitoringSystem).hasRole(keccak256("MONITOR_ROLE"), addrs.socialGameFi));
        assertTrue(MonitoringSystem(addrs.monitoringSystem).hasRole(keccak256("MONITOR_ROLE"), addrs.advancedTokenomics));
        assertTrue(MonitoringSystem(addrs.monitoringSystem).hasRole(keccak256("MONITOR_ROLE"), addrs.aiAnalyticsEngine));
        assertTrue(ReferralSystem(addrs.referralSystem).hasRole(keccak256("ACTIVITY_RECORDER_ROLE"), addrs.coinFlip));

        // Verify VRF ConfirmedOwner transfer completes on acceptOwnership()
        vm.startPrank(timelock);
        CoinFlip(addrs.coinFlip).acceptOwnership();
        Lottery(addrs.lottery).acceptOwnership();
        PvPBetting(addrs.pvpBetting).acceptOwnership();
        vm.stopPrank();
        assertEq(CoinFlip(addrs.coinFlip).owner(), timelock);
        assertEq(Lottery(addrs.lottery).owner(), timelock);
        assertEq(PvPBetting(addrs.pvpBetting).owner(), timelock);
    }

    function test_HandoffPureDaoSelfGovernance() public {
        uint256 handoffBlock = 100;
        vm.roll(handoffBlock);
        _runHandoff(false);
        GameFiDAO dao = GameFiDAO(payable(addrs.gameFiDAO));
        GovernanceToken gov = GovernanceToken(addrs.governanceToken);
        assertFalse(dao.hasRole(DEFAULT_ADMIN_ROLE, deployer));
        assertFalse(dao.hasRole(DEFAULT_ADMIN_ROLE, timelock));
        assertTrue(dao.hasRole(DEFAULT_ADMIN_ROLE, address(dao)));
        assertEq(gov.balanceOf(deployer), 0);
        assertEq(gov.getVotes(deployer), 0);
        assertEq(gov.balanceOf(governanceTokenHolder), gov.totalSupply());
        vm.roll(handoffBlock + 1);
        verifyGovernanceAfterHandoff(deployer, handoffBlock, addrs);
    }

    function test_HandoffFinalCheckCatchesRetainedNewRoles() public {
        HandoffCaller caller = new HandoffCaller();

        // Transfer DEFAULT_ADMIN_ROLE on PvPBetting away first while leaving only DISPUTE_RESOLVER_ROLE on deployer
        vm.startPrank(deployer);
        PvPBetting(addrs.pvpBetting).revokeRole(BETTING_ADMIN_ROLE, deployer);
        PvPBetting(addrs.pvpBetting).revokeRole(PAUSER_ROLE, deployer);
        PvPBetting(addrs.pvpBetting).grantRole(DEFAULT_ADMIN_ROLE, timelock);
        PvPBetting(addrs.pvpBetting).renounceRole(DEFAULT_ADMIN_ROLE, deployer);
        vm.stopPrank();

        HandoffRoles.HandoffConfig memory cfg = HandoffRoles.HandoffConfig({
            deployer: deployer,
            timelock: timelock,
            multisig: multisig,
            guardian: guardian,
            governanceTokenHolder: governanceTokenHolder,
            grantTimelockDaoAdmin: true
        });
        vm.expectRevert("Deployer retains PvPBetting DISPUTE_RESOLVER_ROLE");
        caller.callHandoff(cfg, addrs);

        // Clear PvPBetting dispute resolver role, then verify retained TournamentSystem PAUSER_ROLE is caught
        vm.prank(timelock);
        PvPBetting(addrs.pvpBetting).revokeRole(DISPUTE_RESOLVER_ROLE, deployer);
        vm.startPrank(deployer);
        TournamentSystem(addrs.tournamentSystem).revokeRole(TOURNAMENT_ADMIN_ROLE, deployer);
        TournamentSystem(addrs.tournamentSystem).revokeRole(GAME_OPERATOR_ROLE, deployer);
        TournamentSystem(addrs.tournamentSystem).grantRole(DEFAULT_ADMIN_ROLE, timelock);
        TournamentSystem(addrs.tournamentSystem).renounceRole(DEFAULT_ADMIN_ROLE, deployer);
        vm.stopPrank();

        vm.expectRevert("Deployer retains TournamentSystem PAUSER_ROLE");
        caller.callHandoff(cfg, addrs);
    }
}
