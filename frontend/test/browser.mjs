// Run against a dedicated local session only. Advances time, then restores a snapshot.
import { verifyInjected } from './injected.mjs'
import { chromium } from 'playwright'
import { readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
import { Contract, JsonRpcProvider, parseEther } from 'ethers'

const rpc = new JsonRpcProvider('http://127.0.0.1:8545', 31337, { cacheTimeout: -1 })
const { contracts } = JSON.parse(readFileSync('deployments/anvil-local.json'))
const at = (name) =>
  new Contract(
    contracts[name],
    JSON.parse(readFileSync('out/' + name + '.sol/' + name + '.json')).abi,
    rpc,
  )
const lottery = at('Lottery'),
  token = at('GameToken'),
  pass = at('GamePass'),
  staking = at('StakingPool'),
  flip = at('CoinFlip'),
  duel = at('PvPBetting')
assert.match(await rpc.send('web3_clientVersion', []), /anvil/i)
assert.equal((await rpc.getNetwork()).chainId, 31337n)
const [, one, two] = await rpc.send('eth_accounts', [])
assert.equal(await rpc.getTransactionCount(one), 0, 'Use a fresh dedicated Anvil session')
assert.equal(await rpc.getTransactionCount(two), 0, 'Use a fresh dedicated Anvil session')
const url = 'http://localhost:3000/'
const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH })
const snapshot = await rpc.send('evm_snapshot', [])
const errors = []
const page = await browser.newPage({ viewport: { width: 1360, height: 920 } })
page.setDefaultTimeout(20000)
page.on('pageerror', (e) => errors.push(e.message))
const button = (name) => page.getByRole('button', { name, exact: typeof name === 'string' })
const click = async (name) => button(name).first().click()
const see = async (text) =>
  page
    .getByText(text, { exact: typeof text === 'string' })
    .first()
    .waitFor()
const visit = async (id) =>
  page
    .locator('a[href="#' + id + '"]')
    .first()
    .click()
async function transaction(name, success) {
  await click(name)
  await page.locator('aside.ok').filter({ hasText: success }).waitFor()
  console.log('Confirmed', success)
  await click('Dismiss')
}
async function player(n) {
  if (
    (await page.locator('header .balance').count()) ||
    (await page.locator('header button').innerText()) !== 'Connect wallet'
  ) {
    await page.locator('header button').click()
    await click('Disconnect')
  }
  await click('Connect wallet')
  await click(new RegExp('Player ' + n))
  await page.locator('header .balance').waitFor({ state: 'attached' })
}
async function advance() {
  await rpc.send('evm_increaseTime', [7 * 86400 + 1])
  await rpc.send('evm_mine', [])
}
try {
  const localRPC = 'http://127.0.0.1:8545/**'
  await page.route(localRPC, (route) => route.abort())
  await page.goto(url)
  await see(/Local chain unavailable/)
  await page.unroute(localRPC)
  await click('Retry')
  await page.locator('main .warning').waitFor({ state: 'hidden' })
  console.log('Recovered after local RPC outage.')
  await page.locator('.hero h1').filter({ hasText: /[0-9]/ }).waitFor()
  await click('How to play')
  await click('Got it')
  await player(1)
  await visit('referrals')
  await page.getByLabel('Your code').fill('alpha')
  await transaction('Register code', 'Referral code registered')
  await visit('passes')
  const next = await pass.getNextTokenId()
  await transaction('Mint Bronze', 'Bronze pass minted')
  assert.equal((await pass.ownerOf(next)).toLowerCase(), one)
  await visit('lobby')
  await visit('coin')
  await page.getByLabel('Bet amount').fill('1')
  assert.ok(await button('Flip coin').isDisabled())
  await page.getByLabel('Bet amount').fill('20')
  const id = await flip.nextBetId()
  await transaction('Flip coin', 'Bet placed')
  await see(/(Heads|Tails) · (Won|Lost)/)
  assert.ok((await flip.getBet(id)).settled)
  await visit('lobby')
  await visit('lottery')
  await click('5')
  await see(/5 entries · 247.5 GAME/)
  const balance = await token.balanceOf(one)
  await transaction('Buy tickets', 'Tickets purchased')
  assert.equal(balance - (await token.balanceOf(one)), parseEther('247.5'))
  assert.equal(await lottery.getUserTickets(one), 5n)
  await visit('staking')
  await transaction('Stake GAME', 'GAME staked')
  assert.equal(await staking.getUserTotalStaked(one), parseEther('100'))
  await transaction('Claim rewards', 'Rewards claimed')
  await transaction('Withdraw', 'Stake and rewards withdrawn')
  assert.equal(await staking.getUserTotalStaked(one), 0n)
  await visit('lobby')
  await visit('duel')
  const match = await duel.nextBetId()
  await transaction('Create duel', 'Duel opened')
  await player(2)
  await visit('referrals')
  await page.getByLabel('Your code').fill('beta')
  await page.getByLabel('Friend’s code (optional)').fill('alpha')
  await transaction('Register code', 'Referral code registered')
  await visit('passes')
  await transaction('Mint Silver', 'Silver pass minted')
  await visit('lobby')
  await visit('duel')
  await transaction(/Join · Tails/, 'Duel accepted')
  await see(/You won|You lost/)
  assert.equal((await duel.getBet(match)).status, 3n)
  await player(1)
  await visit('market')
  await transaction('List pass', 'Pass listed')
  assert.equal(await pass.ownerOf(next), contracts.NFTMarketplace)
  await player(2)
  await transaction('Buy pass', 'Pass purchased')
  assert.equal((await pass.ownerOf(next)).toLowerCase(), two)
  await visit('lobby')
  await visit('lottery')
  const round = await lottery.currentRound()
  await advance()
  await see('Lottery · Round ' + (round + 1n))
  await transaction('Buy tickets', 'Tickets purchased')
  await advance()
  await see('Lottery · Round ' + (round + 2n))
  assert.ok((await at('ReferralSystem').getUserReferralData(one)).totalRewards > 0n)
  const before = await token.balanceOf(two)
  await transaction(/Claim 43.65 GAME/, 'Lottery prize claimed')
  assert.equal((await token.balanceOf(two)) - before, parseEther('43.65'))
  await page.reload()
  await see('Lottery · Round ' + (round + 2n))
  await see('Claimed')
  await visit('passes')
  await transaction('Burn 1,000 GAME for Silver', 'Game Pass upgraded')
  assert.equal(await pass.tierOf(next), 1n)
  await visit('market')
  await page.locator('select').first().selectOption(String(next))
  await page.locator('select').last().selectOption('24')
  await transaction('List pass', 'Pass listed')
  await player(1)
  await transaction('Bid 500 GAME', 'Bid confirmed')
  await rpc.send('evm_increaseTime', [86401])
  await rpc.send('evm_mine', [])
  await transaction('End auction', 'Auction closed')
  assert.equal((await pass.ownerOf(next)).toLowerCase(), one)
  await page.setViewportSize({ width: 375, height: 810 })
  for (const name of ['lobby', 'passes', 'staking', 'market', 'ranks']) {
    await visit(name)
    await page.locator('main h2').first().waitFor()
    assert.ok(
      await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
      'Overflow in ' + name,
    )
  }
  await verifyInjected(browser, one, pass)
  assert.deepEqual(errors, [])
  console.log('Passed two-player browser journey and mobile checks.')
} catch (e) {
  console.log(await page.locator('body').innerText(), errors)
  throw e
} finally {
  await browser.close()
  assert.equal(await rpc.send('evm_revert', [snapshot]), true)
  await rpc.send('evm_mine', [])
  rpc.destroy()
}
