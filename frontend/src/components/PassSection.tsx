import { encodeFunctionData, formatEther } from 'viem'
import { Ticket } from 'lucide-react'
import { fmt, pass, tiers, upgrade } from '@/lib/contracts'
import { Action, useGame, useLive } from '@/lib/platform'
import { Result } from './GameSection'

export function useOwned() {
  const { account, address } = useGame()
  return useLive(
    'owned-' + account?.count,
    async () =>
      Promise.all(
        Array.from({ length: Number(account!.count) }, async (_, i) => {
          const id = await pass.read.tokenOfOwnerByIndex([address!, BigInt(i)])
          return { id, tier: await pass.read.tierOf([id]) }
        }),
      ),
    !!account,
  )
}
export default function PassSection() {
  const { address, send, account } = useGame()
  const owned = useOwned()
  const offers = useLive('passes', async () => {
    const enabled = await pass.read.publicMintEnabled()
    return Promise.all(
      tiers.map(async (name, i) => {
        const [price, supply, path] = await Promise.all([
          pass.read.tierPrice([i]),
          pass.read.tierSupply([i]),
          upgrade.read.upgradePaths([BigInt(i)]),
        ])
        return { name, price, supply, enabled, burn: path[6] ? path[3] : undefined }
      }),
    )
  })
  return (
    <section className="stack">
      <h2>Game Pass</h2>
      <p>
        Every pass unlocks Coin Flip and PvP. Your highest tier sets your ticket discount and boost on
        new stakes.
      </p>
      <Result error={offers.isError || owned.isError}>
        <div className="grid">
          {offers.data?.map(({ name, price, supply, enabled }, i) => (
            <section key={name} className="panel stack">
              <div className={'badge tier' + i}>
                <Ticket />
                {name}
              </div>
              <h3>{formatEther(price)} ETH</h3>
              <p>
                {[1, 3, 5][i]}% off lottery tickets · {[1, 1.2, 1.5][i]}× staking
              </p>
              <small>
                {['Standard entries', '1 bonus entry per 10 tickets', '1 bonus entry per 5 tickets'][i]}{' '}
                · {String(supply)} issued
              </small>
              <Action
                disabled={!enabled || (!!account && account.eth <= price)}
                onClick={() =>
                  send({
                    to: pass.address,
                    value: price,
                    data: encodeFunctionData({
                      abi: pass.abi,
                      functionName: 'mintPass',
                      args: [address!, i],
                    }),
                    success: name + ' pass minted',
                  })
                }
              >
                {!enabled
                  ? 'Mint paused'
                  : account && account.eth <= price
                    ? 'Insufficient ETH'
                    : 'Mint ' + name}
              </Action>
            </section>
          ))}
        </div>
        <h3>Your passes</h3>
        {!owned.data?.length && (
          <p>
            No passes in this wallet. <a href="#market">Browse marketplace</a>
          </p>
        )}
        {owned.data?.map(({ id, tier }) => {
          const burn = offers.data?.[tier]?.burn
          return (
            <div className="panel row" key={id}>
              <strong>
                {tiers[tier]} #{String(id)}
              </strong>
              <a href="#market">List for sale</a>
              {burn && (
                <Action
                  cost={burn}
                  onClick={() =>
                    send({
                      to: upgrade.address,
                      cost: burn,
                      data: encodeFunctionData({
                        abi: upgrade.abi,
                        functionName: 'instantUpgrade',
                        args: [id, BigInt(tier)],
                      }),
                      success: 'Game Pass upgraded',
                    })
                  }
                >
                  Burn {fmt(burn)} GAME for {tiers[tier + 1]}
                </Action>
              )}
            </div>
          )
        })}
      </Result>
    </section>
  )
}
