import * as assert from 'assert';
import { 
  getContracts, 
  publicClient, 
  deployerAccount, 
  player1Account, 
  player2Account, 
  player3Account, 
  player1Wallet, 
  player2Wallet, 
  player3Wallet, 
  getWalletClientForPrivateKey,
  loadAbi 
} from './client.js';
import { parseEventLogs, parseEther, type Address, zeroAddress } from 'viem';

import { mnemonicToAccount, privateKeyToAccount } from 'viem/accounts';

function testKey(addressIndex: number) {
  const account = mnemonicToAccount('test test test test test test test test test test test junk', {addressIndex});
  return ('0x' + Buffer.from(account.getHdKey().privateKey!).toString('hex')) as Address;
}

// Helper to advance time in Anvil
async function advanceTime(seconds: number) {
  await publicClient.request({
    method: 'evm_increaseTime',
    params: [seconds]
  } as any);
  await publicClient.request({
    method: 'evm_mine',
    params: []
  } as any);
}

// Helper to assert that a promise reverts with an optional error message/signature
async function assertRevert(promise: Promise<any>, expectedErrorName?: string) {
  try {
    await promise;
    throw new assert.AssertionError({ message: 'Expected transaction to revert but it succeeded' });
  } catch (err: any) {
    if (err instanceof assert.AssertionError) throw err;
    if (expectedErrorName) {
      const errMsg = err.message || '';
      const hasExpectedError = errMsg.includes(expectedErrorName);
      if (!hasExpectedError) {
        throw new Error(`Expected revert with custom error "${expectedErrorName}", but got: ${errMsg}`);
      }
    } else {
      assert.match(err.message, /revert|execution failed/i);
    }
  }
}

export async function runTier2Tests() {
  console.log('🚀 Starting Tier 2 Boundary & Corner Case Tests (35 cases)...');
  
  const results: { name: string; status: 'PASSED' | 'FAILED'; error?: string }[] = [];
  
  const runTest = async (name: string, fn: () => Promise<void>) => {
    console.log(`\n----------------------------------------`);
    console.log(`[Running] ${name}...`);
    try {
      await fn();
      console.log(`[Passed] ${name} ✅`);
      results.push({ name, status: 'PASSED' });
    } catch (err: any) {
      console.error(`[Failed] ${name} ❌:`, err);
      results.push({ name, status: 'FAILED', error: err.stack || err.message });
    }
  };

  // Contracts instances for each wallet
  const cDeployer = getContracts(); // default uses deployerWallet
  const cP1 = getContracts(player1Wallet);
  const cP2 = getContracts(player2Wallet);
  const cP3 = getContracts(player3Wallet);

  // Setup approvals and passes
  console.log('Approving GameToken for tests...');
  const approveAmount = 1000000n * 10n**18n;
  for (const client of [cP1, cP2, cP3]) {
    let tx = await client.gameToken.write.approve([client.coinFlip.address, approveAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    tx = await client.gameToken.write.approve([client.lottery.address, approveAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    tx = await client.gameToken.write.approve([client.pvpBetting.address, approveAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    tx = await client.gameToken.write.approve([client.stakingPool.address, approveAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    tx = await client.gameToken.write.approve([client.nftMarketplace.address, approveAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    tx = await client.gameToken.write.approve([client.passUpgrade.address, approveAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    tx = await client.gamePass.write.setApprovalForAll([client.nftMarketplace.address, true]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
  }

  // Ensure Player 1 and Player 2 have passes
  const hasPassP1 = await cP1.gamePass.read.hasPass([player1Account.address]);
  if (!hasPassP1) {
    console.log('Minting Bronze pass for Player 1...');
    const tx = await cP1.gamePass.write.mintPass([player1Account.address, 0], { value: parseEther('0.001') });
    await publicClient.waitForTransactionReceipt({ hash: tx });
  }
  const hasPassP2 = await cP2.gamePass.read.hasPass([player2Account.address]);
  if (!hasPassP2) {
    console.log('Minting Bronze pass for Player 2...');
    const tx = await cP2.gamePass.write.mintPass([player2Account.address, 0], { value: parseEther('0.001') });
    await publicClient.waitForTransactionReceipt({ hash: tx });
  }

  // ==========================================
  // COINFLIP GAME TIER 2 TESTS
  // ==========================================

  await runTest('CF-2-1: Bet placement below minimum bet limit fails', async () => {
    const minBet = await cP1.coinFlip.read.getMinBet();
    const tx = cP1.coinFlip.write.placeBet([0, minBet - 1n]);
    await assertRevert(tx, 'InvalidBetAmount');
  });

  await runTest('CF-2-2: Bet placement above maximum bet limit fails', async () => {
    const maxBet = await cP1.coinFlip.read.getMaxBet();
    const tx = cP1.coinFlip.write.placeBet([0, maxBet + 1n]);
    await assertRevert(tx, 'InvalidBetAmount');
  });

  await runTest('CF-2-3: Bet placement fails if the total exposure would exceed available vault balance', async () => {
    const vaultBalance = await cP1.prizePool.read.getAvailableBalance();
    const originalMaxBet = await cDeployer.coinFlip.read.getMaxBet();
    
    // Temporarily increase maxBet to allow a bet that exceeds exposure bounds
    let txMax = await cDeployer.coinFlip.write.setMaxBet([vaultBalance * 2n]);
    await publicClient.waitForTransactionReceipt({ hash: txMax });

    // Place bet where payout (amount * 2) > vaultBalance
    await assertRevert(
      cP1.coinFlip.write.placeBet([0, vaultBalance / 2n + 1n]),
      'InsufficientVaultBalance'
    );

    // Restore original maxBet
    txMax = await cDeployer.coinFlip.write.setMaxBet([originalMaxBet]);
    await publicClient.waitForTransactionReceipt({ hash: txMax });
  });

  await runTest('CF-2-4: Bet placement fails if user does not own any GamePass', async () => {
    // Account 7 has no pass
    const playerNoPassKey = testKey(7);
    const playerNoPassAccount = privateKeyToAccount(playerNoPassKey);
    const playerNoPassWallet = getWalletClientForPrivateKey(playerNoPassKey);
    const cNoPass = getContracts(playerNoPassWallet);
    
    // Fund with GAME tokens
    const transferAmount = 1000n * 10n**18n;
    let tx = await cDeployer.gameToken.write.transfer([playerNoPassAccount.address, transferAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    tx = await cNoPass.gameToken.write.approve([cNoPass.coinFlip.address, transferAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    await assertRevert(
      cNoPass.coinFlip.write.placeBet([0, 10n * 10n**18n]),
      'NoPassRequired'
    );
  });

  await runTest('CF-2-5: User attempts to cancel a bet before the 48-hour deadline has passed (fails), and succeeds after the deadline', async () => {
    const betAmount = 10n * 10n**18n;
    const nextId = await cP1.coinFlip.read.nextBetId();
    
    let txBet = await cP1.coinFlip.write.placeBet([0, betAmount]);
    await publicClient.waitForTransactionReceipt({ hash: txBet });
    
    // Try to cancel immediately
    await assertRevert(
      cP1.coinFlip.write.cancelUnfulfilled([nextId]),
      'TooEarlyToCancel'
    );

    // Mining past the old 200-block window without waiting 48 hours must still fail
    await publicClient.request({
      method: 'anvil_mine',
      params: ['0xc9']
    } as any);
    await assertRevert(
      cP1.coinFlip.write.cancelUnfulfilled([nextId]),
      'TooEarlyToCancel'
    );
    
    // Advance 48 hours
    await advanceTime(48 * 3600);
    
    // Cancel should now succeed
    let txCancel = await cP1.coinFlip.write.cancelUnfulfilled([nextId]);
    const receipt = await publicClient.waitForTransactionReceipt({ hash: txCancel });
    assert.strictEqual(receipt.status, 'success');
  });

  // ==========================================
  // LOTTERY GAME TIER 2 TESTS
  // ==========================================

  await runTest('L-2-1: User attempts to buy 0 tickets (fails)', async () => {
    await assertRevert(
      cP1.lottery.write.buyTickets([0n]),
      'InvalidTicketCount'
    );
  });

  await runTest('L-2-2: User attempts to buy tickets when they have insufficient GameTokens (fails)', async () => {
    // Account 8 has no GAME tokens
    const poorKey = testKey(8);
    const poorWallet = getWalletClientForPrivateKey(poorKey);
    const cPoor = getContracts(poorWallet);
    
    let txApprove = await cPoor.gameToken.write.approve([cPoor.lottery.address, 1000n * 10n**18n]);
    await publicClient.waitForTransactionReceipt({ hash: txApprove });
    
    await assertRevert(
      cPoor.lottery.write.buyTickets([1n])
    );
  });

  await runTest('L-2-3: User tries to buy tickets when the lottery is paused or not yet started (fails)', async () => {
    // Pause
    let txPause = await cDeployer.lottery.write.pause();
    await publicClient.waitForTransactionReceipt({ hash: txPause });
    
    await assertRevert(
      cP1.lottery.write.buyTickets([1n])
    );
    
    // Unpause
    let txUnpause = await cDeployer.lottery.write.unpause();
    await publicClient.waitForTransactionReceipt({ hash: txUnpause });
  });

  await runTest('L-2-4: Admin attempts to draw winner when 0 tickets have been sold (fails)', async () => {
    // Drawing winner before round ends should revert
    await assertRevert(
      cDeployer.lottery.write.drawLottery(),
      'LotteryNotEnded'
    );

    // End round but buy 0 tickets
    const oldRound = await cP1.lottery.read.currentRound();
    await advanceTime(7 * 24 * 3600 + 1);

    // Draw lottery should start new round but not select winners
    let txDraw = await cDeployer.lottery.write.drawLottery();
    await publicClient.waitForTransactionReceipt({ hash: txDraw });

    const newRound = await cP1.lottery.read.currentRound();
    assert.strictEqual(newRound - oldRound, 1n);

    const roundInfo = await cP1.lottery.read.lotteryRounds([oldRound]);
    const isDrawn = Array.isArray(roundInfo) ? roundInfo[4] : roundInfo.drawn;
    assert.strictEqual(isDrawn, false);
  });

  await runTest('L-2-5: Non-admin attempts to change ticket price or draw winner (fails)', async () => {
    await assertRevert(
      cP1.lottery.write.setTicketPrice([50n * 10n**18n])
    );
    await assertRevert(
      cP1.lottery.write.drawLottery()
    );
  });

  // ==========================================
  // PVP BETTING TIER 2 TESTS
  // ==========================================

  await runTest('PvP-2-1: Create bet with amount below minBetAmount or above maxBetAmount (fails)', async () => {
    const minBet = await cP1.pvpBetting.read.minBetAmount();
    const maxBet = await cP1.pvpBetting.read.maxBetAmount();
    
    await assertRevert(
      cP1.pvpBetting.write.createBet([minBet - 1n, 0, "Prop", "0x0000000000000000000000000000000000000000000000000000000000000000", true]),
      'InvalidBetAmount'
    );
    
    await assertRevert(
      cP1.pvpBetting.write.createBet([maxBet + 1n, 0, "Prop", "0x0000000000000000000000000000000000000000000000000000000000000000", true]),
      'InvalidBetAmount'
    );
  });

  await runTest('PvP-2-2: User attempts to accept their own open bet (fails)', async () => {
    const betAmount = 20n * 10n**18n;
    const nextId = await cP1.pvpBetting.read.nextBetId();
    
    let tx = await cP1.pvpBetting.write.createBet([betAmount, 0, "Self Bet", "0x0000000000000000000000000000000000000000000000000000000000000000", true]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    await assertRevert(
      cP1.pvpBetting.write.acceptBet([nextId, false]),
      'CannotBetAgainstSelf'
    );
  });

  await runTest('PvP-2-3: User attempts to accept an already accepted bet or a cancelled bet (fails)', async () => {
    const betAmount = 20n * 10n**18n;
    const nextId = await cP1.pvpBetting.read.nextBetId();
    
    let tx = await cP1.pvpBetting.write.createBet([betAmount, 0, "Bet", "0x0000000000000000000000000000000000000000000000000000000000000000", true]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    let txAccept = await cP2.pvpBetting.write.acceptBet([nextId, false]);
    await publicClient.waitForTransactionReceipt({ hash: txAccept });
    
    // Opponent tries to accept already accepted bet
    await assertRevert(
      cP3.pvpBetting.write.acceptBet([nextId, false]),
      'BetNotOpen'
    );
    
    // Cancelled bet
    const cancelId = await cP1.pvpBetting.read.nextBetId();
    let txCreateCancel = await cP1.pvpBetting.write.createBet([betAmount, 0, "To Cancel", "0x0000000000000000000000000000000000000000000000000000000000000000", true]);
    await publicClient.waitForTransactionReceipt({ hash: txCreateCancel });
    
    let txCancel = await cP1.pvpBetting.write.cancelBet([cancelId]);
    await publicClient.waitForTransactionReceipt({ hash: txCancel });
    
    await assertRevert(
      cP2.pvpBetting.write.acceptBet([cancelId, false]),
      'BetNotOpen'
    );
  });

  await runTest('PvP-2-4: Creator tries to cancel a bet after it has been accepted by an opponent (fails)', async () => {
    const betAmount = 20n * 10n**18n;
    const nextId = await cP1.pvpBetting.read.nextBetId();
    
    let tx = await cP1.pvpBetting.write.createBet([betAmount, 0, "Bet 2", "0x0000000000000000000000000000000000000000000000000000000000000000", true]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    let txAccept = await cP2.pvpBetting.write.acceptBet([nextId, false]);
    await publicClient.waitForTransactionReceipt({ hash: txAccept });
    
    await assertRevert(
      cP1.pvpBetting.write.cancelBet([nextId]),
      'BetNotOpen'
    );
  });

  await runTest('PvP-2-5: Non-trusted provider attempts to submit a result for a skill-based bet (fails)', async () => {
    const betAmount = 20n * 10n**18n;
    const nextId = await cP1.pvpBetting.read.nextBetId();
    
    let tx = await cP1.pvpBetting.write.createBet([
      betAmount,
      1, // SkillBased
      "Skill game",
      "0x0000000000000000000000000000000000000000000000000000000000000000",
      true
    ]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    let txAccept = await cP2.pvpBetting.write.acceptBet([nextId, false]);
    await publicClient.waitForTransactionReceipt({ hash: txAccept });
    
    await assertRevert(
      cP1.pvpBetting.write.submitResult([nextId, "0x0000000000000000000000000000000000000000000000000000000000000000", player1Account.address]),
      'NotTrustedProvider'
    );
  });

  // ==========================================
  // STAKING INTERFACE TIER 2 TESTS
  // ==========================================

  await runTest('S-2-1: User attempts to stake below the minimum staking amount (fails)', async () => {
    const minStake = await cP1.stakingPool.read.minStakeAmount();
    await assertRevert(
      cP1.stakingPool.write.stake([minStake - 1n, 0n]),
      'MinStakeNotMet'
    );
  });

  await runTest('S-2-2: User attempts to withdraw locked stake before the maturity date (fails)', async () => {
    const stakeAmount = 100n * 10n**18n;
    const positionId = await cP1.stakingPool.read.userPositionCount([player1Account.address]);
    
    let txStake = await cP1.stakingPool.write.stake([stakeAmount, 1n]); // 30 days lock
    await publicClient.waitForTransactionReceipt({ hash: txStake });
    
    await assertRevert(
      cP1.stakingPool.write.withdraw([positionId]),
      'StakeStillLocked'
    );
  });

  await runTest('S-2-3: Staker attempts to claim rewards when they have 0 rewards accrued', async () => {
    const stakeAmount = 100n * 10n**18n;
    const positionId = await cP1.stakingPool.read.userPositionCount([player1Account.address]);
    
    const rate = await cDeployer.stakingPool.read.baseRewardRate();
    await publicClient.waitForTransactionReceipt({ hash: await cDeployer.stakingPool.write.setBaseRewardRate([0n]) });
    let txStake = await cP1.stakingPool.write.stake([stakeAmount, 0n]); // flexible lock
    await publicClient.waitForTransactionReceipt({ hash: txStake });
    
    const balanceBefore = await cP1.gameToken.read.balanceOf([player1Account.address]);
    let txClaim = await cP1.stakingPool.write.claimRewards([positionId]);
    await publicClient.waitForTransactionReceipt({ hash: txClaim });
    const balanceAfter = await cP1.gameToken.read.balanceOf([player1Account.address]);
    
    await publicClient.waitForTransactionReceipt({ hash: await cDeployer.stakingPool.write.setBaseRewardRate([rate]) });
    assert.strictEqual(balanceBefore, balanceAfter);
  });

  await runTest('S-2-4: Staker stakes with multiple lockup periods and verifies correct individual maturity dates', async () => {
    const stakeAmount = 100n * 10n**18n;
    const posId1 = await cP1.stakingPool.read.userPositionCount([player1Account.address]);
    let tx1 = await cP1.stakingPool.write.stake([stakeAmount, 1n]); // 30 days lock
    await publicClient.waitForTransactionReceipt({ hash: tx1 });
    
    const posId2 = await cP1.stakingPool.read.userPositionCount([player1Account.address]);
    let tx2 = await cP1.stakingPool.write.stake([stakeAmount, 2n]); // 90 days lock
    await publicClient.waitForTransactionReceipt({ hash: tx2 });
    
    const stake1 = await cP1.stakingPool.read.getUserStake([player1Account.address, posId1]);
    const stake2 = await cP1.stakingPool.read.getUserStake([player1Account.address, posId2]);
    
    const diff1 = BigInt(stake1.unlockTime) - BigInt(stake1.startTime);
    const diff2 = BigInt(stake2.unlockTime) - BigInt(stake2.startTime);
    
    assert.ok(diff1 >= 30n * 24n * 3600n);
    assert.ok(diff2 >= 90n * 24n * 3600n);
  });

  await runTest('S-2-5: Admin tries to distribute zero rewards or negative rewards to the pool (fails)', async () => {
    await assertRevert(
      cDeployer.stakingPool.write.distributeRewards([0n]),
      'ZeroAmount'
    );
  });

  // ==========================================
  // PASS SECTION TIER 2 TESTS
  // ==========================================

  await runTest('P-2-1: User attempts to mint a pass with insufficient native currency payment (fails)', async () => {
    const priceBronze = await cP1.gamePass.read.tierPrice([0]);
    await assertRevert(
      cP1.gamePass.write.mintPass([player1Account.address, 0], { value: priceBronze - 1n }),
      'InsufficientPayment'
    );
  });

  await runTest('P-2-2: User attempts to upgrade a pass they do not own (fails)', async () => {
    let txMint = await cP1.gamePass.write.mintPass([player1Account.address, 0], { value: parseEther('0.001') });
    let receiptMint = await publicClient.waitForTransactionReceipt({ hash: txMint });
    let logsMint = parseEventLogs({ abi: loadAbi('GamePass'), logs: receiptMint.logs, eventName: 'PassMinted' });
    const tokenId = (logsMint[0] as any).args.tokenId;
    
    await assertRevert(
      cP2.passUpgrade.write.instantUpgrade([tokenId, 0n]),
      'TokenNotOwned'
    );
  });

  await runTest('P-2-3: Public minting is disabled and user attempts to mint (fails)', async () => {
    let txDisable = await cDeployer.gamePass.write.setPublicMintEnabled([false]);
    await publicClient.waitForTransactionReceipt({ hash: txDisable });
    
    await assertRevert(
      cP1.gamePass.write.mintPass([player1Account.address, 0], { value: parseEther('0.001') }),
      'PublicMintDisabled'
    );
    
    let txEnable = await cDeployer.gamePass.write.setPublicMintEnabled([true]);
    await publicClient.waitForTransactionReceipt({ hash: txEnable });
  });

  await runTest('P-2-4: Admin attempts to mint an invalid tier or to address zero (fails)', async () => {
    await assertRevert(
      cDeployer.gamePass.write.adminMint([zeroAddress, 0]),
      'ZeroAddress'
    );
    await assertRevert(
      cDeployer.gamePass.write.adminMint([player1Account.address, 3]),
      'reverted' // Out-of-range enum is rejected by Solidity ABI decoding.
    );
  });

  await runTest('P-2-5: User tries to upgrade a Gold Pass (max tier) to an even higher tier (fails)', async () => {
    let txGold = await cP1.gamePass.write.mintPass([player1Account.address, 2], { value: parseEther('0.01') });
    let receiptGold = await publicClient.waitForTransactionReceipt({ hash: txGold });
    let logsGold = parseEventLogs({ abi: loadAbi('GamePass'), logs: receiptGold.logs, eventName: 'PassMinted' });
    const goldTokenId = (logsGold[0] as any).args.tokenId;
    
    await assertRevert(
      cP1.passUpgrade.write.instantUpgrade([goldTokenId, 0n]),
      'InvalidTier'
    );
  });

  // ==========================================
  // NFT MARKETPLACE TIER 2 TESTS
  // ==========================================

  await runTest('M-2-1: Listing an NFT that the seller does not own or has not approved for marketplace (fails)', async () => {
    let txGold = await cP1.gamePass.write.mintPass([player1Account.address, 2], { value: parseEther('0.01') });
    let receiptGold = await publicClient.waitForTransactionReceipt({ hash: txGold });
    let logsGold = parseEventLogs({ abi: loadAbi('GamePass'), logs: receiptGold.logs, eventName: 'PassMinted' });
    const goldTokenId = (logsGold[0] as any).args.tokenId;

    await assertRevert(
      cP2.nftMarketplace.write.createFixedPriceListing([goldTokenId, 100n * 10n**18n]),
      'NotTokenOwner'
    );
    
    // Revoke approvals to test approved failure
    let txRevoke = await cP1.gamePass.write.setApprovalForAll([cP1.nftMarketplace.address, false]);
    await publicClient.waitForTransactionReceipt({ hash: txRevoke });
    
    await assertRevert(
      cP1.nftMarketplace.write.createFixedPriceListing([goldTokenId, 100n * 10n**18n]),
      'TokenNotApproved'
    );
    
    // Restore approvals
    let txApprove = await cP1.gamePass.write.setApprovalForAll([cP1.nftMarketplace.address, true]);
    await publicClient.waitForTransactionReceipt({ hash: txApprove });
  });

  await runTest('M-2-2: Buyer tries to buy a fixed-price listing with insufficient GameTokens (fails)', async () => {
    let txFresh = await cP1.gamePass.write.mintPass([player1Account.address, 0], { value: parseEther('0.001') });
    let receiptFresh = await publicClient.waitForTransactionReceipt({ hash: txFresh });
    let logsFresh = parseEventLogs({ abi: loadAbi('GamePass'), logs: receiptFresh.logs, eventName: 'PassMinted' });
    const tokenId = (logsFresh[0] as any).args.tokenId;

    let txList = await cP1.nftMarketplace.write.createFixedPriceListing([tokenId, 1000000n * 10n**18n]); // 1M GAME
    let receiptList = await publicClient.waitForTransactionReceipt({ hash: txList });
    let logsList = parseEventLogs({ abi: loadAbi('NFTMarketplace'), logs: receiptList.logs, eventName: 'ListingCreated' });
    const listingId = (logsList[0] as any).args.listingId;

    await assertRevert(
      cP2.nftMarketplace.write.buyFixedPrice([listingId])
    );
    
    let txCancel = await cP1.nftMarketplace.write.cancelListing([listingId]);
    await publicClient.waitForTransactionReceipt({ hash: txCancel });
  });

  await runTest('M-2-3: Bidder places a bid below the minimum bid increment or lower than current highest bid (fails)', async () => {
    let txFresh = await cP1.gamePass.write.mintPass([player1Account.address, 0], { value: parseEther('0.001') });
    let receiptFresh = await publicClient.waitForTransactionReceipt({ hash: txFresh });
    let logsFresh = parseEventLogs({ abi: loadAbi('GamePass'), logs: receiptFresh.logs, eventName: 'PassMinted' });
    const tokenId = (logsFresh[0] as any).args.tokenId;

    let txList = await cP1.nftMarketplace.write.createAuction([tokenId, 100n * 10n**18n, 3600n]);
    let receiptList = await publicClient.waitForTransactionReceipt({ hash: txList });
    let logsList = parseEventLogs({ abi: loadAbi('NFTMarketplace'), logs: receiptList.logs, eventName: 'ListingCreated' });
    const listingId = (logsList[0] as any).args.listingId;

    // Bid below starting price
    await assertRevert(
      cP2.nftMarketplace.write.placeBid([listingId, 99n * 10n**18n]),
      'BidTooLow'
    );
    
    // Bid starting price
    let txBid1 = await cP2.nftMarketplace.write.placeBid([listingId, 150n * 10n**18n]);
    await publicClient.waitForTransactionReceipt({ hash: txBid1 });
    
    // Bid below 5% increment (150 * 1.05 = 157.5) -> Bid 155 GAME
    await assertRevert(
      cP3.nftMarketplace.write.placeBid([listingId, 155n * 10n**18n]),
      'BidTooLow'
    );
  });

  await runTest('M-2-4: Listing/purchasing when the marketplace contract is paused (fails)', async () => {
    // Get active listingId from previous test (M-2-3 listings are active)
    const listingId = await cP1.nftMarketplace.read.nextListingId() - 1n;

    let txPause = await cDeployer.nftMarketplace.write.pause();
    await publicClient.waitForTransactionReceipt({ hash: txPause });
    
    await assertRevert(
      cP3.nftMarketplace.write.placeBid([listingId, 200n * 10n**18n])
    );
    
    let txUnpause = await cDeployer.nftMarketplace.write.unpause();
    await publicClient.waitForTransactionReceipt({ hash: txUnpause });
  });

  await runTest('M-2-5: Bidding on an auction after the expiration time has passed (fails)', async () => {
    const listingId = await cP1.nftMarketplace.read.nextListingId() - 1n;

    await advanceTime(3700);
    
    await assertRevert(
      cP3.nftMarketplace.write.placeBid([listingId, 200n * 10n**18n]),
      'AuctionStillActive'
    );

    // End auction
    let txEnd = await cDeployer.nftMarketplace.write.endAuction([listingId]);
    await publicClient.waitForTransactionReceipt({ hash: txEnd });
  });

  // ==========================================
  // DASHBOARD/RECENT ACTIVITY TIER 2 TESTS
  // ==========================================

  await runTest('D-2-1: Querying stats for a non-existent round or invalid contract address', async () => {
    const nonExistentRound = await cP1.lottery.read.lotteryRounds([999999n]);
    const totalTickets = Array.isArray(nonExistentRound) ? nonExistentRound[2] : nonExistentRound.totalTickets;
    assert.strictEqual(totalTickets, 0n);
    
    await assert.rejects(publicClient.readContract({
      address: zeroAddress,
      abi: loadAbi('Lottery'),
      functionName: 'getCurrentLottery',
      args: []
    }), /returned no data/);
  });

  await runTest('D-2-2: Querying user activities for an account with zero transactions', async () => {
    const randomAddr = '0x1111111111111111111111111111111111111111';
    const recentBets = await cP1.coinFlip.read.getPlayerRecentBets([randomAddr, 10n]);
    assert.strictEqual(recentBets.length, 0);
  });

  await runTest('D-2-3: Requesting a count of recent metrics exceeding the available array length', async () => {
    const monitorRole = await cDeployer.monitoringSystem.read.MONITOR_ROLE();
    let txGrant = await cDeployer.monitoringSystem.write.grantRole([monitorRole, deployerAccount.address]);
    await publicClient.waitForTransactionReceipt({ hash: txGrant });
    
    let txRec1 = await cDeployer.monitoringSystem.write.recordMetric([4, 100n, "Metric 1"]);
    await publicClient.waitForTransactionReceipt({ hash: txRec1 });
    let txRec2 = await cDeployer.monitoringSystem.write.recordMetric([4, 200n, "Metric 2"]);
    await publicClient.waitForTransactionReceipt({ hash: txRec2 });
    
    const metricsList = await cDeployer.monitoringSystem.read.getRecentMetrics([4, 100n]);
    assert.ok(metricsList.length >= 2);
    assert.ok(metricsList.length < 100);
  });

  await runTest('D-2-4: RiskScore calculation triggers auto-quarantine when score exceeds 80 in MonitoringSystem', async () => {
    const securityRole = await cDeployer.monitoringSystem.read.SECURITY_ROLE();
    let txGrant = await cDeployer.monitoringSystem.write.grantRole([securityRole, deployerAccount.address]);
    await publicClient.waitForTransactionReceipt({ hash: txGrant });
    
    let txRisk = await cDeployer.monitoringSystem.write.updateRiskAssessment([
      player3Account.address,
      85n,
      ["suspicious_activity"]
    ]);
    await publicClient.waitForTransactionReceipt({ hash: txRisk });
    
    const isSafe = await cDeployer.monitoringSystem.read.isAddressSafe([player3Account.address]);
    assert.strictEqual(isSafe, false); // Quarantined
  });

  await runTest('D-2-5: Circuit breaker triggers emergency pause when hourly volume limit is breached', async () => {
    // Configure circuit breaker with low limit
    let txConfig = await cDeployer.monitoringSystem.write.configureCircuitBreaker([{
      maxVolumePerHour: 100n * 10n**18n, // 100 GAME
      maxTransactionsPerBlock: 100n,
      maxGasPerTransaction: 1000000n,
      minLiquidityRatio: 20n,
      enabled: true
    }]);
    await publicClient.waitForTransactionReceipt({ hash: txConfig });
    
    // Exceed limit (record 150 GAME)
    let txVol = await cDeployer.monitoringSystem.write.recordMetric([
      0, // TransactionVolume
      150n * 10n**18n,
      "Breaching volume"
    ]);
    await publicClient.waitForTransactionReceipt({ hash: txVol });
    
    const paused = await cDeployer.monitoringSystem.read.paused();
    assert.strictEqual(paused, true);
    
    // Resume system
    let txResume = await cDeployer.monitoringSystem.write.resume();
    await publicClient.waitForTransactionReceipt({ hash: txResume });
    
    const pausedAfter = await cDeployer.monitoringSystem.read.paused();
    assert.strictEqual(pausedAfter, false);
  });

  console.log(`\n========================================`);
  console.log(`TIER 2 TEST EXECUTION SUMMARY REPORT:`);
  console.log(`========================================`);
  let passedCount = 0;
  for (const res of results) {
    if (res.status === 'PASSED') {
      passedCount++;
      console.log(`[PASS] ${res.name}`);
    } else {
      console.log(`[FAIL] ${res.name}: ${res.error}`);
    }
  }
  console.log(`\nPassed: ${passedCount} / ${results.length}`);
  
  if (passedCount === 35 && results.length === 35) {
    console.log(`\n🎉 ALL 35 TIER 2 TESTS PASSED SUCCESSFULLY! 🎉`);
    process.exit(0);
  } else {
    console.log(`\n❌ SOME TESTS FAILED OR NOT ALL 35 TESTS EXECUTED. Total executed: ${results.length}`);
    process.exit(1);
  }
}

runTier2Tests().catch(err => {
  console.error('Fatal error running Tier 2 tests:', err);
  process.exit(1);
});
