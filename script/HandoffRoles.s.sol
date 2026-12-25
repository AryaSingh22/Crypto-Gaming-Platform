// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "forge-std/console.sol";
import "@openzeppelin/contracts/access/IAccessControl.sol";

interface IOwnable2StepLike {
    function owner() external view returns (address);
    function transferOwnership(address to) external;
}

/**
 * @title HandoffRoles
 * @notice Post-deploy role handoff script for core (Phases 1-2) and Phase 3 contracts.
 * @dev Grants governance/operational roles to timelock/multisig/guardian FIRST, verifies
 *      DEFAULT_ADMIN_ROLE transfer, then revokes deployer operational roles and renounces
 *      deployer DEFAULT_ADMIN_ROLE. Any contract set to address(0) is skipped so operators
 *      can hand off a partial or full deployment.
 *
 *      Required env vars:
 *        PRIVATE_KEY              Deployer key currently holding admin roles
 *        TIMELOCK_ADDRESS         Timelock / governance executor receiving DEFAULT_ADMIN_ROLE
 *        MULTISIG_ADDRESS         Operations multisig receiving day-to-day admin/ops roles
 *
 *      Optional env vars:
 *        GUARDIAN_ADDRESS         Emergency pause/security multisig (defaults to MULTISIG_ADDRESS)
 *        GRANT_TIMELOCK_DAO_ADMIN Set false for pure GameFiDAO self-governance (default: true)
 *        GAME_TOKEN, GAME_PASS, PRIZE_POOL, COIN_FLIP, LOTTERY, PVP_BETTING,
 *        STAKING_POOL, NFT_MARKETPLACE, PASS_UPGRADE, REFERRAL_SYSTEM, MONITORING_SYSTEM,
 *        GOVERNANCE_TOKEN, GAMEFI_DAO, TOURNAMENT_SYSTEM, ADVANCED_TOKENOMICS,
 *        AI_ANALYTICS_ENGINE, SOCIAL_GAMEFI, CROSS_CHAIN_BRIDGE
 */
contract HandoffRoles is Script {
    bytes32 internal constant DEFAULT_ADMIN_ROLE = 0x00;

    // Core & Phase 1-2 roles
    bytes32 internal constant MINTER_ROLE = keccak256("MINTER_ROLE");
    bytes32 internal constant BURNER_ROLE = keccak256("BURNER_ROLE");
    bytes32 internal constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    bytes32 internal constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    bytes32 internal constant TREASURER_ROLE = keccak256("TREASURER_ROLE");
    bytes32 internal constant GAME_ADMIN_ROLE = keccak256("GAME_ADMIN_ROLE");
    bytes32 internal constant LOTTERY_ADMIN_ROLE = keccak256("LOTTERY_ADMIN_ROLE");
    bytes32 internal constant BETTING_ADMIN_ROLE = keccak256("BETTING_ADMIN_ROLE");
    bytes32 internal constant STAKING_ADMIN_ROLE = keccak256("STAKING_ADMIN_ROLE");
    bytes32 internal constant REWARD_DISTRIBUTOR_ROLE = keccak256("REWARD_DISTRIBUTOR_ROLE");
    bytes32 internal constant MARKETPLACE_ADMIN_ROLE = keccak256("MARKETPLACE_ADMIN_ROLE");
    bytes32 internal constant UPGRADE_ADMIN_ROLE = keccak256("UPGRADE_ADMIN_ROLE");
    bytes32 internal constant REFERRAL_ADMIN_ROLE = keccak256("REFERRAL_ADMIN_ROLE");
    bytes32 internal constant ACTIVITY_RECORDER_ROLE = keccak256("ACTIVITY_RECORDER_ROLE");
    bytes32 internal constant MONITOR_ROLE = keccak256("MONITOR_ROLE");
    bytes32 internal constant SECURITY_ROLE = keccak256("SECURITY_ROLE");

    // Phase 3 roles
    bytes32 internal constant PROPOSER_ROLE = keccak256("PROPOSER_ROLE");
    bytes32 internal constant EXECUTOR_ROLE = keccak256("EXECUTOR_ROLE");
    bytes32 internal constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");
    bytes32 internal constant TOURNAMENT_ADMIN_ROLE = keccak256("TOURNAMENT_ADMIN_ROLE");
    bytes32 internal constant GAME_OPERATOR_ROLE = keccak256("GAME_OPERATOR_ROLE");
    bytes32 internal constant TOKENOMICS_ADMIN_ROLE = keccak256("TOKENOMICS_ADMIN_ROLE");
    bytes32 internal constant FEE_MANAGER_ROLE = keccak256("FEE_MANAGER_ROLE");
    bytes32 internal constant AI_OPERATOR_ROLE = keccak256("AI_OPERATOR_ROLE");
    bytes32 internal constant FRAUD_INVESTIGATOR_ROLE = keccak256("FRAUD_INVESTIGATOR_ROLE");
    bytes32 internal constant ANALYTICS_ADMIN_ROLE = keccak256("ANALYTICS_ADMIN_ROLE");
    bytes32 internal constant SOCIAL_ADMIN_ROLE = keccak256("SOCIAL_ADMIN_ROLE");
    bytes32 internal constant MODERATOR_ROLE = keccak256("MODERATOR_ROLE");
    bytes32 internal constant CONTENT_MODERATOR_ROLE = keccak256("CONTENT_MODERATOR_ROLE");
    bytes32 internal constant VALIDATOR_ROLE = keccak256("VALIDATOR_ROLE");
    bytes32 internal constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    struct HandoffConfig {
        address deployer;
        address timelock;
        address multisig;
        address guardian;
        bool grantTimelockDaoAdmin;
    }

    struct DeploymentAddresses {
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
        address governanceToken;
        address gameFiDAO;
        address tournamentSystem;
        address advancedTokenomics;
        address aiAnalyticsEngine;
        address socialGameFi;
        address crossChainBridge;
    }

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        address timelock = vm.envAddress("TIMELOCK_ADDRESS");
        address multisig = vm.envAddress("MULTISIG_ADDRESS");
        address guardian = vm.envOr("GUARDIAN_ADDRESS", multisig);
        bool grantTimelockDaoAdmin = vm.envOr("GRANT_TIMELOCK_DAO_ADMIN", true);

        HandoffConfig memory cfg = HandoffConfig({
            deployer: deployer,
            timelock: timelock,
            multisig: multisig,
            guardian: guardian,
            grantTimelockDaoAdmin: grantTimelockDaoAdmin
        });

        DeploymentAddresses memory addrs = DeploymentAddresses({
            gameToken: vm.envOr("GAME_TOKEN", address(0)),
            gamePass: vm.envOr("GAME_PASS", address(0)),
            prizePool: vm.envOr("PRIZE_POOL", address(0)),
            coinFlip: vm.envOr("COIN_FLIP", address(0)),
            lottery: vm.envOr("LOTTERY", address(0)),
            pvpBetting: vm.envOr("PVP_BETTING", address(0)),
            stakingPool: vm.envOr("STAKING_POOL", address(0)),
            nftMarketplace: vm.envOr("NFT_MARKETPLACE", address(0)),
            passUpgrade: vm.envOr("PASS_UPGRADE", address(0)),
            referralSystem: vm.envOr("REFERRAL_SYSTEM", address(0)),
            monitoringSystem: vm.envOr("MONITORING_SYSTEM", address(0)),
            governanceToken: vm.envOr("GOVERNANCE_TOKEN", address(0)),
            gameFiDAO: vm.envOr("GAMEFI_DAO", address(0)),
            tournamentSystem: vm.envOr("TOURNAMENT_SYSTEM", address(0)),
            advancedTokenomics: vm.envOr("ADVANCED_TOKENOMICS", address(0)),
            aiAnalyticsEngine: vm.envOr("AI_ANALYTICS_ENGINE", address(0)),
            socialGameFi: vm.envOr("SOCIAL_GAMEFI", address(0)),
            crossChainBridge: vm.envOr("CROSS_CHAIN_BRIDGE", address(0))
        });

        console.log("=== Starting Post-Deploy Role Handoff ===");
        console.log("Deployer:", deployer);
        console.log("Timelock:", timelock);
        console.log("Multisig:", multisig);
        console.log("Guardian:", guardian);
        console.log("Grant timelock DEFAULT_ADMIN_ROLE on GameFiDAO:", grantTimelockDaoAdmin);

        vm.startBroadcast(deployerPrivateKey);
        handoff(cfg, addrs);
        vm.stopBroadcast();

        console.log("=== Role Handoff Broadcast Complete ===");
        console.log("ACTION REQUIRED: Verify pending VRF ConfirmedOwner.acceptOwnership() calls by timelock.");
        console.log("ACTION REQUIRED: Verify >= minReleaseValidators independent hardware/KMS keys hold VALIDATOR_ROLE on CrossChainBridge.");
    }

    /**
     * @notice Executes role grants and deployer revocations across all configured contracts.
     * @dev Caller must broadcast or prank as `cfg.deployer`.
     */
    function handoff(HandoffConfig memory cfg, DeploymentAddresses memory addrs) public {
        require(cfg.deployer != address(0), "Invalid deployer");
        require(cfg.timelock != address(0), "Invalid timelock");
        require(cfg.multisig != address(0), "Invalid multisig");
        require(cfg.guardian != address(0), "Invalid guardian");
        require(cfg.timelock != cfg.deployer, "Timelock must differ from deployer");
        require(cfg.multisig != cfg.deployer, "Multisig must differ from deployer");
        require(cfg.guardian != cfg.deployer, "Guardian must differ from deployer");

        _handoffCore(cfg, addrs);
        _handoffPhase3(cfg, addrs);
    }

    function _handoffCore(HandoffConfig memory cfg, DeploymentAddresses memory addrs) internal {
        // GameToken: minting & default admin -> timelock; emergency pause -> guardian
        if (_canAdmin(addrs.gameToken, cfg.deployer)) {
            _grantAndRevoke(addrs.gameToken, MINTER_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.gameToken, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _transferDefaultAdmin(addrs.gameToken, cfg.timelock, cfg.deployer);
            console.log("Handed off GameToken:", addrs.gameToken);
        }

        // GamePass: minting & default admin -> timelock; pause -> guardian; UPGRADER_ROLE stays on PassUpgrade
        if (_canAdmin(addrs.gamePass, cfg.deployer)) {
            _grantAndRevoke(addrs.gamePass, MINTER_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.gamePass, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _revokeIfHeld(addrs.gamePass, UPGRADER_ROLE, cfg.deployer);
            _transferDefaultAdmin(addrs.gamePass, cfg.timelock, cfg.deployer);
            console.log("Handed off GamePass:", addrs.gamePass);
        }

        // PrizePool: treasury ops & default admin -> timelock; pause -> guardian
        if (_canAdmin(addrs.prizePool, cfg.deployer)) {
            _grantAndRevoke(addrs.prizePool, TREASURER_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.prizePool, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _transferDefaultAdmin(addrs.prizePool, cfg.timelock, cfg.deployer);
            console.log("Handed off PrizePool:", addrs.prizePool);
        }

        // VRF games: admin -> timelock; pause -> guardian; transfer VRF ConfirmedOwner if held by deployer
        _handoffVrfGame(addrs.coinFlip, GAME_ADMIN_ROLE, cfg, "CoinFlip");
        _handoffVrfGame(addrs.lottery, LOTTERY_ADMIN_ROLE, cfg, "Lottery");
        _handoffVrfGame(addrs.pvpBetting, BETTING_ADMIN_ROLE, cfg, "PvPBetting");

        // StakingPool: config/admin -> timelock; reward distribution -> multisig; pause -> guardian
        if (_canAdmin(addrs.stakingPool, cfg.deployer)) {
            _grantAndRevoke(addrs.stakingPool, STAKING_ADMIN_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.stakingPool, REWARD_DISTRIBUTOR_ROLE, cfg.multisig, cfg.deployer);
            _grantAndRevoke(addrs.stakingPool, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _transferDefaultAdmin(addrs.stakingPool, cfg.timelock, cfg.deployer);
            console.log("Handed off StakingPool:", addrs.stakingPool);
        }

        // NFTMarketplace
        if (_canAdmin(addrs.nftMarketplace, cfg.deployer)) {
            _grantAndRevoke(addrs.nftMarketplace, MARKETPLACE_ADMIN_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.nftMarketplace, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _transferDefaultAdmin(addrs.nftMarketplace, cfg.timelock, cfg.deployer);
            console.log("Handed off NFTMarketplace:", addrs.nftMarketplace);
        }

        // PassUpgrade
        if (_canAdmin(addrs.passUpgrade, cfg.deployer)) {
            _grantAndRevoke(addrs.passUpgrade, UPGRADE_ADMIN_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.passUpgrade, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _transferDefaultAdmin(addrs.passUpgrade, cfg.timelock, cfg.deployer);
            console.log("Handed off PassUpgrade:", addrs.passUpgrade);
        }

        // ReferralSystem: ACTIVITY_RECORDER_ROLE remains on game contracts
        if (_canAdmin(addrs.referralSystem, cfg.deployer)) {
            _grantAndRevoke(addrs.referralSystem, REFERRAL_ADMIN_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.referralSystem, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _revokeIfHeld(addrs.referralSystem, ACTIVITY_RECORDER_ROLE, cfg.deployer);
            _transferDefaultAdmin(addrs.referralSystem, cfg.timelock, cfg.deployer);
            console.log("Handed off ReferralSystem:", addrs.referralSystem);
        }

        // MonitoringSystem: MONITOR_ROLE remains on protocol contracts
        if (_canAdmin(addrs.monitoringSystem, cfg.deployer)) {
            _grantAndRevoke(addrs.monitoringSystem, MONITOR_ROLE, cfg.multisig, cfg.deployer);
            _grantAndRevoke(addrs.monitoringSystem, SECURITY_ROLE, cfg.guardian, cfg.deployer);
            _grantAndRevoke(addrs.monitoringSystem, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _transferDefaultAdmin(addrs.monitoringSystem, cfg.timelock, cfg.deployer);
            console.log("Handed off MonitoringSystem:", addrs.monitoringSystem);
        }
    }

    function _handoffPhase3(HandoffConfig memory cfg, DeploymentAddresses memory addrs) internal {
        // GovernanceToken: MINTER_ROLE must be held by GameFiDAO (not deployer)
        if (_canAdmin(addrs.governanceToken, cfg.deployer)) {
            if (addrs.gameFiDAO != address(0)) {
                _grantIfMissing(addrs.governanceToken, MINTER_ROLE, addrs.gameFiDAO);
            } else {
                console.log("WARNING: GAMEFI_DAO not set; verify GovernanceToken.MINTER_ROLE holder manually.");
            }
            _revokeIfHeld(addrs.governanceToken, MINTER_ROLE, cfg.deployer);
            _revokeIfHeld(addrs.governanceToken, BURNER_ROLE, cfg.deployer);
            _transferDefaultAdmin(addrs.governanceToken, cfg.timelock, cfg.deployer);
            console.log("Handed off GovernanceToken:", addrs.governanceToken);
        }

        // GameFiDAO: address(this) already holds DEFAULT_ADMIN_ROLE for passed proposals.
        // Optionally grant break-glass DEFAULT_ADMIN_ROLE to timelock, then remove all deployer roles.
        if (_canAdmin(addrs.gameFiDAO, cfg.deployer)) {
            IAccessControl dao = IAccessControl(addrs.gameFiDAO);
            require(
                dao.hasRole(DEFAULT_ADMIN_ROLE, addrs.gameFiDAO) || cfg.grantTimelockDaoAdmin,
                "DAO must retain an admin"
            );
            _grantAndRevoke(addrs.gameFiDAO, GUARDIAN_ROLE, cfg.guardian, cfg.deployer);
            _revokeIfHeld(addrs.gameFiDAO, PROPOSER_ROLE, cfg.deployer);
            _revokeIfHeld(addrs.gameFiDAO, EXECUTOR_ROLE, cfg.deployer);
            if (cfg.grantTimelockDaoAdmin) {
                _transferDefaultAdmin(addrs.gameFiDAO, cfg.timelock, cfg.deployer);
            } else {
                dao.renounceRole(DEFAULT_ADMIN_ROLE, cfg.deployer);
            }
            console.log("Handed off GameFiDAO:", addrs.gameFiDAO);
        }

        // TournamentSystem
        if (_canAdmin(addrs.tournamentSystem, cfg.deployer)) {
            _grantAndRevoke(addrs.tournamentSystem, TOURNAMENT_ADMIN_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.tournamentSystem, GAME_OPERATOR_ROLE, cfg.multisig, cfg.deployer);
            _transferDefaultAdmin(addrs.tournamentSystem, cfg.timelock, cfg.deployer);
            console.log("Handed off TournamentSystem:", addrs.tournamentSystem);
        }

        // AdvancedTokenomics: GameFiDAO retains TOKENOMICS_ADMIN_ROLE; TournamentSystem retains FEE_MANAGER_ROLE
        if (_canAdmin(addrs.advancedTokenomics, cfg.deployer)) {
            if (addrs.gameFiDAO != address(0)) {
                _grantIfMissing(addrs.advancedTokenomics, TOKENOMICS_ADMIN_ROLE, addrs.gameFiDAO);
            }
            _grantAndRevoke(addrs.advancedTokenomics, TOKENOMICS_ADMIN_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.advancedTokenomics, FEE_MANAGER_ROLE, cfg.multisig, cfg.deployer);
            _transferDefaultAdmin(addrs.advancedTokenomics, cfg.timelock, cfg.deployer);
            console.log("Handed off AdvancedTokenomics:", addrs.advancedTokenomics);
        }

        // AIAnalyticsEngine: protocol contracts retain AI_OPERATOR_ROLE
        if (_canAdmin(addrs.aiAnalyticsEngine, cfg.deployer)) {
            _grantAndRevoke(addrs.aiAnalyticsEngine, ANALYTICS_ADMIN_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.aiAnalyticsEngine, FRAUD_INVESTIGATOR_ROLE, cfg.multisig, cfg.deployer);
            _grantAndRevoke(addrs.aiAnalyticsEngine, AI_OPERATOR_ROLE, cfg.multisig, cfg.deployer);
            _transferDefaultAdmin(addrs.aiAnalyticsEngine, cfg.timelock, cfg.deployer);
            console.log("Handed off AIAnalyticsEngine:", addrs.aiAnalyticsEngine);
        }

        // SocialGameFi
        if (_canAdmin(addrs.socialGameFi, cfg.deployer)) {
            _grantAndRevoke(addrs.socialGameFi, SOCIAL_ADMIN_ROLE, cfg.timelock, cfg.deployer);
            _grantAndRevoke(addrs.socialGameFi, MODERATOR_ROLE, cfg.multisig, cfg.deployer);
            _grantAndRevoke(addrs.socialGameFi, CONTENT_MODERATOR_ROLE, cfg.multisig, cfg.deployer);
            _transferDefaultAdmin(addrs.socialGameFi, cfg.timelock, cfg.deployer);
            console.log("Handed off SocialGameFi:", addrs.socialGameFi);
        }

        // CrossChainBridge: operator (pause/unpause) -> guardian; default admin -> timelock;
        // deployer VALIDATOR_ROLE revoked (ensure >= minReleaseValidators independent validators exist first).
        if (_canAdmin(addrs.crossChainBridge, cfg.deployer)) {
            _grantAndRevoke(addrs.crossChainBridge, OPERATOR_ROLE, cfg.guardian, cfg.deployer);
            _revokeIfHeld(addrs.crossChainBridge, VALIDATOR_ROLE, cfg.deployer);
            _transferDefaultAdmin(addrs.crossChainBridge, cfg.timelock, cfg.deployer);
            console.log("Handed off CrossChainBridge:", addrs.crossChainBridge);
            console.log("WARNING: Deployer VALIDATOR_ROLE revoked; confirm >= minReleaseValidators active validators.");
        }
    }

    function _handoffVrfGame(
        address target,
        bytes32 adminRole,
        HandoffConfig memory cfg,
        string memory name
    ) internal {
        if (target == address(0)) return;

        if (_canAdmin(target, cfg.deployer)) {
            _grantAndRevoke(target, adminRole, cfg.timelock, cfg.deployer);
            _grantAndRevoke(target, PAUSER_ROLE, cfg.guardian, cfg.deployer);
            _transferDefaultAdmin(target, cfg.timelock, cfg.deployer);
            console.log("Handed off RBAC for:", name, target);
        }

        IOwnable2StepLike ownable = IOwnable2StepLike(target);
        if (ownable.owner() == cfg.deployer) {
            ownable.transferOwnership(cfg.timelock);
            console.log("Initiated VRF ConfirmedOwner transfer (call acceptOwnership as timelock):", name, target);
        }
    }

    function _canAdmin(address target, address deployer) internal view returns (bool) {
        if (target == address(0)) return false;
        return IAccessControl(target).hasRole(DEFAULT_ADMIN_ROLE, deployer);
    }

    function _grantIfMissing(address target, bytes32 role, address account) internal {
        IAccessControl ac = IAccessControl(target);
        if (!ac.hasRole(role, account)) {
            ac.grantRole(role, account);
        }
    }

    function _revokeIfHeld(address target, bytes32 role, address account) internal {
        IAccessControl ac = IAccessControl(target);
        if (ac.hasRole(role, account)) {
            ac.revokeRole(role, account);
        }
    }

    function _grantAndRevoke(address target, bytes32 role, address to, address from) internal {
        _grantIfMissing(target, role, to);
        if (to != from) {
            _revokeIfHeld(target, role, from);
        }
    }

    function _transferDefaultAdmin(address target, address to, address from) internal {
        IAccessControl ac = IAccessControl(target);
        _grantIfMissing(target, DEFAULT_ADMIN_ROLE, to);
        require(ac.hasRole(DEFAULT_ADMIN_ROLE, to), "Target DEFAULT_ADMIN_ROLE grant failed");
        if (ac.hasRole(DEFAULT_ADMIN_ROLE, from)) {
            ac.renounceRole(DEFAULT_ADMIN_ROLE, from);
        }
    }
}
