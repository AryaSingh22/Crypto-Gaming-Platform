// Dedicated node for low-level RPC tests. The UI's randomness worker must not race these tests.
import { spawn, spawnSync } from 'node:child_process'
import { resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { deployLocalVRF } from './local-vrf.mjs'
const url = 'http://127.0.0.1:8546'
async function rpc(method, params = []) {
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ method, params, id: 1, jsonrpc: '2.0' }),
  })
  const { result, error } = await res.json()
  if (error) throw Error(error.message)
  return result
}
function run(command, args, extraEnv = {}) {
  const r = spawnSync(command, args, {
    stdio: 'inherit',
    windowsHide: true,
    env: { ...process.env, NODE_PATH: resolve('frontend/node_modules'), ...extraEnv },
  })
  if (r.error) throw r.error
  return r.status === 0
}
if (!run(process.execPath, ['frontend/node_modules/typescript/bin/tsc', '-p', 'e2e-tests']))
  process.exit(1)
if (await fetch(url).catch(() => null)) throw Error('Port 8546 is in use.')
const node = spawn('anvil', ['--port', '8546', '--no-cors', '--silent'], {
  windowsHide: true,
  stdio: 'ignore',
})
process.on('exit', () => node.kill())
try {
  for (let n = 0; n < 50 && !(await rpc('web3_clientVersion').catch(() => null)); n++) await delay(100)
  if (node.exitCode !== null || (await rpc('eth_chainId')) !== '0x7a69')
    throw Error('Test chain startup failed.')
  const { coordinator, subscriptionId } = await deployLocalVRF(url)
  if (
    !run(
      'forge',
      [
        'script',
        'script/DeployAllLocal.s.sol:DeployAllLocal',
        '--rpc-url',
        url,
        '--broadcast',
        '--non-interactive',
      ],
      {
        LOCAL_VRF_COORDINATOR: coordinator,
        LOCAL_VRF_SUBSCRIPTION_ID: subscriptionId,
      },
    )
  )
    throw Error('Deployment failed.')
  for (const test of ['sanity', 'tier1', 'tier2']) {
    const id = await rpc('evm_snapshot')
    if (!run(process.execPath, ['e2e-tests/dist/' + test + '.test.js'])) process.exitCode = 1
    if (!(await rpc('evm_revert', [id]))) throw Error('Failed to reset after ' + test)
  }
} finally {
  node.kill()
}
