import { spawnSync } from 'node:child_process'
import { id } from 'ethers'

const SUBSCRIPTION_CREATED_TOPIC = id('SubscriptionCreated(uint256,address)')

async function rpcCall(rpcUrl, method, params = []) {
  const res = await fetch(rpcUrl, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
  })
  const { result, error } = await res.json()
  if (error) throw Error(`${method} failed: ${error.message}`)
  return result
}

export async function deployLocalVRF(rpcUrl, extraEnv = {}) {
  // VRFCoordinatorV2_5Mock.createSubscription() hashes blockhash(block.number - 1),
  // which panics with underflow (0x11) on a fresh Anvil chain at block 0.
  const blockNumber = BigInt(await rpcCall(rpcUrl, 'eth_blockNumber'))
  if (blockNumber === 0n) {
    await rpcCall(rpcUrl, 'evm_mine')
  }

  const step1 = spawnSync(
    'forge',
    [
      'script',
      'script/DeployLocalVRF.s.sol:DeployLocalVRF',
      '--rpc-url',
      rpcUrl,
      '--broadcast',
      '--non-interactive',
    ],
    {
      stdio: 'inherit',
      windowsHide: true,
      env: { ...process.env, ...extraEnv },
    },
  )
  if (step1.error) throw step1.error
  if (step1.status !== 0) throw Error('Local VRF setup failed.')

  const result = await rpcCall(rpcUrl, 'eth_getLogs', [
    { fromBlock: '0x0', toBlock: 'latest', topics: [SUBSCRIPTION_CREATED_TOPIC] },
  ])
  if (!result?.length) throw Error('SubscriptionCreated log not found after DeployLocalVRF.')

  const log = result[result.length - 1]
  return {
    coordinator: log.address,
    subscriptionId: BigInt(log.topics[1]).toString(),
  }
}
