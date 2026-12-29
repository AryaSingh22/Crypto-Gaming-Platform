// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "forge-std/console.sol";
import "./DeploymentBase.s.sol";

// Import remaining local-only contracts
import "../src/bridge/CrossChainBridge.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";

contract DeployAllLocal is DeploymentBase {
    VRFCoordinatorV2_5Mock private vrfMock;
    MonitoringSystem private monitoring;
    GameToken private gameToken;
    GamePass private gamePass;
    PrizePool private prizePool;
    CoinFlip private coinFlip;
    Lottery private lottery;
    PvPBetting private pvpBetting;
    StakingPool private stakingPool;
    NFTMarketplace private nftMarketplace;
    PassUpgrade private passUpgrade;
    ReferralSystem private referralSystem;
    AIAnalyticsEngine private aiAnalytics;
    SocialGameFi private socialGameFi;
    AdvancedTokenomics private advancedTokenomics;
    TournamentSystem private tournamentSystem;
    CrossChainBridge private bridge;
    GovernanceToken private govToken;
    GameFiDAO private dao;

    function run() external {
        require(block.chainid == 31337, "Local Anvil only");
        uint256 deployerPrivateKey = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80; // Default Anvil key
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying all GameFi contracts locally with deployer:", deployer);

        vm.startBroadcast(deployerPrivateKey);

        // 1. VRF Mock (created in Step 1 via script/DeployLocalVRF.s.sol so subId matches on-chain state)
        address vrfCoordinatorAddress = vm.envAddress("LOCAL_VRF_COORDINATOR");
        uint256 subscriptionId = vm.envUint("LOCAL_VRF_SUBSCRIPTION_ID");
        vrfMock = VRFCoordinatorV2_5Mock(vrfCoordinatorAddress);
        vrfMock.fundSubscription(subscriptionId, 100 ether);
        bytes32 keyHash = 0x816bedba8a50b294e5cbd47842baf240c2385f2eaf719edbd4f250a137a8c899;

        // 2. Monitoring System
        monitoring = new MonitoringSystem(deployer);

        // 3. Core Tokens & Pools
        gameToken = new GameToken("Game Token", "GAME", 1_000_000e18, 10_000_000e18, deployer, deployer);
        gamePass = new GamePass("Game Pass", "GPASS", "https://api.cryptogaming.xyz/metadata/", deployer, deployer);
        prizePool = new PrizePool(address(gameToken), deployer, 200, deployer);

        // 4. VRF Powered Games
        coinFlip = new CoinFlip(address(vrfMock), subscriptionId, keyHash, address(prizePool), address(gameToken), address(gamePass), 10e18, 1000e18, deployer);
        lottery = new Lottery(address(vrfMock), subscriptionId, keyHash, address(gameToken), address(prizePool), address(gamePass), deployer, 50e18, deployer);
        pvpBetting = new PvPBetting(address(vrfMock), subscriptionId, keyHash, address(gameToken), address(gamePass), deployer, 10e18, 1000e18, deployer);

        // Add VRF consumers
        vrfMock.addConsumer(subscriptionId, address(coinFlip));
        vrfMock.addConsumer(subscriptionId, address(lottery));
        vrfMock.addConsumer(subscriptionId, address(pvpBetting));

        // 5. Staking & Market
        stakingPool = new StakingPool(address(gameToken), address(gamePass), deployer, deployer);
        nftMarketplace = new NFTMarketplace(address(gameToken), address(gamePass), deployer, deployer);
        passUpgrade = new PassUpgrade(address(gameToken), address(gamePass), address(stakingPool), deployer, deployer);
        referralSystem = new ReferralSystem(address(gameToken), address(gamePass), deployer, deployer);

        // 6. Analytics, Social & Tournaments
        aiAnalytics = new AIAnalyticsEngine(address(monitoring));
        socialGameFi = new SocialGameFi(address(gameToken), deployer, address(monitoring));
        advancedTokenomics = new AdvancedTokenomics(address(gameToken), deployer, address(gameToken), address(monitoring));
        tournamentSystem = new TournamentSystem(address(gameToken), deployer, address(monitoring));

        // 7. Bridge & Governance
        bridge = new CrossChainBridge();
        govToken = new GovernanceToken();
        dao = new GameFiDAO(address(govToken), deployer, 1 days, 7 days, 1_000_000e18, 10);

        // === System Configurations ===
        CoreWiring memory core = CoreWiring({
            gameToken: address(gameToken),
            gamePass: address(gamePass),
            prizePool: address(prizePool),
            coinFlip: address(coinFlip),
            lottery: address(lottery),
            pvpBetting: address(pvpBetting),
            stakingPool: address(stakingPool),
            nftMarketplace: address(nftMarketplace),
            passUpgrade: address(passUpgrade),
            referralSystem: address(referralSystem),
            monitoringSystem: address(monitoring)
        });
        Phase3Wiring memory phase3 = Phase3Wiring({
            monitoringSystem: address(monitoring),
            governanceToken: address(govToken),
            gameFiDAO: address(dao),
            tournamentSystem: address(tournamentSystem),
            advancedTokenomics: address(advancedTokenomics),
            aiAnalyticsEngine: address(aiAnalytics),
            socialGameFi: address(socialGameFi)
        });

        _wireCore(core);
        _fundPools(address(gameToken), address(prizePool), address(stakingPool), 200_000e18, 100_000e18);
        _wirePhase3(phase3);

        gameToken.approve(address(referralSystem), 100_000e18);
        // Fund the two selectable test players and an independent lobby account.
        gameToken.transfer(0x70997970C51812dc3A010C7d01b50e0d17dc79C8, 50_000e18);
        gameToken.transfer(0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC, 50_000e18);
        gameToken.transfer(0x90F79bf6EB2c4f870365E785982E1f101E93b906, 50_000e18);

        // Verify all wiring before enabling public minting last.
        _verifyCoreWiring(core, deployer);
        _verifyPhase3Wiring(phase3);
        require(!gamePass.publicMintEnabled(), "Public mint enabled before wiring check");
        gamePass.setPublicMintEnabled(true);
        require(gamePass.publicMintEnabled(), "Public minting not enabled");
        vm.stopBroadcast();

        console.log("=== Deployment Finished. Writing addresses to JSON. ===");

        vm.serializeAddress("addresses", "VRFCoordinatorV2_5Mock", address(vrfMock));
        vm.serializeAddress("addresses", "MonitoringSystem", address(monitoring));
        vm.serializeAddress("addresses", "GameToken", address(gameToken));
        vm.serializeAddress("addresses", "GamePass", address(gamePass));
        vm.serializeAddress("addresses", "PrizePool", address(prizePool));
        vm.serializeAddress("addresses", "CoinFlip", address(coinFlip));
        vm.serializeAddress("addresses", "Lottery", address(lottery));
        vm.serializeAddress("addresses", "PvPBetting", address(pvpBetting));
        vm.serializeAddress("addresses", "StakingPool", address(stakingPool));
        vm.serializeAddress("addresses", "NFTMarketplace", address(nftMarketplace));
        vm.serializeAddress("addresses", "PassUpgrade", address(passUpgrade));
        vm.serializeAddress("addresses", "ReferralSystem", address(referralSystem));
        vm.serializeAddress("addresses", "AIAnalyticsEngine", address(aiAnalytics));
        vm.serializeAddress("addresses", "SocialGameFi", address(socialGameFi));
        vm.serializeAddress("addresses", "AdvancedTokenomics", address(advancedTokenomics));
        vm.serializeAddress("addresses", "TournamentSystem", address(tournamentSystem));
        vm.serializeAddress("addresses", "CrossChainBridge", address(bridge));
        vm.serializeAddress("addresses", "GovernanceToken", address(govToken));
        string memory contracts = vm.serializeAddress("addresses", "GameFiDAO", address(dao));
        string memory json = string.concat('{"chainId":31337,"network":"anvil-local","contracts":', contracts, '}');
        vm.createDir("deployments", true);
        vm.writeFile("frontend/src/config/addresses.json", json);
        vm.writeFile("deployments/anvil-local.json", json);
    }
}
