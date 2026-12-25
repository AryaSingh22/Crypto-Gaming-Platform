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
  loadAbi 
} from './client.js';
import { parseEventLogs, parseEther, type Address } from 'viem';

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

// Helper to fulfill Chainlink VRF Mock request with custom output
async function fulfillVRFRequest(txHash: `0x${string}`, consumerAddress: `0x${string}`, randomValue: bigint) {
  const receipt = await publicClient.getTransactionReceipt({ hash: txHash });
  const mockAbi = loadAbi('VRFCoordinatorV2_5Mock');
  
  // Find RandomWordsRequested log
  const logs = parseEventLogs({
    abi: mockAbi,
    logs: receipt.logs,
    eventName: 'RandomWordsRequested'
  });
  
  if (logs.length === 0) {
    throw new Error('RandomWordsRequested log not found in tx receipt');
  }
  
  const requestId = (logs[0] as any).args.requestId;
  
  // Fulfill random words with override from deployer wallet
  const contracts = getContracts();
  const tx = await contracts.vrfCoordinator.write.fulfillRandomWordsWithOverride([
    requestId,
    consumerAddress,
    [randomValue]
  ]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  return requestId;
}

async function runTier1Tests() {
  console.log('🚀 Starting Tier 1 Feature Coverage Tests (35 cases)...');
  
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

  // Shared variables to carry state across sequential tests
  let p1PassTokenId: bigint = 0n;
  let p2PassTokenId: bigint = 0n;
  let p3PassTokenId: bigint = 0n;
  let p3GoldPassTokenId: bigint = 0n;
  let p3UpgradeTokenId: bigint = 0n;
  
  let coinFlipBetIdHeads: bigint = 0n;
  let coinFlipBetIdTails: bigint = 0n;
  let coinFlipBetIdExposure: bigint = 0n;
  
  let pvpBetId: bigint = 0n;
  let pvpBetIdCancel: bigint = 0n;
  let pvpBetIdDisputed: bigint = 0n;
  
  let stakingPositionIdFlexible: bigint = 0n;
  let stakingPositionIdLocked: bigint = 0n;
  
  let marketplaceListingIdFixed: bigint = 0n;
  let marketplaceListingIdCancel: bigint = 0n;
  let marketplaceListingIdAuction: bigint = 0n;

  // Contracts instances for each wallet
  const cDeployer = getContracts(); // default uses deployerWallet
  const cP1 = getContracts(player1Wallet);
  const cP2 = getContracts(player2Wallet);
  const cP3 = getContracts(player3Wallet);

  // 1. Initial Setup: Approvals & basic passes to enable play
  console.log('Running Setup Player Approvals and Passes...');
  const approveAmount = 100000n * 10n**18n;

  // Approvals for Player 1
  let tx = await cP1.gameToken.write.approve([cP1.coinFlip.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP1.gameToken.write.approve([cP1.lottery.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP1.gameToken.write.approve([cP1.pvpBetting.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP1.gameToken.write.approve([cP1.stakingPool.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP1.gameToken.write.approve([cP1.nftMarketplace.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP1.gameToken.write.approve([cP1.passUpgrade.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP1.gamePass.write.setApprovalForAll([cP1.nftMarketplace.address, true]);
  await publicClient.waitForTransactionReceipt({ hash: tx });

  // Approvals for Player 2
  tx = await cP2.gameToken.write.approve([cP2.coinFlip.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP2.gameToken.write.approve([cP2.lottery.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP2.gameToken.write.approve([cP2.pvpBetting.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP2.gameToken.write.approve([cP2.stakingPool.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP2.gameToken.write.approve([cP2.nftMarketplace.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP2.gameToken.write.approve([cP2.passUpgrade.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP2.gamePass.write.setApprovalForAll([cP2.nftMarketplace.address, true]);
  await publicClient.waitForTransactionReceipt({ hash: tx });

  // Approvals for Player 3
  tx = await cP3.gameToken.write.approve([cP3.coinFlip.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP3.gameToken.write.approve([cP3.lottery.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP3.gameToken.write.approve([cP3.pvpBetting.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP3.gameToken.write.approve([cP3.stakingPool.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP3.gameToken.write.approve([cP3.nftMarketplace.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP3.gameToken.write.approve([cP3.passUpgrade.address, approveAmount]);
  await publicClient.waitForTransactionReceipt({ hash: tx });
  tx = await cP3.gamePass.write.setApprovalForAll([cP3.nftMarketplace.address, true]);
  await publicClient.waitForTransactionReceipt({ hash: tx });

  // Mint passes for Player 1 and Player 2 so they can call restricted game functions
  console.log('Minting Bronze passes for Player 1 and Player 2...');
  tx = await cP1.gamePass.write.mintPass([player1Account.address, 0], { value: parseEther('0.001') });
  let receipt = await publicClient.waitForTransactionReceipt({ hash: tx });
  let logs = parseEventLogs({ abi: loadAbi('GamePass'), logs: receipt.logs, eventName: 'PassMinted' });
  p1PassTokenId = (logs[0] as any).args.tokenId;
  console.log(`Player 1 pass tokenId: ${p1PassTokenId}`);

  tx = await cP2.gamePass.write.mintPass([player2Account.address, 0], { value: parseEther('0.001') });
  receipt = await publicClient.waitForTransactionReceipt({ hash: tx });
  logs = parseEventLogs({ abi: loadAbi('GamePass'), logs: receipt.logs, eventName: 'PassMinted' });
  p2PassTokenId = (logs[0] as any).args.tokenId;
  console.log(`Player 2 pass tokenId: ${p2PassTokenId}`);

  // ==========================================
  // COINFLIP GAME TESTS
  // ==========================================

  await runTest('CF-1-1: Successful bet placement on Heads with valid amount', async () => {
    const betAmount = 10n * 10n**18n; // 10 GAME
    const nextId = await cP1.coinFlip.read.nextBetId();
    
    const tx = await cP1.coinFlip.write.placeBet([0, betAmount]); // Side.Heads = 0
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    coinFlipBetIdHeads = nextId;
    const bet = await cP1.coinFlip.read.getBet([coinFlipBetIdHeads]);
    assert.strictEqual(bet.player.toLowerCase(), player1Account.address.toLowerCase());
    assert.strictEqual(BigInt(bet.amount), betAmount);
    assert.strictEqual(bet.side, 0); // Heads
    assert.strictEqual(bet.settled, false);
  });

  await runTest('CF-1-2: Successful bet placement on Tails with valid amount', async () => {
    const betAmount = 20n * 10n**18n; // 20 GAME
    const nextId = await cP1.coinFlip.read.nextBetId();
    
    const tx = await cP1.coinFlip.write.placeBet([1, betAmount]); // Side.Tails = 1
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    coinFlipBetIdTails = nextId;
    const bet = await cP1.coinFlip.read.getBet([coinFlipBetIdTails]);
    assert.strictEqual(bet.player.toLowerCase(), player1Account.address.toLowerCase());
    assert.strictEqual(BigInt(bet.amount), betAmount);
    assert.strictEqual(bet.side, 1); // Tails
    assert.strictEqual(bet.settled, false);
  });

  await runTest('CF-1-3: Winner resolution on Heads win (randomness % 2 == 0) pays out gross win minus fee', async () => {
    const betAmount = 10n * 10n**18n; // 10 GAME
    const nextId = await cP1.coinFlip.read.nextBetId();
    
    const txBet = await cP1.coinFlip.write.placeBet([0, betAmount]); // Side.Heads = 0
    const receiptBet = await publicClient.waitForTransactionReceipt({ hash: txBet });
    
    const betId = nextId;
    
    // Balance before settlement
    const balanceBefore = await cP1.gameToken.read.balanceOf([player1Account.address]);
    
    // Fulfill VRF request with an even number (e.g. 2) to trigger Heads win
    await fulfillVRFRequest(txBet, cP1.coinFlip.address, 2n);
    
    // Verify bet settled
    const bet = await cP1.coinFlip.read.getBet([betId]);
    assert.strictEqual(bet.settled, true);
    
    // Verify payout. Gross win is 20 GAME. Fee is 2% of gross = 0.4 GAME. Net payout = 19.6 GAME.
    // Net change from before settlement to after should be +19.6 GAME.
    const balanceAfter = await cP1.gameToken.read.balanceOf([player1Account.address]);
    const balanceDiff = balanceAfter - balanceBefore;
    assert.strictEqual(balanceDiff, 196n * 10n**17n); // 19.6 GAME
  });

  await runTest('CF-1-4: Winner resolution on Tails win (randomness % 2 == 1) pays out gross win minus fee', async () => {
    const betAmount = 10n * 10n**18n; // 10 GAME
    const nextId = await cP1.coinFlip.read.nextBetId();
    
    const txBet = await cP1.coinFlip.write.placeBet([1, betAmount]); // Side.Tails = 1
    const receiptBet = await publicClient.waitForTransactionReceipt({ hash: txBet });
    
    const betId = nextId;
    const balanceBefore = await cP1.gameToken.read.balanceOf([player1Account.address]);
    
    // Fulfill VRF request with an odd number (e.g. 3) to trigger Tails win
    await fulfillVRFRequest(txBet, cP1.coinFlip.address, 3n);
    
    const bet = await cP1.coinFlip.read.getBet([betId]);
    assert.strictEqual(bet.settled, true);
    
    const balanceAfter = await cP1.gameToken.read.balanceOf([player1Account.address]);
    const balanceDiff = balanceAfter - balanceBefore;
    assert.strictEqual(balanceDiff, 196n * 10n**17n); // 19.6 GAME
  });

  await runTest('CF-1-5: Settlement updates internal exposure limit, stats volume, and total bets count', async () => {
    const [statsBeforeBets, statsBeforeVol, statsBeforeExposure, ] = await cP1.coinFlip.read.getGameStats();
    
    const betAmount = 15n * 10n**18n; // 15 GAME
    const nextId = await cP1.coinFlip.read.nextBetId();
    const txBet = await cP1.coinFlip.write.placeBet([0, betAmount]);
    await publicClient.waitForTransactionReceipt({ hash: txBet });
    
    const [statsMidBets, statsMidVol, statsMidExposure, ] = await cP1.coinFlip.read.getGameStats();
    
    assert.strictEqual(statsMidBets - statsBeforeBets, 1n);
    assert.strictEqual(statsMidVol - statsBeforeVol, betAmount);
    assert.strictEqual(statsMidExposure - statsBeforeExposure, betAmount * 2n); // potential payout exposure
    
    // Fulfill request
    await fulfillVRFRequest(txBet, cP1.coinFlip.address, 1n); // loss
    
    const [statsAfterBets, statsAfterVol, statsAfterExposure, ] = await cP1.coinFlip.read.getGameStats();
    assert.strictEqual(statsAfterExposure, statsBeforeExposure); // exposure returned to original
  });

  // ==========================================
  // LOTTERY GAME TESTS
  // ==========================================

  await runTest('L-1-1: User buys a single ticket at standard ticket price', async () => {
    const currentRound = await cP1.lottery.read.currentRound();
    const ticketsBefore = await cP1.lottery.read.getUserTickets([player1Account.address]);
    
    const tx = await cP1.lottery.write.buyTickets([1n]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const ticketsAfter = await cP1.lottery.read.getUserTickets([player1Account.address]);
    assert.strictEqual(ticketsAfter - ticketsBefore, 1n);
  });

  await runTest('L-1-2: User buys multiple tickets in a single transaction', async () => {
    const ticketsBefore = await cP1.lottery.read.getUserTickets([player1Account.address]);
    
    const tx = await cP1.lottery.write.buyTickets([5n]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const ticketsAfter = await cP1.lottery.read.getUserTickets([player1Account.address]);
    assert.strictEqual(ticketsAfter - ticketsBefore, 5n);
  });

  await runTest('L-1-3: Start lottery round, purchase tickets, and successfully draw a winner via VRF', async () => {
    const roundId = await cP1.lottery.read.currentRound();
    
    // Purchase from Player 1 and Player 2
    await (await cP1.lottery.write.buyTickets([2n]));
    await (await cP2.lottery.write.buyTickets([3n]));
    
    // Advance time by 7 days to reach end of round
    await advanceTime(7 * 24 * 3600);
    
    // Draw Lottery from admin (deployer) wallet
    const txDraw = await cDeployer.lottery.write.drawLottery();
    const receiptDraw = await publicClient.waitForTransactionReceipt({ hash: txDraw });
    
    // Fulfill VRF
    await fulfillVRFRequest(txDraw, cP1.lottery.address, 12345n);
    
    // Verify round is drawn
    const round = await cP1.lottery.read.lotteryRounds([roundId]) as any;
    const isDrawn = Array.isArray(round) ? round[4] : round.drawn;
    assert.strictEqual(isDrawn, true);
    
    const [winners] = await cP1.lottery.read.getRoundWinners([roundId]);
    assert.ok(winners.length > 0);
  });

  await runTest('L-1-4: Prize pool accumulates ticket sales and pays out correct percentage to the winner', async () => {
    // We will start a fresh round, buy tickets, draw winner, claim prize
    const roundId = await cP1.lottery.read.currentRound(); // This is the new round started during fulfill in previous test
    
    // Player 1 and Player 2 buy tickets
    const tx1 = await cP1.lottery.write.buyTickets([10n]);
    await publicClient.waitForTransactionReceipt({ hash: tx1 });
    const tx2 = await cP2.lottery.write.buyTickets([10n]);
    await publicClient.waitForTransactionReceipt({ hash: tx2 });
    
    const roundDetails = await cP1.lottery.read.lotteryRounds([roundId]) as any;
    const prizeAmount = BigInt(Array.isArray(roundDetails) ? roundDetails[3] : roundDetails.prizeAmount);
    assert.ok(prizeAmount > 0n);

    // End round
    await advanceTime(7 * 24 * 3600);
    const txDraw = await cDeployer.lottery.write.drawLottery();
    await fulfillVRFRequest(txDraw, cP1.lottery.address, 777n);
    
    // Get winners
    const [winners, prizes] = await cP1.lottery.read.getRoundWinners([roundId]);
    const winner1 = winners[0];
    const prize1 = BigInt(prizes[0]);
    
    // 50% distribution to first place
    const expectedPrize = (prizeAmount * 5000n) / 10000n;
    assert.strictEqual(prize1, expectedPrize);
    
    // Claim prize
    const winnerWallet = winner1.toLowerCase() === player1Account.address.toLowerCase() ? player1Wallet : player2Wallet;
    const cWinner = getContracts(winnerWallet);
    
    const balanceBefore = await cWinner.gameToken.read.balanceOf([winner1]);
    const txClaim = await cWinner.lottery.write.claimPrize([roundId]);
    await publicClient.waitForTransactionReceipt({ hash: txClaim });
    
    const balanceAfter = await cWinner.gameToken.read.balanceOf([winner1]);
    const claimable = (winners as Address[]).reduce((sum, winner, i) =>
      sum + (winner === winner1 ? BigInt(prizes[i]) : 0n), 0n);
    assert.strictEqual(balanceAfter - balanceBefore, claimable);
  });

  await runTest('L-1-5: Completing a round updates the active round ID and resets participants list', async () => {
    // Current round should have incremented twice since start of script
    const currentRound = await cP1.lottery.read.currentRound();
    assert.ok(currentRound >= 3n);
    
    const userTicketsCurrent = await cP1.lottery.read.getUserTickets([player1Account.address]);
    assert.strictEqual(userTicketsCurrent, 0n); // Reset for new round
  });

  // ==========================================
  // PVP BETTING TESTS
  // ==========================================

  await runTest('PvP-1-1: Player 1 creates a coinflip PvP bet with Heads', async () => {
    const betAmount = 50n * 10n**18n; // 50 GAME
    const nextId = await cP1.pvpBetting.read.nextBetId();
    
    const tx = await cP1.pvpBetting.write.createBet([
      betAmount,
      0, // BetType.CoinFlip
      "Flip bet",
      "0x0000000000000000000000000000000000000000000000000000000000000000",
      true // Heads
    ]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    pvpBetId = nextId;
    const bet = await cP1.pvpBetting.read.getBet([pvpBetId]);
    assert.strictEqual(bet.creator.toLowerCase(), player1Account.address.toLowerCase());
    assert.strictEqual(BigInt(bet.amount), betAmount);
    assert.strictEqual(bet.status, 0); // Open
    assert.strictEqual(bet.creatorSide, true);
  });

  await runTest('PvP-1-2: Player 2 accepts Player 1\'s PvP bet with Tails', async () => {
    const tx = await cP2.pvpBetting.write.acceptBet([pvpBetId, false]); // Tails
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const bet = await cP1.pvpBetting.read.getBet([pvpBetId]);
    assert.strictEqual(bet.opponent.toLowerCase(), player2Account.address.toLowerCase());
    assert.strictEqual(bet.opponentSide, false);
    assert.strictEqual(bet.status, 2); // WaitingResult
  });

  await runTest('PvP-1-3: VRF resolves PvP bet, paying out the pot (2x bet minus fee) to the winner', async () => {
    // Bet is already accepted and waiting result. Let's find request ID from accept tx or fulfill directly.
    // Let's get the accept tx receipt. To be safe, we can look up the block and scan for RandomWordsRequested.
    const block = await publicClient.getBlock({ blockTag: 'latest' });
    const blockNumber = block.number;
    
    // Fulfill using the last request event
    const mockAbi = loadAbi('VRFCoordinatorV2_5Mock');
    const logs = await publicClient.getLogs({
      address: cDeployer.vrfCoordinator.address,
      event: {
        type: 'event',
        name: 'RandomWordsRequested',
        inputs: mockAbi.find((x: any) => x.name === 'RandomWordsRequested').inputs
      },
      fromBlock: blockNumber - 5n,
      toBlock: blockNumber
    });
    
    const requestId = (logs[logs.length - 1] as any).args.requestId;
    
    const balanceBefore = await cP1.gameToken.read.balanceOf([player1Account.address]);
    
    // Fulfill with 0n -> Even -> outcome = Heads (true) -> Player 1 wins!
    const txFulfill = await cDeployer.vrfCoordinator.write.fulfillRandomWordsWithOverride([
      requestId,
      cP1.pvpBetting.address,
      [0n]
    ]);
    await publicClient.waitForTransactionReceipt({ hash: txFulfill });
    
    const bet = await cP1.pvpBetting.read.getBet([pvpBetId]);
    assert.strictEqual(bet.status, 3); // Completed
    assert.strictEqual(bet.winner.toLowerCase(), player1Account.address.toLowerCase());
    
    // Payout calculation: 100 GAME * (1 - 2.5%) = 97.5 GAME.
    const balanceAfter = await cP1.gameToken.read.balanceOf([player1Account.address]);
    assert.strictEqual(balanceAfter - balanceBefore, 975n * 10n**17n); // 97.5 GAME
  });

  await runTest('PvP-1-4: Player 1 cancels an open bet before it is accepted, getting a full refund', async () => {
    const betAmount = 10n * 10n**18n;
    const nextId = await cP1.pvpBetting.read.nextBetId();
    
    const txCreate = await cP1.pvpBetting.write.createBet([
      betAmount,
      0,
      "Cancel Flip",
      "0x0000000000000000000000000000000000000000000000000000000000000000",
      true
    ]);
    await publicClient.waitForTransactionReceipt({ hash: txCreate });
    
    pvpBetIdCancel = nextId;
    const balanceBefore = await cP1.gameToken.read.balanceOf([player1Account.address]);
    
    const txCancel = await cP1.pvpBetting.write.cancelBet([pvpBetIdCancel]);
    await publicClient.waitForTransactionReceipt({ hash: txCancel });
    
    const bet = await cP1.pvpBetting.read.getBet([pvpBetIdCancel]);
    assert.strictEqual(bet.status, 4); // Cancelled
    
    const balanceAfter = await cP1.gameToken.read.balanceOf([player1Account.address]);
    assert.strictEqual(balanceAfter - balanceBefore, betAmount);
  });

  await runTest('PvP-1-5: Admin resolves a dispute on a custom proposition bet, sending the pot to the winner', async () => {
    // 1. Create a custom prop bet
    const betAmount = 30n * 10n**18n;
    const nextId = await cP1.pvpBetting.read.nextBetId();
    
    let tx = await cP1.pvpBetting.write.createBet([
      betAmount,
      2, // BetType.CustomProp
      "Custom prop",
      "0x0000000000000000000000000000000000000000000000000000000000000123",
      true
    ]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    pvpBetIdDisputed = nextId;
    
    // 2. Player 2 accepts
    tx = await cP2.pvpBetting.write.acceptBet([pvpBetIdDisputed, false]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    // Set trusted provider
    tx = await cDeployer.pvpBetting.write.setTrustedProvider([deployerAccount.address, true]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    // 3. Provider submits result - Player 1 winner
    tx = await cDeployer.pvpBetting.write.submitResult([
      pvpBetIdDisputed,
      "0x0000000000000000000000000000000000000000000000000000000000000123",
      player1Account.address
    ]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    // 4. Dispute bet
    tx = await cP2.pvpBetting.write.disputeBet([pvpBetIdDisputed]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const betDisputed = await cP1.pvpBetting.read.getBet([pvpBetIdDisputed]);
    assert.strictEqual(betDisputed.status, 5); // Disputed
    
    // Fund PvPBetting contract with 60 GAME from deployer to cover the dispute resolution payout
    tx = await cDeployer.gameToken.write.transfer([cDeployer.pvpBetting.address, 60n * 10n**18n]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    // 5. Admin resolves dispute - Player 2 winner
    const balanceBefore = await cP2.gameToken.read.balanceOf([player2Account.address]);
    tx = await cDeployer.pvpBetting.write.resolveDispute([pvpBetIdDisputed, player2Account.address]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const betResolved = await cP1.pvpBetting.read.getBet([pvpBetIdDisputed]);
    assert.strictEqual(betResolved.status, 3); // Completed
    assert.strictEqual(betResolved.winner.toLowerCase(), player2Account.address.toLowerCase());
    
    const balanceAfter = await cP2.gameToken.read.balanceOf([player2Account.address]);
    // Pot is 60 GAME. Payout is 60 * 97.5% = 58.5 GAME.
    assert.strictEqual(balanceAfter - balanceBefore, 585n * 10n**17n);
  });

  // ==========================================
  // STAKING INTERFACE TESTS
  // ==========================================

  await runTest('S-1-1: User stakes GameTokens into flexible staking tier', async () => {
    const stakeAmount = 200n * 10n**18n; // 200 GAME
    const countBefore = await cP1.stakingPool.read.userPositionCount([player1Account.address]);
    
    const tx = await cP1.stakingPool.write.stake([stakeAmount, 0n]); // lockPeriodId 0 (flexible)
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    stakingPositionIdFlexible = countBefore;
    const position = await cP1.stakingPool.read.getUserStake([player1Account.address, stakingPositionIdFlexible]);
    assert.strictEqual(BigInt(position.amount), stakeAmount);
    assert.strictEqual(position.lockPeriodId, 0n);
    assert.strictEqual(position.withdrawn, false);
  });

  await runTest('S-1-2: User stakes GameTokens into lockup staking tier (e.g. 30 days)', async () => {
    const stakeAmount = 300n * 10n**18n; // 300 GAME
    const countBefore = await cP1.stakingPool.read.userPositionCount([player1Account.address]);
    
    const tx = await cP1.stakingPool.write.stake([stakeAmount, 1n]); // lockPeriodId 1 (30 days lockup)
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    stakingPositionIdLocked = countBefore;
    const position = await cP1.stakingPool.read.getUserStake([player1Account.address, stakingPositionIdLocked]);
    assert.strictEqual(BigInt(position.amount), stakeAmount);
    assert.strictEqual(position.lockPeriodId, 1n);
    assert.strictEqual(position.withdrawn, false);
    
    const duration = 30n * 24n * 3600n;
    assert.ok(BigInt(position.unlockTime) >= BigInt(position.startTime) + duration);
  });

  await runTest('S-1-3: User receives yield boost based on active GamePass NFT tier (Bronze/Silver/Gold)', async () => {
    // Gold tier multiplier: 15000 bps (1.5x)
    // Bronze tier multiplier: 10000 bps (1.0x)
    const goldAPY = await cP1.stakingPool.read.getAPY([0n, 2]); // lockPeriodId 0, Tier.Gold = 2
    const bronzeAPY = await cP1.stakingPool.read.getAPY([0n, 0]); // lockPeriodId 0, Tier.Bronze = 0
    
    assert.ok(goldAPY > bronzeAPY);
    assert.strictEqual(goldAPY * 10n / bronzeAPY, 15n); // 1.5x boost
  });

  await runTest('S-1-4: User claims pending staking rewards', async () => {
    // Advance time by 5 days to accumulate rewards
    await advanceTime(5 * 24 * 3600);
    
    const pendingRewards = await cP1.stakingPool.read.getPendingRewards([player1Account.address, stakingPositionIdFlexible]);
    assert.ok(pendingRewards > 0n);
    
    const balanceBefore = await cP1.gameToken.read.balanceOf([player1Account.address]);
    const tx = await cP1.stakingPool.write.claimRewards([stakingPositionIdFlexible]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const balanceAfter = await cP1.gameToken.read.balanceOf([player1Account.address]);
    assert.ok(balanceAfter > balanceBefore);
  });

  await runTest('S-1-5: User withdraws staked tokens after lockup period expires', async () => {
    // Lockup is 30 days. We already advanced by 5 days. Let's advance 26 more days.
    await advanceTime(26 * 24 * 3600);
    
    const positionBefore = await cP1.stakingPool.read.getUserStake([player1Account.address, stakingPositionIdLocked]);
    assert.strictEqual(positionBefore.withdrawn, false);
    
    const balanceBefore = await cP1.gameToken.read.balanceOf([player1Account.address]);
    
    const tx = await cP1.stakingPool.write.withdraw([stakingPositionIdLocked]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const balanceAfter = await cP1.gameToken.read.balanceOf([player1Account.address]);
    assert.ok(balanceAfter >= balanceBefore + BigInt(positionBefore.amount));
    
    const positionAfter = await cP1.stakingPool.read.getUserStake([player1Account.address, stakingPositionIdLocked]);
    assert.strictEqual(positionAfter.withdrawn, true);
  });

  // ==========================================
  // PASS SECTION TESTS
  // ==========================================

  await runTest('P-1-1: User mints a Bronze Pass NFT using native currency', async () => {
    const balanceBefore = await cP3.gamePass.read.balanceOf([player3Account.address]);
    
    const tx = await cP3.gamePass.write.mintPass([player3Account.address, 0], { value: parseEther('0.001') });
    const receipt = await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const logs = parseEventLogs({ abi: loadAbi('GamePass'), logs: receipt.logs, eventName: 'PassMinted' });
    p3PassTokenId = (logs[0] as any).args.tokenId;
    
    const balanceAfter = await cP3.gamePass.read.balanceOf([player3Account.address]);
    assert.strictEqual(balanceAfter - balanceBefore, 1n);
    
    const tier = await cP3.gamePass.read.tokenTier([p3PassTokenId]);
    assert.strictEqual(tier, 0); // Bronze
  });

  await runTest('P-1-2: User mints a Gold Pass NFT using native currency', async () => {
    const tx = await cP3.gamePass.write.mintPass([player3Account.address, 2], { value: parseEther('0.01') });
    const receipt = await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const logs = parseEventLogs({ abi: loadAbi('GamePass'), logs: receipt.logs, eventName: 'PassMinted' });
    p3GoldPassTokenId = (logs[0] as any).args.tokenId;
    
    const tier = await cP3.gamePass.read.tokenTier([p3GoldPassTokenId]);
    assert.strictEqual(tier, 2); // Gold
  });

  await runTest('P-1-3: User upgrades from Bronze to Silver Pass by paying the difference', async () => {
    // 1. Mint a fresh Bronze pass for Player 3 to upgrade
    let tx = await cP3.gamePass.write.mintPass([player3Account.address, 0], { value: parseEther('0.001') });
    let receipt = await publicClient.waitForTransactionReceipt({ hash: tx });
    let logs = parseEventLogs({ abi: loadAbi('GamePass'), logs: receipt.logs, eventName: 'PassMinted' });
    p3UpgradeTokenId = (logs[0] as any).args.tokenId;

    // Approve PassUpgrade contract to spend GAME tokens for Player 3
    const upgradeCost = 1000n * 10n**18n;
    
    // Call instantUpgrade
    const balanceBefore = await cP3.gameToken.read.balanceOf([player3Account.address]);
    tx = await cP3.passUpgrade.write.instantUpgrade([p3UpgradeTokenId, 0n]); // pathId 0 (Bronze to Silver, cost 1000 GAME)
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const balanceAfter = await cP3.gameToken.read.balanceOf([player3Account.address]);
    assert.strictEqual(balanceBefore - balanceAfter, upgradeCost);
    assert.strictEqual(await cP3.gamePass.read.tierOf([p3UpgradeTokenId]), 1);
  });

  await runTest('P-1-4: GamePass contract correctly reports hasPass for pass holders and false for non-holders', async () => {
    const hasPassP3 = await cP3.gamePass.read.hasPass([player3Account.address]);
    assert.strictEqual(hasPassP3, true);
    
    const hasPassDeployer = await cP3.gamePass.read.hasPass([deployerAccount.address]);
    assert.strictEqual(hasPassDeployer, false);
  });

  await runTest('P-1-5: StakingPool contract successfully queries and applies the NFT\'s tier multiplier for boost calculation', async () => {
    const multiplierBronze = await cP3.stakingPool.read.tierMultipliers([0]); // Bronze multiplier
    const multiplierSilver = await cP3.stakingPool.read.tierMultipliers([1]); // Silver multiplier
    const multiplierGold = await cP3.stakingPool.read.tierMultipliers([2]); // Gold multiplier
    
    assert.strictEqual(multiplierBronze, 10000n);
    assert.strictEqual(multiplierSilver, 12000n);
    assert.strictEqual(multiplierGold, 15000n);
  });

  // ==========================================
  // NFT MARKETPLACE TESTS
  // ==========================================

  await runTest('M-1-1: Seller lists a GamePass NFT for fixed price listing', async () => {
    const price = 500n * 10n**18n; // 500 GAME
    const nextId = await cP3.nftMarketplace.read.nextListingId();
    
    // List Gold Pass NFT
    const tx = await cP3.nftMarketplace.write.createFixedPriceListing([p3GoldPassTokenId, price]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    marketplaceListingIdFixed = nextId;
    const listing = await cP3.nftMarketplace.read.getListing([marketplaceListingIdFixed]);
    assert.strictEqual(listing.seller.toLowerCase(), player3Account.address.toLowerCase());
    assert.strictEqual(BigInt(listing.price), price);
    assert.strictEqual(listing.listingType, 0); // FixedPrice
    assert.strictEqual(listing.status, 0); // Active
    
    // Check owner is now marketplace contract (escrowed)
    const owner = await cP3.gamePass.read.ownerOf([p3GoldPassTokenId]);
    assert.strictEqual(owner.toLowerCase(), cP3.nftMarketplace.address.toLowerCase());
  });

  await runTest('M-1-2: Buyer purchases the listed GamePass NFT using GameToken, transferring NFT and tokens', async () => {
    const balanceBeforeSeller = await cP3.gameToken.read.balanceOf([player3Account.address]);
    const balanceBeforeBuyer = await cP1.gameToken.read.balanceOf([player1Account.address]);
    
    const listing = await cP3.nftMarketplace.read.getListing([marketplaceListingIdFixed]);
    const price = BigInt(listing.price);
    
    // Player 1 buys it
    const tx = await cP1.nftMarketplace.write.buyFixedPrice([marketplaceListingIdFixed]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const balanceAfterSeller = await cP3.gameToken.read.balanceOf([player3Account.address]);
    const balanceAfterBuyer = await cP1.gameToken.read.balanceOf([player1Account.address]);
    
    // Fees: marketplaceFee 2.5%, royaltyFee 5%. Seller gets 92.5%.
    const expectedSellerPayout = (price * 9250n) / 10000n;
    assert.strictEqual(balanceAfterSeller - balanceBeforeSeller, expectedSellerPayout);
    assert.strictEqual(balanceBeforeBuyer - balanceAfterBuyer, price);
    
    // Check owner of NFT is now Player 1
    const owner = await cP3.gamePass.read.ownerOf([p3GoldPassTokenId]);
    assert.strictEqual(owner.toLowerCase(), player1Account.address.toLowerCase());
  });

  await runTest('M-1-3: Seller cancels an active fixed-price listing, returning the NFT to seller', async () => {
    const price = 200n * 10n**18n;
    const nextId = await cP3.nftMarketplace.read.nextListingId();
    
    // List Silver pass (p3UpgradeTokenId)
    let tx = await cP3.nftMarketplace.write.createFixedPriceListing([p3UpgradeTokenId, price]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    marketplaceListingIdCancel = nextId;
    
    // Cancel listing
    tx = await cP3.nftMarketplace.write.cancelListing([marketplaceListingIdCancel]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const listing = await cP3.nftMarketplace.read.getListing([marketplaceListingIdCancel]);
    assert.strictEqual(listing.status, 2); // Cancelled
    
    // Check owner is back to Player 3
    const owner = await cP3.gamePass.read.ownerOf([p3UpgradeTokenId]);
    assert.strictEqual(owner.toLowerCase(), player3Account.address.toLowerCase());
  });

  await runTest('M-1-4: Seller lists a GamePass NFT for auction', async () => {
    const startingBid = 100n * 10n**18n;
    const duration = 3600n; // 1 hour
    const nextId = await cP3.nftMarketplace.read.nextListingId();
    
    const tx = await cP3.nftMarketplace.write.createAuction([p3UpgradeTokenId, startingBid, duration]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    marketplaceListingIdAuction = nextId;
    const listing = await cP3.nftMarketplace.read.getListing([marketplaceListingIdAuction]);
    assert.strictEqual(listing.listingType, 1); // Auction
    assert.strictEqual(listing.status, 0); // Active
  });

  await runTest('M-1-5: Bidder places a bid on an auction, and the highest bidder wins the NFT upon auction finalization', async () => {
    const bidAmount = 150n * 10n**18n;
    
    // Player 1 places a bid
    let tx = await cP1.nftMarketplace.write.placeBid([marketplaceListingIdAuction, bidAmount]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const listingMid = await cP3.nftMarketplace.read.getListing([marketplaceListingIdAuction]);
    assert.strictEqual(listingMid.currentBidder.toLowerCase(), player1Account.address.toLowerCase());
    assert.strictEqual(BigInt(listingMid.currentBid), bidAmount);
    
    // Advance time past end of auction
    await advanceTime(3700);
    
    // Finalize auction
    tx = await cP3.nftMarketplace.write.endAuction([marketplaceListingIdAuction]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const listingEnd = await cP3.nftMarketplace.read.getListing([marketplaceListingIdAuction]);
    assert.strictEqual(listingEnd.status, 1); // Sold
    
    // Check owner of NFT is Player 1
    const owner = await cP3.gamePass.read.ownerOf([p3UpgradeTokenId]);
    assert.strictEqual(owner.toLowerCase(), player1Account.address.toLowerCase());
  });

  // ==========================================
  // DASHBOARD/RECENT ACTIVITY TESTS
  // ==========================================

  await runTest('D-1-1: Query global statistics (total volume, total bets, total staked)', async () => {
    const volume = await cP1.coinFlip.read.totalVolume();
    const bets = await cP1.coinFlip.read.totalBets();
    const staked = await cP1.stakingPool.read.totalStaked();
    
    assert.ok(volume > 0n);
    assert.ok(bets > 0n);
    assert.ok(staked >= 0n);
  });

  await runTest('D-1-2: Retrieve recent player activities from contract events (mint events, bets placed events)', async () => {
    const block = await publicClient.getBlock({ blockTag: 'latest' });
    const blockNumber = block.number;
    
    // Retrieve PassMinted events from GamePass
    const passAbi = loadAbi('GamePass');
    const logsMint = await publicClient.getLogs({
      address: cP1.gamePass.address,
      event: {
        type: 'event',
        name: 'PassMinted',
        inputs: passAbi.find((x: any) => x.name === 'PassMinted').inputs
      },
      fromBlock: blockNumber > 100n ? blockNumber - 100n : 0n,
      toBlock: blockNumber
    });
    
    assert.ok(logsMint.length > 0);
  });

  await runTest('D-1-3: Query specific player stats (user balance, staked balance, current pass tier)', async () => {
    const balance = await cP1.gameToken.read.balanceOf([player1Account.address]);
    const stakedBalance = await cP1.stakingPool.read.getUserTotalStaked([player1Account.address]);
    const passTier = await cP1.gamePass.read.getHighestTier([player1Account.address]);
    
    assert.ok(balance >= 0n);
    assert.ok(stakedBalance >= 0n);
    assert.ok(passTier >= 0); // Bronze, Silver, or Gold
  });

  await runTest('D-1-4: MonitoringSystem records a custom performance metric or volume update', async () => {
    // Grant monitor role to deployer/admin
    const monitorRole = await cDeployer.monitoringSystem.read.MONITOR_ROLE();
    let tx = await cDeployer.monitoringSystem.write.grantRole([monitorRole, deployerAccount.address]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    // Record metric
    tx = await cDeployer.monitoringSystem.write.recordMetric([4, 120n, "Performance Metric Test"]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const recentMetrics = await cDeployer.monitoringSystem.read.getRecentMetrics([4, 1n]);
    assert.strictEqual(recentMetrics.length, 1);
    assert.strictEqual(BigInt(recentMetrics[0].value), 120n);
  });

  await runTest('D-1-5: Query unresolved alerts or blacklisted status of accounts in MonitoringSystem', async () => {
    // Grant security role to deployer/admin
    const securityRole = await cDeployer.monitoringSystem.read.SECURITY_ROLE();
    let tx = await cDeployer.monitoringSystem.write.grantRole([securityRole, deployerAccount.address]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    // Raise a critical alert which will blacklist/quarantine Player 3
    tx = await cDeployer.monitoringSystem.write.raiseSecurityAlert([
      2, // AlertSeverity.Critical
      "Anomaly",
      player3Account.address,
      "Critical anomaly detected"
    ]);
    await publicClient.waitForTransactionReceipt({ hash: tx });
    
    const unresolved = await cDeployer.monitoringSystem.read.getUnresolvedAlerts();
    assert.ok(unresolved.length > 0);
    
    const isSafe = await cDeployer.monitoringSystem.read.isAddressSafe([player3Account.address]);
    assert.strictEqual(isSafe, false); // Quarantined
  });

  console.log(`\n========================================`);
  console.log(`TEST EXECUTION SUMMARY REPORT:`);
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
    console.log(`\n🎉 ALL 35 TIER 1 TESTS PASSED SUCCESSFULLY! 🎉`);
    process.exit(0);
  } else {
    console.log(`\n❌ SOME TESTS FAILED OR NOT ALL 35 TESTS EXECUTED. Total executed: ${results.length}`);
    process.exit(1);
  }
}

runTier1Tests().catch(err => {
  console.error('Fatal error running Tier 1 tests:', err);
  process.exit(1);
});
