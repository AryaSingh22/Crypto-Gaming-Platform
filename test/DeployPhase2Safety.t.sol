// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../script/DeployPhase2.s.sol";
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
import "../src/analytics/AIAnalyticsEngine.sol";
import "../src/social/SocialGameFi.sol";
import "../src/tokenomics/AdvancedTokenomics.sol";
import "../src/tournaments/TournamentSystem.sol";
import "../src/governance/GameFiDAO.sol";

contract Phase2Harness is DeployPhase2 {
    function deployAndConfigure(DeployConfig memory cfg, address deployer)
        external
        returns (AllContracts memory c)
    {
        c = deployCompleteEcosystem(cfg, deployer);
        configurePhase2Ecosystem(c, cfg, deployer);
    }

    function verifyCore(CoreWiring memory core, address expectedTreasury) external view {
        _verifyCoreWiring(core, expectedTreasury);
    }

    function verifyPhase3(Phase3Wiring memory phase3) external view {
        _verifyPhase3Wiring(phase3);
    }
}

contract Phase2HandoffRunner is HandoffRoles {
    function runHandoff(HandoffConfig memory cfg, DeploymentAddresses memory addrs) external {
        vm.startPrank(cfg.deployer);
        handoff(cfg, addrs);
        vm.stopPrank();
    }
}

contract DeployPhase2SafetyTest is Test, DeployPhase2 {
    address internal constant DEPLOYER = address(0xD001);
    address internal constant ADMIN = address(0xAD01);
    address internal constant TREASURY = address(0x7EA1);
    address internal constant TIMELOCK = address(0x7100);
    address internal constant MULTISIG = address(0xA115);
    address internal constant GUARDIAN = address(0x60A2);

    function _cfg(address admin, address treasury) internal pure returns (DeployConfig memory cfg) {
        cfg.tokenName = "G";
        cfg.tokenSymbol = "G";
        cfg.initialSupply = 1_000_000e18;
        cfg.maxSupply = 10_000_000e18;
        cfg.passName = "P";
        cfg.passSymbol = "P";
        cfg.baseURI = "https://example.com/";
        cfg.prizePoolFeeBps = 200;
        cfg.coinFlipMinBet = 10e18;
        cfg.coinFlipMaxBet = 1000e18;
        cfg.lotteryTicketPrice = 50e18;
        cfg.minBetAmount = 10e18;
        cfg.maxBetAmount = 1000e18;
        cfg.vrfCoordinator = address(0xC0);
        cfg.keyHash = bytes32(uint256(1));
        cfg.subscriptionId = 1;
        cfg.admin = admin;
        cfg.treasury = treasury;
    }

    function _deployAsDeployer(address admin, address treasury) internal returns (AllContracts memory c) {
        DeployConfig memory cfg = _cfg(admin, treasury);
        vm.startPrank(DEPLOYER);
        c = deployCompleteEcosystem(cfg, DEPLOYER);
        configurePhase2Ecosystem(c, cfg, DEPLOYER);
        vm.stopPrank();
    }

    function _toCore(AllContracts memory c) internal pure returns (CoreWiring memory) {
        return CoreWiring({
            gameToken: c.phase1.gameToken,
            gamePass: c.phase1.gamePass,
            prizePool: c.phase1.prizePool,
            coinFlip: c.phase1.coinFlip,
            lottery: c.phase2.lottery,
            pvpBetting: c.phase2.pvpBetting,
            stakingPool: c.phase2.stakingPool,
            nftMarketplace: c.phase2.nftMarketplace,
            passUpgrade: c.phase2.passUpgrade,
            referralSystem: c.phase2.referralSystem,
            monitoringSystem: c.phase2.monitoringSystem
        });
    }

    // Flipped PocOps.test_1: Phase 2 must succeed with three distinct deployer, admin, and treasury addresses.
    function test_1_Phase2SucceedsWithSeparateAdmin() public {
        assertTrue(DEPLOYER != ADMIN && ADMIN != TREASURY && DEPLOYER != TREASURY);
        AllContracts memory c = _deployAsDeployer(ADMIN, TREASURY);

        assertEq(GamePass(c.phase1.gamePass).treasury(), TREASURY);
        assertEq(PrizePool(c.phase1.prizePool).treasury(), TREASURY);
        assertEq(Lottery(c.phase2.lottery).treasury(), TREASURY);
        assertEq(PvPBetting(c.phase2.pvpBetting).treasury(), TREASURY);
        assertEq(StakingPool(c.phase2.stakingPool).treasury(), TREASURY);
        assertEq(NFTMarketplace(c.phase2.nftMarketplace).treasury(), TREASURY);
        assertEq(PassUpgrade(c.phase2.passUpgrade).treasury(), TREASURY);
        assertEq(ReferralSystem(c.phase2.referralSystem).treasury(), TREASURY);

        assertTrue(c.phase2.monitoringSystem.code.length > 0);
        assertTrue(c.phase2.referralSystem.code.length > 0);
        assertEq(address(Lottery(c.phase2.lottery).referrals()), c.phase2.referralSystem);
        assertTrue(GamePass(c.phase1.gamePass).publicMintEnabled());
        assertEq(GameToken(c.phase1.gameToken).balanceOf(DEPLOYER), 0);
        assertEq(GameToken(c.phase1.gameToken).balanceOf(TREASURY), 700_000e18);
        assertEq(GameToken(c.phase1.gameToken).balanceOf(c.phase1.prizePool), 200_000e18);
        assertEq(GameToken(c.phase1.gameToken).balanceOf(c.phase2.stakingPool), 100_000e18);
        assertTrue(PrizePool(c.phase1.prizePool).authorizedGames(c.phase1.coinFlip));
        assertTrue(PrizePool(c.phase1.prizePool).authorizedGames(c.phase2.lottery));

        ReferralSystem ref = ReferralSystem(c.phase2.referralSystem);
        bytes32 recorder = ref.ACTIVITY_RECORDER_ROLE();
        assertTrue(ref.hasRole(recorder, c.phase1.coinFlip));
        assertTrue(ref.hasRole(recorder, c.phase2.lottery));
        assertTrue(ref.hasRole(recorder, c.phase2.pvpBetting));
        assertTrue(ref.hasRole(recorder, c.phase2.stakingPool));
        assertTrue(ref.hasRole(recorder, c.phase2.nftMarketplace));
    }

    // Flipped PocOps.test_2: Separate treasury gets remaining GAME and funds ReferralSystem via approval.
    function test_2_Phase2SucceedsWithSeparateTreasury() public {
        AllContracts memory c = _deployAsDeployer(ADMIN, TREASURY);
        GameToken token = GameToken(c.phase1.gameToken);
        ReferralSystem ref = ReferralSystem(c.phase2.referralSystem);

        assertEq(token.balanceOf(DEPLOYER), 0);
        assertEq(token.balanceOf(TREASURY), 700_000e18);
        assertEq(token.allowance(TREASURY, address(ref)), 0);

        address alice = address(0xA11CE);
        address bob = address(0xB0B);
        vm.prank(alice);
        ref.registerWithReferral("", "ALICE");
        vm.prank(bob);
        ref.registerWithReferral("ALICE", "BOB");

        vm.prank(TREASURY);
        token.approve(address(ref), 100_000e18);

        vm.prank(c.phase1.coinFlip);
        ref.recordActivity(bob, ReferralSystem.ActivityType.GamePlay, 1_000e18);

        assertGt(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(TREASURY), 700_000e18 - token.balanceOf(alice));
    }

    // Flipped PocOps.test_3: Phase 2 grants UPGRADER_ROLE to PassUpgrade so instant & stake upgrades deliver.
    function test_3_Phase2GrantsUpgraderAndDeliversUpgrades() public {
        AllContracts memory c = _deployAsDeployer(ADMIN, TREASURY);
        GamePass p = GamePass(c.phase1.gamePass);
        assertTrue(p.hasRole(p.UPGRADER_ROLE(), c.phase2.passUpgrade));

        address u = address(0xA11CE);
        vm.prank(DEPLOYER);
        p.adminMint(u, GamePass.Tier.Bronze);
        deal(c.phase1.gameToken, u, 5000e18);
        vm.startPrank(u);
        GameToken(c.phase1.gameToken).approve(c.phase2.passUpgrade, 5000e18);
        PassUpgrade(c.phase2.passUpgrade).instantUpgrade(1, 0);
        vm.stopPrank();
        assertEq(uint8(p.tierOf(1)), uint8(GamePass.Tier.Silver));

        vm.prank(DEPLOYER);
        p.adminMint(u, GamePass.Tier.Bronze);
        vm.startPrank(u);
        PassUpgrade(c.phase2.passUpgrade).startStakeUpgrade(2, 2);
        vm.warp(block.timestamp + 30 days);
        PassUpgrade(c.phase2.passUpgrade).completeStakeUpgrade(1);
        vm.stopPrank();
        assertEq(uint8(p.tierOf(2)), uint8(GamePass.Tier.Silver));
    }

    function test_4_Phase2PreservesContractDefaults() public {
        AllContracts memory c = _deployAsDeployer(ADMIN, TREASURY);
        assertEq(StakingPool(c.phase2.stakingPool).baseRewardRate(), 1e9);
        assertEq(StakingPool(c.phase2.stakingPool).minStakeAmount(), 100e18);
        assertEq(NFTMarketplace(c.phase2.nftMarketplace).marketplaceFee(), 250);
        assertEq(NFTMarketplace(c.phase2.nftMarketplace).royaltyFee(), 500);
        assertEq(PvPBetting(c.phase2.pvpBetting).platformFeeBps(), 250);
    }

    function test_5_PublicMintEnabledLastAndWiringCheckFailsWhenBroken() public {
        DeployConfig memory cfg = _cfg(ADMIN, TREASURY);
        vm.startPrank(DEPLOYER);
        AllContracts memory c = deployCompleteEcosystem(cfg, DEPLOYER);
        assertFalse(GamePass(c.phase1.gamePass).publicMintEnabled());

        vm.recordLogs();
        configurePhase2Ecosystem(c, cfg, DEPLOYER);
        vm.stopPrank();

        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertGt(logs.length, 0);
        Vm.Log memory lastLog = logs[logs.length - 1];
        assertEq(lastLog.emitter, c.phase1.gamePass);
        assertEq(lastLog.topics[0], keccak256("PublicMintToggled(bool)"));
        assertTrue(abi.decode(lastLog.data, (bool)));

        Phase2Harness verifier = new Phase2Harness();
        CoreWiring memory core = _toCore(c);
        verifier.verifyCore(core, TREASURY);

        // Missing UPGRADER_ROLE
        GamePass p = GamePass(c.phase1.gamePass);
        bytes32 upgraderRole = p.UPGRADER_ROLE();
        vm.prank(DEPLOYER);
        p.revokeRole(upgraderRole, c.phase2.passUpgrade);
        vm.expectRevert("PassUpgrade missing UPGRADER_ROLE");
        verifier.verifyCore(core, TREASURY);
        vm.prank(DEPLOYER);
        p.grantRole(upgraderRole, c.phase2.passUpgrade);

        // Missing PrizePool authorization
        vm.prank(DEPLOYER);
        PrizePool(c.phase1.prizePool).authorizeGame(c.phase1.coinFlip, false);
        vm.expectRevert("CoinFlip not authorized in PrizePool");
        verifier.verifyCore(core, TREASURY);
        vm.prank(DEPLOYER);
        PrizePool(c.phase1.prizePool).authorizeGame(c.phase1.coinFlip, true);

        // Missing ACTIVITY_RECORDER_ROLE
        ReferralSystem ref = ReferralSystem(c.phase2.referralSystem);
        bytes32 recorder = ref.ACTIVITY_RECORDER_ROLE();
        vm.prank(DEPLOYER);
        ref.revokeRole(recorder, c.phase2.nftMarketplace);
        vm.expectRevert("NFTMarketplace missing ACTIVITY_RECORDER_ROLE");
        verifier.verifyCore(core, TREASURY);
        vm.prank(DEPLOYER);
        ref.grantRole(recorder, c.phase2.nftMarketplace);

        // Lottery referrals mismatch
        vm.prank(DEPLOYER);
        Lottery(c.phase2.lottery).setReferrals(ReferralSystem(address(0)));
        vm.expectRevert("Lottery referrals mismatch");
        verifier.verifyCore(core, TREASURY);
        vm.prank(DEPLOYER);
        Lottery(c.phase2.lottery).setReferrals(ref);

        // Treasury mismatch
        vm.expectRevert("GamePass treasury mismatch");
        verifier.verifyCore(core, ADMIN);

        // Missing MonitoringSystem code
        core.monitoringSystem = address(0xDEAD);
        vm.expectRevert("MonitoringSystem has no code");
        verifier.verifyCore(core, TREASURY);
    }

    function test_6_Phase2FollowedByHandoffRemovesAllDeployerAccess() public {
        AllContracts memory c = _deployAsDeployer(ADMIN, TREASURY);

        Phase2HandoffRunner handoffRunner = new Phase2HandoffRunner();
        HandoffRoles.HandoffConfig memory hcfg = HandoffRoles.HandoffConfig({
            deployer: DEPLOYER,
            timelock: TIMELOCK,
            multisig: MULTISIG,
            guardian: GUARDIAN,
            governanceTokenHolder: address(0),
            grantTimelockDaoAdmin: true
        });
        HandoffRoles.DeploymentAddresses memory addrs;
        addrs.gameToken = c.phase1.gameToken;
        addrs.gamePass = c.phase1.gamePass;
        addrs.prizePool = c.phase1.prizePool;
        addrs.coinFlip = c.phase1.coinFlip;
        addrs.lottery = c.phase2.lottery;
        addrs.pvpBetting = c.phase2.pvpBetting;
        addrs.stakingPool = c.phase2.stakingPool;
        addrs.nftMarketplace = c.phase2.nftMarketplace;
        addrs.passUpgrade = c.phase2.passUpgrade;
        addrs.referralSystem = c.phase2.referralSystem;
        addrs.monitoringSystem = c.phase2.monitoringSystem;

        handoffRunner.runHandoff(hcfg, addrs);

        assertEq(GameToken(c.phase1.gameToken).balanceOf(DEPLOYER), 0);
        assertTrue(GamePass(c.phase1.gamePass).hasRole(GamePass(c.phase1.gamePass).UPGRADER_ROLE(), c.phase2.passUpgrade));
        assertTrue(
            StakingPool(c.phase2.stakingPool).hasRole(
                StakingPool(c.phase2.stakingPool).REWARD_DISTRIBUTOR_ROLE(),
                TREASURY
            )
        );
        assertTrue(
            StakingPool(c.phase2.stakingPool).hasRole(
                StakingPool(c.phase2.stakingPool).REWARD_DISTRIBUTOR_ROLE(),
                MULTISIG
            )
        );
        assertEq(CoinFlip(c.phase1.coinFlip).owner(), DEPLOYER);
        vm.startPrank(TIMELOCK);
        CoinFlip(c.phase1.coinFlip).acceptOwnership();
        Lottery(c.phase2.lottery).acceptOwnership();
        PvPBetting(c.phase2.pvpBetting).acceptOwnership();
        vm.stopPrank();
        assertEq(CoinFlip(c.phase1.coinFlip).owner(), TIMELOCK);
        assertEq(Lottery(c.phase2.lottery).owner(), TIMELOCK);
        assertEq(PvPBetting(c.phase2.pvpBetting).owner(), TIMELOCK);
    }

    function test_7_Phase2RejectsZeroAddresses() public {
        Phase2Harness h = new Phase2Harness();
        DeployConfig memory cfg = _cfg(ADMIN, TREASURY);
        vm.expectRevert("Invalid deployer");
        h.deployAndConfigure(cfg, address(0));

        cfg.treasury = address(0);
        vm.expectRevert("Invalid treasury");
        h.deployAndConfigure(cfg, DEPLOYER);

        cfg = _cfg(address(0), TREASURY);
        vm.expectRevert("Invalid admin");
        h.deployAndConfigure(cfg, DEPLOYER);
    }

    function test_8_VerifyPhase3WiringFailsWhenRoleMissing() public {
        vm.startPrank(DEPLOYER);
        GameToken token = new GameToken("G", "G", 1_000_000e18, 10_000_000e18, DEPLOYER, DEPLOYER);
        MonitoringSystem mon = new MonitoringSystem(DEPLOYER);
        AIAnalyticsEngine ai = new AIAnalyticsEngine(address(mon));
        SocialGameFi soc = new SocialGameFi(address(token), TREASURY, address(mon));
        AdvancedTokenomics tok = new AdvancedTokenomics(address(token), TREASURY, address(token), address(mon));
        TournamentSystem tour = new TournamentSystem(address(token), TREASURY, address(mon));
        GovernanceToken gov = new GovernanceToken();
        GameFiDAO dao = new GameFiDAO(address(gov), TREASURY, 1 days, 7 days, 1_000_000e18, 10);

        Phase3Wiring memory p3 = Phase3Wiring({
            monitoringSystem: address(mon),
            governanceToken: address(gov),
            gameFiDAO: address(dao),
            tournamentSystem: address(tour),
            advancedTokenomics: address(tok),
            aiAnalyticsEngine: address(ai),
            socialGameFi: address(soc)
        });
        _wirePhase3(p3);
        vm.stopPrank();

        Phase2Harness verifier = new Phase2Harness();
        verifier.verifyPhase3(p3);

        bytes32 monitorRole = mon.MONITOR_ROLE();
        vm.prank(DEPLOYER);
        mon.revokeRole(monitorRole, address(ai));
        vm.expectRevert("AIAnalyticsEngine missing MONITOR_ROLE");
        verifier.verifyPhase3(p3);
    }
}
