import * as assert from 'assert';
import { getContracts, publicClient, deployerAccount } from './client.js';

async function runSanityTests() {
  console.log('🚀 Starting E2E Sanity Tests...');

  try {
    // 1. Connect to Anvil and check block number
    const blockNumber = await publicClient.getBlockNumber();
    console.log(`✅ Connected to local Anvil node. Current block number: ${blockNumber}`);

    const chainId = await publicClient.getChainId();
    console.log(`✅ Chain ID: ${chainId}`);
    assert.strictEqual(chainId, 31337, 'Chain ID should be 31337 (Anvil)');

    // Load contracts
    const contracts = getContracts();
    const deployerAddress = deployerAccount.address;

    // 2. Query GameToken info
    console.log('Querying GameToken...');
    const tokenName = await contracts.gameToken.read.name();
    const tokenSymbol = await contracts.gameToken.read.symbol();
    const totalSupply = await contracts.gameToken.read.totalSupply();
    const balance = await contracts.gameToken.read.balanceOf([deployerAddress]);

    console.log(`   - Name: ${tokenName}`);
    console.log(`   - Symbol: ${tokenSymbol}`);
    console.log(`   - Total Supply: ${totalSupply.toString()} (decimals: 18)`);
    console.log(`   - Deployer Balance: ${balance.toString()}`);

    assert.strictEqual(tokenName, 'Game Token', 'GameToken name mismatch');
    assert.strictEqual(tokenSymbol, 'GAME', 'GameToken symbol mismatch');
    assert.ok(totalSupply >= 1000000n * 10n**18n, 'Total supply should be at least 1,000,000 GAME');

    // 3. Query GamePass info
    console.log('Querying GamePass...');
    const passName = await contracts.gamePass.read.name();
    const passSymbol = await contracts.gamePass.read.symbol();
    const publicMintEnabled = await contracts.gamePass.read.publicMintEnabled();

    console.log(`   - Name: ${passName}`);
    console.log(`   - Symbol: ${passSymbol}`);
    console.log(`   - Public Mint Enabled: ${publicMintEnabled}`);

    assert.strictEqual(passName, 'Game Pass', 'GamePass name mismatch');
    assert.strictEqual(passSymbol, 'GPASS', 'GamePass symbol mismatch');
    assert.strictEqual(publicMintEnabled, true, 'Public minting should be enabled');

    // 4. Perform basic read operations on other contracts
    console.log('Performing basic reads on other contracts...');

    // PrizePool
    const adminRole = await contracts.prizePool.read.DEFAULT_ADMIN_ROLE();
    const isDeployerAdmin = await contracts.prizePool.read.hasRole([adminRole, deployerAddress]);
    console.log(`   - PrizePool Deployer has DEFAULT_ADMIN_ROLE: ${isDeployerAdmin}`);
    assert.strictEqual(isDeployerAdmin, true, 'Deployer should have DEFAULT_ADMIN_ROLE on PrizePool');

    // CoinFlip
    const coinFlipMinBet = await contracts.coinFlip.read.getMinBet();
    console.log(`   - CoinFlip Min Bet: ${coinFlipMinBet.toString()}`);
    assert.strictEqual(coinFlipMinBet, 10n * 10n**18n, 'CoinFlip min bet should be 10 GAME');

    // Lottery
    const lotteryTicketPrice = await contracts.lottery.read.ticketPrice();
    console.log(`   - Lottery Ticket Price: ${lotteryTicketPrice.toString()}`);
    assert.strictEqual(lotteryTicketPrice, 50n * 10n**18n, 'Lottery ticket price should be 50 GAME');

    // PvPBetting
    const pvpMinBet = await contracts.pvpBetting.read.getMinBet();
    console.log(`   - PvPBetting Min Bet: ${pvpMinBet.toString()}`);
    assert.strictEqual(pvpMinBet, 10n * 10n**18n, 'PvPBetting min bet should be 10 GAME');

    // StakingPool
    const stakingToken = await contracts.stakingPool.read.gameToken();
    console.log(`   - StakingPool GameToken: ${stakingToken}`);
    assert.strictEqual(stakingToken.toLowerCase(), contracts.gameToken.address.toLowerCase(), 'StakingPool gameToken mismatch');

    // NFTMarketplace
    const marketplaceFeeToken = await contracts.nftMarketplace.read.gameToken();
    console.log(`   - NFTMarketplace Fee Token: ${marketplaceFeeToken}`);
    assert.strictEqual(marketplaceFeeToken.toLowerCase(), contracts.gameToken.address.toLowerCase(), 'NFTMarketplace feeToken mismatch');

    // PassUpgrade
    const passUpgradeToken = await contracts.passUpgrade.read.gameToken();
    console.log(`   - PassUpgrade GameToken: ${passUpgradeToken}`);
    assert.strictEqual(passUpgradeToken.toLowerCase(), contracts.gameToken.address.toLowerCase(), 'PassUpgrade gameToken mismatch');

    // ReferralSystem
    const referralToken = await contracts.referralSystem.read.gameToken();
    console.log(`   - ReferralSystem GameToken: ${referralToken}`);
    assert.strictEqual(referralToken.toLowerCase(), contracts.gameToken.address.toLowerCase(), 'ReferralSystem gameToken mismatch');

    // MonitoringSystem
    const monitoringPaused = await contracts.monitoringSystem.read.paused();
    console.log(`   - MonitoringSystem Paused: ${monitoringPaused}`);
    assert.strictEqual(monitoringPaused, false, 'MonitoringSystem should not be paused');

    console.log('\n🎉 ALL SANITY E2E TESTS PASSED SUCCESSFULLY! 🎉');
  } catch (error) {
    console.error('\n❌ E2E SANITY TEST FAILED:', error);
    process.exit(1);
  }
}

runSanityTests();
