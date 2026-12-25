import assert from 'node:assert/strict'

// An EIP-1193 adapter for the isolated Anvil wallet. Exercise Wagmi's injected
// connector and wallet rejection path without installing an extension in CI.
export async function verifyInjected(browser, account, pass) {
  const page = await browser.newPage()
  page.setDefaultTimeout(16000)
  await page.addInitScript((user) => {
    const listeners = new Map()
    window.approvals = 0
    window.ethereum = {
      on(event, fn) {
        listeners.set(event, fn)
      },
      removeListener(event) {
        listeners.delete(event)
      },
      async request({ method, params = [] }) {
        if (method === 'eth_requestAccounts' || method === 'eth_accounts') return [user]
        if (method === 'wallet_requestPermissions')
          return [
            {
              parentCapability: 'eth_accounts',
              caveats: [{ type: 'restrictReturnedAccounts', value: [user] }],
            },
          ]
        if (method === 'eth_sendTransaction' && ++window.approvals === 1) {
          throw Object.assign(new Error('User rejected the request'), { code: 4001 })
        }
        const response = await fetch('http://127.0.0.1:8545', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
        })
        const { result, error } = await response.json()
        if (error) throw error
        return result
      },
    }
  }, account)
  try {
    await page.goto('http://localhost:3000/#passes')
    const before = await pass.balanceOf(account)
    const click = (name) => page.getByRole('button', { name, exact: true }).first().click()
    await page.getByText('Every pass unlocks', { exact: false }).waitFor()
    await click('Connect wallet')
    await click('Use browser wallet')
    await click('Mint Gold')
    await page.getByText('Wallet request declined.').waitFor()
    assert.equal(await pass.balanceOf(account), before)
    await click('Mint Gold')
    await page.getByText('Gold pass minted').waitFor()
    assert.equal(await pass.balanceOf(account), before + 1n)
    assert.equal(await page.evaluate(() => window.approvals), 2)
    console.log('Injected wallet declined and retried a mint.')
  } catch (err) {
    console.error(await page.locator('body').innerText())
    throw err
  } finally {
    await page.close()
  }
}
