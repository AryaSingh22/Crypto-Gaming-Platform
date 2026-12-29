// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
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

/**
 * @title DeploymentBase
 * @notice Shared wiring, pool funding, and post-wiring verification helpers for deployment scripts.
 * @dev Used by DeployAllLocal and DeployPhase2 (and reusable by Phase 3 scripts).
 *      Contract addresses depend on deployer nonce order, so callers keep their own deployment
 *      sequence and invoke these helpers only after deploying contracts.
 */
abstract contract DeploymentBase is Script {
    struct CoreWiring {
        address gameToken;
        address gamePass;
        address prizePool;
        address coinFlip;
        address lottery;
        address pvpBetting;
        address stakingPool;
        address nftMarketplace;
        address passUpgrade;
        address referralSystem;
        address monitoringSystem;
    }

    struct Phase3Wiring {
        address monitoringSystem;
        address governanceToken;
        address gameFiDAO;
        address tournamentSystem;
        address advancedTokenomics;
        address aiAnalyticsEngine;
        address socialGameFi;
    }

    function _wireCore(CoreWiring memory c) internal {
        _requireCoreAddresses(c);

        PrizePool prizePool = PrizePool(c.prizePool);
        prizePool.authorizeGame(c.coinFlip, true);
        prizePool.authorizeGame(c.lottery, true);

        GamePass gamePass = GamePass(c.gamePass);
        gamePass.grantRole(gamePass.UPGRADER_ROLE(), c.passUpgrade);

        ReferralSystem referralSystem = ReferralSystem(c.referralSystem);
        bytes32 recorderRole = referralSystem.ACTIVITY_RECORDER_ROLE();
        referralSystem.grantRole(recorderRole, c.coinFlip);
        referralSystem.grantRole(recorderRole, c.lottery);
        referralSystem.grantRole(recorderRole, c.pvpBetting);
        referralSystem.grantRole(recorderRole, c.stakingPool);
        referralSystem.grantRole(recorderRole, c.nftMarketplace);

        Lottery(c.lottery).setReferrals(referralSystem);
    }

    function _fundPools(
        address gameTokenAddress,
        address prizePoolAddress,
        address stakingPoolAddress,
        uint256 prizePoolAmount,
        uint256 stakingRewardsAmount
    ) internal {
        require(gameTokenAddress != address(0), "Zero GameToken");
        GameToken gameToken = GameToken(gameTokenAddress);

        if (prizePoolAmount > 0) {
            require(prizePoolAddress != address(0), "Zero PrizePool");
            gameToken.approve(prizePoolAddress, prizePoolAmount);
            PrizePool(prizePoolAddress).deposit(prizePoolAmount);
        }

        if (stakingRewardsAmount > 0) {
            require(stakingPoolAddress != address(0), "Zero StakingPool");
            gameToken.approve(stakingPoolAddress, stakingRewardsAmount);
            StakingPool(stakingPoolAddress).distributeRewards(stakingRewardsAmount);
        }
    }

    function _wirePhase3(Phase3Wiring memory p) internal {
        _requirePhase3Addresses(p);

        GovernanceToken govToken = GovernanceToken(p.governanceToken);
        govToken.grantRole(govToken.MINTER_ROLE(), p.gameFiDAO);

        AdvancedTokenomics advancedTokenomics = AdvancedTokenomics(p.advancedTokenomics);
        advancedTokenomics.grantRole(advancedTokenomics.TOKENOMICS_ADMIN_ROLE(), p.gameFiDAO);

        AIAnalyticsEngine aiAnalytics = AIAnalyticsEngine(p.aiAnalyticsEngine);
        bytes32 aiOperatorRole = aiAnalytics.AI_OPERATOR_ROLE();
        aiAnalytics.grantRole(aiOperatorRole, p.tournamentSystem);
        aiAnalytics.grantRole(aiOperatorRole, p.socialGameFi);

        advancedTokenomics.grantRole(advancedTokenomics.FEE_MANAGER_ROLE(), p.tournamentSystem);

        MonitoringSystem monitoring = MonitoringSystem(p.monitoringSystem);
        bytes32 monitorRole = monitoring.MONITOR_ROLE();
        monitoring.grantRole(monitorRole, p.tournamentSystem);
        monitoring.grantRole(monitorRole, p.socialGameFi);
        monitoring.grantRole(monitorRole, p.advancedTokenomics);
        monitoring.grantRole(monitorRole, p.aiAnalyticsEngine);
    }

    function _verifyCoreWiring(CoreWiring memory c, address expectedTreasury) internal view {
        _requireCoreAddresses(c);
        require(expectedTreasury != address(0), "Zero expected treasury");

        // Role and cross-contract wiring
        PrizePool prizePool = PrizePool(c.prizePool);
        require(prizePool.authorizedGames(c.coinFlip), "CoinFlip not authorized in PrizePool");
        require(prizePool.authorizedGames(c.lottery), "Lottery not authorized in PrizePool");

        GamePass gamePass = GamePass(c.gamePass);
        require(gamePass.hasRole(gamePass.UPGRADER_ROLE(), c.passUpgrade), "PassUpgrade missing UPGRADER_ROLE");

        ReferralSystem referralSystem = ReferralSystem(c.referralSystem);
        bytes32 recorderRole = referralSystem.ACTIVITY_RECORDER_ROLE();
        require(referralSystem.hasRole(recorderRole, c.coinFlip), "CoinFlip missing ACTIVITY_RECORDER_ROLE");
        require(referralSystem.hasRole(recorderRole, c.lottery), "Lottery missing ACTIVITY_RECORDER_ROLE");
        require(referralSystem.hasRole(recorderRole, c.pvpBetting), "PvPBetting missing ACTIVITY_RECORDER_ROLE");
        require(referralSystem.hasRole(recorderRole, c.stakingPool), "StakingPool missing ACTIVITY_RECORDER_ROLE");
        require(referralSystem.hasRole(recorderRole, c.nftMarketplace), "NFTMarketplace missing ACTIVITY_RECORDER_ROLE");

        Lottery lottery = Lottery(c.lottery);
        require(address(lottery.referrals()) == c.referralSystem, "Lottery referrals mismatch");

        // Verify MonitoringSystem is a live MonitoringSystem contract
        require(c.monitoringSystem.code.length > 0, "MonitoringSystem has no code");
        require(
            MonitoringSystem(c.monitoringSystem).MONITOR_ROLE() == keccak256("MONITOR_ROLE"),
            "Invalid MonitoringSystem"
        );

        // Verify constructor links match across core and Phase 2 contracts
        CoinFlip coinFlip = CoinFlip(c.coinFlip);
        PvPBetting pvpBetting = PvPBetting(c.pvpBetting);
        StakingPool stakingPool = StakingPool(c.stakingPool);
        NFTMarketplace nftMarketplace = NFTMarketplace(c.nftMarketplace);
        PassUpgrade passUpgrade = PassUpgrade(c.passUpgrade);

        require(address(prizePool.gameToken()) == c.gameToken, "PrizePool gameToken mismatch");

        require(address(coinFlip.prizePool()) == c.prizePool, "CoinFlip prizePool mismatch");
        require(address(coinFlip.gameToken()) == c.gameToken, "CoinFlip gameToken mismatch");
        require(address(coinFlip.gamePass()) == c.gamePass, "CoinFlip gamePass mismatch");

        require(address(lottery.prizePool()) == c.prizePool, "Lottery prizePool mismatch");
        require(address(lottery.gameToken()) == c.gameToken, "Lottery gameToken mismatch");
        require(address(lottery.gamePass()) == c.gamePass, "Lottery gamePass mismatch");

        require(address(pvpBetting.gameToken()) == c.gameToken, "PvPBetting gameToken mismatch");
        require(address(pvpBetting.gamePass()) == c.gamePass, "PvPBetting gamePass mismatch");

        require(address(stakingPool.gameToken()) == c.gameToken, "StakingPool gameToken mismatch");
        require(address(stakingPool.gamePass()) == c.gamePass, "StakingPool gamePass mismatch");

        require(address(nftMarketplace.gameToken()) == c.gameToken, "NFTMarketplace gameToken mismatch");
        require(address(nftMarketplace.gamePass()) == c.gamePass, "NFTMarketplace gamePass mismatch");

        require(address(passUpgrade.gameToken()) == c.gameToken, "PassUpgrade gameToken mismatch");
        require(address(passUpgrade.gamePass()) == c.gamePass, "PassUpgrade gamePass mismatch");
        require(address(passUpgrade.stakingPool()) == c.stakingPool, "PassUpgrade stakingPool mismatch");

        require(address(referralSystem.gameToken()) == c.gameToken, "ReferralSystem gameToken mismatch");
        require(address(referralSystem.gamePass()) == c.gamePass, "ReferralSystem gamePass mismatch");

        // Verify treasury across all contracts that expose treasury()
        require(gamePass.treasury() == expectedTreasury, "GamePass treasury mismatch");
        require(prizePool.treasury() == expectedTreasury, "PrizePool treasury mismatch");
        require(lottery.treasury() == expectedTreasury, "Lottery treasury mismatch");
        require(pvpBetting.treasury() == expectedTreasury, "PvPBetting treasury mismatch");
        require(stakingPool.treasury() == expectedTreasury, "StakingPool treasury mismatch");
        require(nftMarketplace.treasury() == expectedTreasury, "NFTMarketplace treasury mismatch");
        require(passUpgrade.treasury() == expectedTreasury, "PassUpgrade treasury mismatch");
        require(referralSystem.treasury() == expectedTreasury, "ReferralSystem treasury mismatch");
    }

    function _verifyPhase3Wiring(Phase3Wiring memory p) internal view {
        _requirePhase3Addresses(p);

        GovernanceToken govToken = GovernanceToken(p.governanceToken);
        require(govToken.hasRole(govToken.MINTER_ROLE(), p.gameFiDAO), "GameFiDAO missing GDAO MINTER_ROLE");

        AdvancedTokenomics advancedTokenomics = AdvancedTokenomics(p.advancedTokenomics);
        require(
            advancedTokenomics.hasRole(advancedTokenomics.TOKENOMICS_ADMIN_ROLE(), p.gameFiDAO),
            "GameFiDAO missing TOKENOMICS_ADMIN_ROLE"
        );
        require(
            advancedTokenomics.hasRole(advancedTokenomics.FEE_MANAGER_ROLE(), p.tournamentSystem),
            "TournamentSystem missing FEE_MANAGER_ROLE"
        );

        AIAnalyticsEngine aiAnalytics = AIAnalyticsEngine(p.aiAnalyticsEngine);
        bytes32 aiOperatorRole = aiAnalytics.AI_OPERATOR_ROLE();
        require(aiAnalytics.hasRole(aiOperatorRole, p.tournamentSystem), "TournamentSystem missing AI_OPERATOR_ROLE");
        require(aiAnalytics.hasRole(aiOperatorRole, p.socialGameFi), "SocialGameFi missing AI_OPERATOR_ROLE");

        MonitoringSystem monitoring = MonitoringSystem(p.monitoringSystem);
        bytes32 monitorRole = monitoring.MONITOR_ROLE();
        require(monitoring.hasRole(monitorRole, p.tournamentSystem), "TournamentSystem missing MONITOR_ROLE");
        require(monitoring.hasRole(monitorRole, p.socialGameFi), "SocialGameFi missing MONITOR_ROLE");
        require(monitoring.hasRole(monitorRole, p.advancedTokenomics), "AdvancedTokenomics missing MONITOR_ROLE");
        require(monitoring.hasRole(monitorRole, p.aiAnalyticsEngine), "AIAnalyticsEngine missing MONITOR_ROLE");
    }

    function _requireCoreAddresses(CoreWiring memory c) internal pure {
        require(c.gameToken != address(0), "Zero GameToken");
        require(c.gamePass != address(0), "Zero GamePass");
        require(c.prizePool != address(0), "Zero PrizePool");
        require(c.coinFlip != address(0), "Zero CoinFlip");
        require(c.lottery != address(0), "Zero Lottery");
        require(c.pvpBetting != address(0), "Zero PvPBetting");
        require(c.stakingPool != address(0), "Zero StakingPool");
        require(c.nftMarketplace != address(0), "Zero NFTMarketplace");
        require(c.passUpgrade != address(0), "Zero PassUpgrade");
        require(c.referralSystem != address(0), "Zero ReferralSystem");
        require(c.monitoringSystem != address(0), "Zero MonitoringSystem");
    }

    function _requirePhase3Addresses(Phase3Wiring memory p) internal pure {
        require(p.monitoringSystem != address(0), "Zero MonitoringSystem");
        require(p.governanceToken != address(0), "Zero GovernanceToken");
        require(p.gameFiDAO != address(0), "Zero GameFiDAO");
        require(p.tournamentSystem != address(0), "Zero TournamentSystem");
        require(p.advancedTokenomics != address(0), "Zero AdvancedTokenomics");
        require(p.aiAnalyticsEngine != address(0), "Zero AIAnalyticsEngine");
        require(p.socialGameFi != address(0), "Zero SocialGameFi");
    }
}
