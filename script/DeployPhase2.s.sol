// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/console.sol";
import "./DeploymentBase.s.sol";

/**
 * @title DeployPhase2
 * @notice Complete deployment script for Phase 1 & Phase 2 GameFi ecosystem.
 * @dev The broadcasting deployer acts as temporary admin during deployment, wiring, and pool
 *      funding, then transfers remaining GAME tokens to `config.treasury`. Run `HandoffRoles`
 *      afterward to transfer roles/ownership and remove deployer access.
 */
contract DeployPhase2 is DeploymentBase {
    // Phase 1 contracts
    struct Phase1Contracts {
        address gameToken;
        address gamePass;
        address prizePool;
        address coinFlip;
    }

    // Phase 2 contracts
    struct Phase2Contracts {
        address lottery;
        address pvpBetting;
        address stakingPool;
        address nftMarketplace;
        address passUpgrade;
        address referralSystem;
        address monitoringSystem;
    }

    // Complete contract suite
    struct AllContracts {
        Phase1Contracts phase1;
        Phase2Contracts phase2;
    }

    // Deployment configuration (unused contract-default overrides removed)
    struct DeployConfig {
        // Phase 1 config
        string tokenName;
        string tokenSymbol;
        uint256 initialSupply;
        uint256 maxSupply;
        string passName;
        string passSymbol;
        string baseURI;
        uint16 prizePoolFeeBps;
        uint256 coinFlipMinBet;
        uint256 coinFlipMaxBet;

        // Phase 2 config
        uint256 lotteryTicketPrice;
        uint256 minBetAmount;
        uint256 maxBetAmount;

        // VRF configuration
        address vrfCoordinator;
        bytes32 keyHash;
        uint256 subscriptionId;

        // Addresses (deployer acts as temporary admin; admin is printed for handoff)
        address treasury;
        address admin;
    }

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        DeployConfig memory config = getDeployConfig();
        require(config.treasury != address(0), "Invalid treasury");
        require(config.admin != address(0), "Invalid admin");

        console.log("Starting Phase 2 deployment on chain:", block.chainid);
        console.log("Deployer (temporary admin):", deployer);
        console.log("Treasury:", config.treasury);
        console.log("Target admin (for handoff):", config.admin);

        vm.startBroadcast(deployerPrivateKey);

        AllContracts memory contracts = deployCompleteEcosystem(config, deployer);
        configurePhase2Ecosystem(contracts, config, deployer);

        vm.stopBroadcast();

        logPhase2Deployment(contracts);
        logManualSteps(contracts, config, deployer);
        savePhase2Addresses(contracts);
    }

    function getDeployConfig() internal view returns (DeployConfig memory config) {
        if (block.chainid == 80002) { // Polygon Amoy
            config = DeployConfig({
                tokenName: "Game Token",
                tokenSymbol: "GAME",
                initialSupply: 1_000_000e18,
                maxSupply: 10_000_000e18,
                passName: "Game Pass",
                passSymbol: "GPASS",
                baseURI: "https://api.cryptogaming.xyz/metadata/",
                prizePoolFeeBps: 200, // 2%
                coinFlipMinBet: 10e18,
                coinFlipMaxBet: 1000e18,
                lotteryTicketPrice: 50e18, // 50 GAME per ticket
                minBetAmount: 10e18,
                maxBetAmount: 1000e18,
                vrfCoordinator: vm.envAddress("POLYGON_VRF_COORDINATOR"),
                keyHash: vm.envBytes32("POLYGON_KEY_HASH"),
                subscriptionId: vm.envUint("POLYGON_SUBSCRIPTION_ID"),
                treasury: vm.envAddress("TREASURY_ADDRESS"),
                admin: vm.envAddress("ADMIN_ADDRESS")
            });
        } else if (block.chainid == 421614) { // Arbitrum Sepolia
            config = DeployConfig({
                tokenName: "Game Token",
                tokenSymbol: "GAME",
                initialSupply: 1_000_000e18,
                maxSupply: 10_000_000e18,
                passName: "Game Pass",
                passSymbol: "GPASS",
                baseURI: "https://api.cryptogaming.xyz/metadata/",
                prizePoolFeeBps: 200,
                coinFlipMinBet: 10e18,
                coinFlipMaxBet: 1000e18,
                lotteryTicketPrice: 50e18,
                minBetAmount: 10e18,
                maxBetAmount: 1000e18,
                vrfCoordinator: vm.envAddress("ARBITRUM_VRF_COORDINATOR"),
                keyHash: vm.envBytes32("ARBITRUM_KEY_HASH"),
                subscriptionId: vm.envUint("ARBITRUM_SUBSCRIPTION_ID"),
                treasury: vm.envAddress("TREASURY_ADDRESS"),
                admin: vm.envAddress("ADMIN_ADDRESS")
            });
        } else {
            revert("Unsupported chain ID");
        }
    }

    function deployCompleteEcosystem(DeployConfig memory config, address deployer)
        internal
        returns (AllContracts memory contracts)
    {
        require(deployer != address(0), "Invalid deployer");
        require(config.treasury != address(0), "Invalid treasury");
        require(config.admin != address(0), "Invalid admin");

        console.log("=== Deploying Complete GameFi Ecosystem ===");

        contracts.phase1 = deployPhase1Contracts(config, deployer);
        contracts.phase2 = deployPhase2Contracts(config, contracts.phase1, deployer);
    }

    function deployPhase1Contracts(DeployConfig memory config, address deployer)
        internal
        returns (Phase1Contracts memory phase1)
    {
        console.log("--- Deploying Phase 1 Contracts ---");

        // Mint initial supply to deployer temporarily so it can fund pools, then send the rest to treasury.
        console.log("Deploying GameToken...");
        GameToken gameToken = new GameToken(
            config.tokenName,
            config.tokenSymbol,
            config.initialSupply,
            config.maxSupply,
            deployer,
            deployer
        );
        phase1.gameToken = address(gameToken);
        console.log("GameToken deployed at:", phase1.gameToken);

        console.log("Deploying GamePass...");
        GamePass gamePass = new GamePass(
            config.passName,
            config.passSymbol,
            config.baseURI,
            config.treasury,
            deployer
        );
        phase1.gamePass = address(gamePass);
        console.log("GamePass deployed at:", phase1.gamePass);

        console.log("Deploying PrizePool...");
        PrizePool prizePool = new PrizePool(
            phase1.gameToken,
            config.treasury,
            config.prizePoolFeeBps,
            deployer
        );
        phase1.prizePool = address(prizePool);
        console.log("PrizePool deployed at:", phase1.prizePool);

        console.log("Deploying CoinFlip...");
        CoinFlip coinFlip = new CoinFlip(
            config.vrfCoordinator,
            config.subscriptionId,
            config.keyHash,
            phase1.prizePool,
            phase1.gameToken,
            phase1.gamePass,
            config.coinFlipMinBet,
            config.coinFlipMaxBet,
            deployer
        );
        phase1.coinFlip = address(coinFlip);
        console.log("CoinFlip deployed at:", phase1.coinFlip);
    }

    function deployPhase2Contracts(DeployConfig memory config, Phase1Contracts memory phase1, address deployer)
        internal
        returns (Phase2Contracts memory phase2)
    {
        console.log("--- Deploying Phase 2 Contracts ---");

        console.log("Deploying Lottery...");
        Lottery lottery = new Lottery(
            config.vrfCoordinator,
            config.subscriptionId,
            config.keyHash,
            phase1.gameToken,
            phase1.prizePool,
            phase1.gamePass,
            config.treasury,
            config.lotteryTicketPrice,
            deployer
        );
        phase2.lottery = address(lottery);
        console.log("Lottery deployed at:", phase2.lottery);

        console.log("Deploying PvPBetting...");
        PvPBetting pvpBetting = new PvPBetting(
            config.vrfCoordinator,
            config.subscriptionId,
            config.keyHash,
            phase1.gameToken,
            phase1.gamePass,
            config.treasury,
            config.minBetAmount,
            config.maxBetAmount,
            deployer
        );
        phase2.pvpBetting = address(pvpBetting);
        console.log("PvPBetting deployed at:", phase2.pvpBetting);

        console.log("Deploying StakingPool...");
        StakingPool stakingPool = new StakingPool(
            phase1.gameToken,
            phase1.gamePass,
            config.treasury,
            deployer
        );
        phase2.stakingPool = address(stakingPool);
        console.log("StakingPool deployed at:", phase2.stakingPool);

        console.log("Deploying NFTMarketplace...");
        NFTMarketplace nftMarketplace = new NFTMarketplace(
            phase1.gameToken,
            phase1.gamePass,
            config.treasury,
            deployer
        );
        phase2.nftMarketplace = address(nftMarketplace);
        console.log("NFTMarketplace deployed at:", phase2.nftMarketplace);

        console.log("Deploying PassUpgrade...");
        PassUpgrade passUpgrade = new PassUpgrade(
            phase1.gameToken,
            phase1.gamePass,
            phase2.stakingPool,
            config.treasury,
            deployer
        );
        phase2.passUpgrade = address(passUpgrade);
        console.log("PassUpgrade deployed at:", phase2.passUpgrade);

        console.log("Deploying ReferralSystem...");
        ReferralSystem referralSystem = new ReferralSystem(
            phase1.gameToken,
            phase1.gamePass,
            config.treasury,
            deployer
        );
        phase2.referralSystem = address(referralSystem);
        console.log("ReferralSystem deployed at:", phase2.referralSystem);

        console.log("Deploying MonitoringSystem...");
        MonitoringSystem monitoringSystem = new MonitoringSystem(deployer);
        phase2.monitoringSystem = address(monitoringSystem);
        console.log("MonitoringSystem deployed at:", phase2.monitoringSystem);
    }

    function configurePhase2Ecosystem(AllContracts memory contracts, DeployConfig memory config, address deployer)
        internal
    {
        require(deployer != address(0), "Invalid deployer");
        require(config.treasury != address(0), "Invalid treasury");
        require(config.admin != address(0), "Invalid admin");

        console.log("=== Configuring Phase 2 Ecosystem ===");

        CoreWiring memory core = CoreWiring({
            gameToken: contracts.phase1.gameToken,
            gamePass: contracts.phase1.gamePass,
            prizePool: contracts.phase1.prizePool,
            coinFlip: contracts.phase1.coinFlip,
            lottery: contracts.phase2.lottery,
            pvpBetting: contracts.phase2.pvpBetting,
            stakingPool: contracts.phase2.stakingPool,
            nftMarketplace: contracts.phase2.nftMarketplace,
            passUpgrade: contracts.phase2.passUpgrade,
            referralSystem: contracts.phase2.referralSystem,
            monitoringSystem: contracts.phase2.monitoringSystem
        });

        _wireCore(core);

        uint256 initialPoolFunding = config.initialSupply / 5; // 20%
        uint256 stakingRewards = config.initialSupply / 10; // 10%
        console.log("Funding PrizePool with:", initialPoolFunding);
        console.log("Funding StakingPool with rewards:", stakingRewards);
        _fundPools(
            contracts.phase1.gameToken,
            contracts.phase1.prizePool,
            contracts.phase2.stakingPool,
            initialPoolFunding,
            stakingRewards
        );

        // Allow treasury to distribute ongoing staking rewards when separate from deployer
        StakingPool stakingPool = StakingPool(contracts.phase2.stakingPool);
        bytes32 rewardDistributorRole = stakingPool.REWARD_DISTRIBUTOR_ROLE();
        if (config.treasury != deployer && !stakingPool.hasRole(rewardDistributorRole, config.treasury)) {
            stakingPool.grantRole(rewardDistributorRole, config.treasury);
        }

        // Send all remaining GAME tokens from temporary admin deployer to treasury
        GameToken gameToken = GameToken(contracts.phase1.gameToken);
        uint256 remainingTokens = gameToken.balanceOf(deployer);
        if (config.treasury != deployer && remainingTokens > 0) {
            console.log("Transferring remaining GAME to treasury:", remainingTokens);
            require(gameToken.transfer(config.treasury, remainingTokens), "Treasury token transfer failed");
            require(gameToken.balanceOf(deployer) == 0, "Deployer retains GAME tokens");
        }

        // Verify all wiring before enabling public minting last
        GamePass gamePass = GamePass(contracts.phase1.gamePass);
        require(!gamePass.publicMintEnabled(), "Public mint enabled before wiring check");
        _verifyCoreWiring(core, config.treasury);

        console.log("Enabling public minting for GamePass...");
        gamePass.setPublicMintEnabled(true);
        require(gamePass.publicMintEnabled(), "Public minting not enabled");

        console.log("Phase 2 configuration completed!");
    }

    function logPhase2Deployment(AllContracts memory contracts) internal pure {
        console.log("=== Phase 2 Deployment Complete ===");
        console.log("Phase 1 Contracts:");
        console.log("  GameToken:", contracts.phase1.gameToken);
        console.log("  GamePass:", contracts.phase1.gamePass);
        console.log("  PrizePool:", contracts.phase1.prizePool);
        console.log("  CoinFlip:", contracts.phase1.coinFlip);
        console.log("");
        console.log("Phase 2 Contracts:");
        console.log("  Lottery:", contracts.phase2.lottery);
        console.log("  PvPBetting:", contracts.phase2.pvpBetting);
        console.log("  StakingPool:", contracts.phase2.stakingPool);
        console.log("  NFTMarketplace:", contracts.phase2.nftMarketplace);
        console.log("  PassUpgrade:", contracts.phase2.passUpgrade);
        console.log("  ReferralSystem:", contracts.phase2.referralSystem);
        console.log("  MonitoringSystem:", contracts.phase2.monitoringSystem);
        console.log("=====================================");
    }

    function logManualSteps(AllContracts memory contracts, DeployConfig memory config, address deployer)
        internal
        pure
    {
        console.log("=== MANUAL STEPS REQUIRED ===");
        console.log("1. Add VRF v2.5 consumers to subscription:", config.subscriptionId);
        console.log("   - CoinFlip:", contracts.phase1.coinFlip);
        console.log("   - Lottery:", contracts.phase2.lottery);
        console.log("   - PvPBetting:", contracts.phase2.pvpBetting);
        console.log("2. Fund VRF v2.5 subscription with LINK:", config.subscriptionId);
        console.log("3. Run script/HandoffRoles.s.sol:HandoffRoles to remove deployer's temporary admin access:", deployer);
        if (config.admin != deployer) {
            console.log("   Target ADMIN_ADDRESS for handoff:", config.admin);
        }
        console.log("4. Accept VRF ConfirmedOwner ownership (after HandoffRoles calls transferOwnership) on:");
        console.log("   - CoinFlip:", contracts.phase1.coinFlip);
        console.log("   - Lottery:", contracts.phase2.lottery);
        console.log("   - PvPBetting:", contracts.phase2.pvpBetting);
        console.log("5. Approve ReferralSystem from treasury (referral rewards come from treasury allowance):");
        console.log("   - Treasury:", config.treasury);
        console.log("   - Token (GameToken):", contracts.phase1.gameToken);
        console.log("   - Spender (ReferralSystem):", contracts.phase2.referralSystem);
        console.log("   - Call: GameToken.approve(ReferralSystem, <budget>)");
        console.log("=============================");
    }

    function savePhase2Addresses(AllContracts memory contracts) internal {
        string memory chainName = getChainName();
        string memory json = string.concat(
            '{\n',
            '  "chainId": ', vm.toString(block.chainid), ',\n',
            '  "network": "', chainName, '",\n',
            '  "phase": "Phase 2",\n',
            '  "contracts": {\n',
            '    "phase1": {\n',
            '      "GameToken": "', vm.toString(contracts.phase1.gameToken), '",\n',
            '      "GamePass": "', vm.toString(contracts.phase1.gamePass), '",\n',
            '      "PrizePool": "', vm.toString(contracts.phase1.prizePool), '",\n',
            '      "CoinFlip": "', vm.toString(contracts.phase1.coinFlip), '"\n',
            '    },\n',
            '    "phase2": {\n',
            '      "Lottery": "', vm.toString(contracts.phase2.lottery), '",\n',
            '      "PvPBetting": "', vm.toString(contracts.phase2.pvpBetting), '",\n',
            '      "StakingPool": "', vm.toString(contracts.phase2.stakingPool), '",\n',
            '      "NFTMarketplace": "', vm.toString(contracts.phase2.nftMarketplace), '",\n',
            '      "PassUpgrade": "', vm.toString(contracts.phase2.passUpgrade), '",\n',
            '      "ReferralSystem": "', vm.toString(contracts.phase2.referralSystem), '",\n',
            '      "MonitoringSystem": "', vm.toString(contracts.phase2.monitoringSystem), '"\n',
            '    }\n',
            '  },\n',
            '  "deployedAt": ', vm.toString(block.timestamp), '\n',
            '}'
        );

        vm.createDir("deployments", true);
        string memory filename = string.concat("deployments/", chainName, "-phase2.json");
        vm.writeFile(filename, json);
        console.log("Phase 2 deployment addresses saved to:", filename);
    }

    function getChainName() internal view returns (string memory) {
        if (block.chainid == 80002) return "polygon-amoy";
        if (block.chainid == 421614) return "arbitrum-sepolia";
        return "unknown";
    }
}
