import { spawn } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { once } from 'node:events'
import { setTimeout as delay } from 'node:timers/promises'
import { randomBytes } from 'node:crypto'
import { Contract, JsonRpcProvider, parseEther, ZeroHash } from 'ethers'
import { deployLocalVRF } from './local-vrf.mjs'

const rpc = 'http://127.0.0.1:8545'
const children = new Set()
function run(command, args, options = {}) {
  const child = spawn(command, args, { stdio: 'inherit', windowsHide: true, ...options })
  children.add(child)
  child.on('exit', () => children.delete(child))
  return child
}
function stop(code) {
  for (const child of children) child.kill()
  process.exit(code)
}
process.on('SIGINT', () => stop(0))
process.on('SIGTERM', () => stop(0))
process.on('exit', () => {
  for (const child of children) child.kill()
})
async function ping() {
  try {
    return (
      await (
        await fetch(rpc, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'web3_clientVersion', params: [] }),
        })
      ).json()
    ).result
  } catch {
    return null
  }
}
if (await ping())
  throw Error('Port 8545 is already in use. Stop the other RPC before starting a fresh local session.')
const node = run(
  'anvil',
  ['--silent', '--host', '127.0.0.1', '--chain-id', '31337', '--allow-origin', 'http://localhost:3000'],
  { stdio: 'ignore' },
)
node.on('exit', () => {
  console.error('Local Anvil stopped. Check port 8545 if startup failed.')
  stop(1)
})
for (let i = 0; i < 50 && !(await ping()); i++) await delay(100)
if (!/anvil/i.test(await ping())) throw Error('Anvil did not start.')
console.log('Deploying local contracts. First-time Solidity compilation may take several minutes.')
const { coordinator, subscriptionId } = await deployLocalVRF(rpc)
const deploy = run(
  'forge',
  [
    'script',
    'script/DeployAllLocal.s.sol:DeployAllLocal',
    '--rpc-url',
    rpc,
    '--broadcast',
    '--non-interactive',
  ],
  {
    env: {
      ...process.env,
      LOCAL_VRF_COORDINATOR: coordinator,
      LOCAL_VRF_SUBSCRIPTION_ID: subscriptionId,
    },
  },
)
if ((await once(deploy, 'exit'))[0] !== 0) stop(1)

const provider = new JsonRpcProvider(rpc, 31337, { cacheTimeout: -1, pollingInterval: 100 })
const admin = await provider.getSigner(0),
  host = await provider.getSigner(3)
const { contracts } = JSON.parse(readFileSync('deployments/anvil-local.json'))
const readArtifact = (name) => JSON.parse(readFileSync('out/' + name + '.sol/' + name + '.json')).abi
for (const [name, address] of Object.entries(contracts)) {
  if ((await provider.getCode(address)) === '0x') throw Error(name + ' is missing at ' + address)
}
const at = (name, signer = host) => new Contract(contracts[name], readArtifact(name), signer)
const vrf = at('VRFCoordinatorV2_5Mock', admin),
  lottery = at('Lottery', admin)
const token = at('GameToken'),
  pass = at('GamePass'),
  market = at('NFTMarketplace'),
  duel = at('PvPBetting')
const send = async (tx) => (await tx).wait()
// Populate the lobby with real, playable positions from a separate demo account.
await send(token.approve(lottery.target, parseEther('5000')))
await send(lottery.connect(host).buyTickets(100))
for (const tier of [0, 1, 2]) {
  const id = await pass.getNextTokenId()
  await send(pass.mintPass(host.address, tier, { value: await pass.tierPrice(tier) }))
  if (tier !== 0) {
    await send(pass.approve(market.target, id))
    await send(market.createFixedPriceListing(id, parseEther(tier === 1 ? '750' : '2500')))
  }
}
await send(token.approve(duel.target, parseEther('50')))
await send(duel.createBet(parseEther('50'), 0, 'Open match', ZeroHash, true))
console.log('Arcadia ready. Verified', Object.keys(contracts).length, 'local contracts.')
if (!process.argv.includes('--chain-only')) {
  const web = run(
    process.execPath,
    [
      'node_modules/next/dist/bin/next',
      process.argv.includes('--production') ? 'start' : 'dev',
      '-H',
      'localhost',
      '-p',
      '3000',
    ],
    { cwd: 'frontend' },
  )
  web.on('exit', (code) => stop(code ?? 1))
}

// Only this local process plays the oracle and lottery operator. No admin keys enter the UI.
const consumers = new Set(
  [contracts.CoinFlip, contracts.PvPBetting, contracts.Lottery].map((a) => a.toLowerCase()),
)
let from = 0,
  ticks = 0
while (true) {
  try {
    const tip = await provider.getBlockNumber()
    // An isolated test can restore its snapshot between rounds.
    if (tip + 1 < from) from = tip
    if (tip >= from) {
      const requests = await vrf.queryFilter(vrf.filters.RandomWordsRequested(), from, tip)
      for (const { args } of requests) {
        if (!consumers.has(args.sender.toLowerCase())) continue
        const done = await vrf.queryFilter(vrf.filters.RandomWordsFulfilled(args.requestId), from, tip)
        if (done.length) continue
        const result = await send(
          vrf.fulfillRandomWordsWithOverride(
            args.requestId,
            args.sender,
            Array.from({ length: Number(args.numWords) }, () =>
              BigInt('0x' + randomBytes(32).toString('hex')),
            ),
            { gasLimit: 1000000 },
          ),
        )
        const event = result.logs.find((l) => l.fragment?.name === 'RandomWordsFulfilled')
        if (!event?.args.success) console.error('Callback failed for request', args.requestId)
      }
      from = tip + 1
    }
    if (++ticks % 12 === 0) {
      await provider.send('evm_mine', [])
      const round = await lottery.getCurrentLottery()
      if (!round.vrfRequestId && round.endTime <= BigInt((await provider.getBlock('latest')).timestamp))
        await send(lottery.drawLottery())
    }
  } catch (error) {
    console.error('Local operator:', error.shortMessage ?? error.message)
  }
  await delay(800)
}
