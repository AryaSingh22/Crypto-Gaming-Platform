import { useState } from 'react'
import { encodeFunctionData } from 'viem'
import { amount, fmt, staking } from '@/lib/contracts'
import { useGame, Action, useLive } from '@/lib/platform'
import { Amount, Result } from './GameSection'

export default function StakingInterface() {
  const { account, state, address, send } = useGame()
  const [value, change] = useState('100')
  const [lock, setLock] = useState('0')
  const cost = amount(value)
  const stats = useLive('rates' + account?.tier, async () => {
    const [min, reserve, total, n] = await Promise.all([
      staking.read.minStakeAmount(),
      staking.read.rewardReserve(),
      staking.read.totalStaked(),
      staking.read.lockPeriodCount(),
    ])
    const options = await Promise.all(
      Array.from({ length: Number(n) }, async (_, i) => {
        const [[duration, , active], apy] = await Promise.all([
          staking.read.lockPeriods([BigInt(i)]),
          staking.read.getAPY([BigInt(i), account?.tier ?? 0]),
        ])
        return {
          i,
          active,
          label:
            (duration ? Number(duration) / 86400 + ' days' : 'Flexible') +
            ' · ' +
            Number(apy) / 100 +
            '% annual rate',
        }
      }),
    )
    return { min, reserve, total, options }
  })
  const positions = useLive(
    'positions',
    async () => {
      const n = await staking.read.userPositionCount([address!])
      const entries = await Promise.all(
        Array.from({ length: Number(n) }, async (_, i) => {
          const args = [address!, BigInt(i)] as const
          const [pos, rewards] = await Promise.all([
            staking.read.getUserStake(args),
            staking.read.getPendingRewards(args),
          ])
          return { ...pos, id: BigInt(i), rewards }
        }),
      )
      return entries.filter((p) => !p.withdrawn)
    },
    !!address,
  )
  return (
    <div className="split">
      <section className="panel stack">
        <h2>Staking</h2>
        <Amount {...{ value, change }} min={stats.data?.min} />
        <label>
          Lock period
          <select disabled={!stats.data} value={lock} onChange={(e) => setLock(e.target.value)}>
            {stats.data?.options.map((o) => (
              <option key={o.i} value={o.i} disabled={!o.active}>
                {o.label}
              </option>
            ))}
          </select>
        </label>
        <p>
          Locked stakes cannot be withdrawn until maturity. Rewards depend on the available reserve and
          the pass held at deposit.
        </p>
        <Result error={stats.isError}>
          <Action
            cost={cost}
            disabled={!stats.data || cost < stats.data.min || !stats.data.options[Number(lock)]?.active}
            onClick={() =>
              send({
                to: staking.address,
                cost,
                data: encodeFunctionData({
                  abi: staking.abi,
                  functionName: 'stake',
                  args: [cost, BigInt(lock)],
                }),
                success: 'GAME staked',
              })
            }
          >
            Stake GAME
          </Action>
        </Result>
        <small>
          Pool {fmt(stats.data?.total)} GAME · Reserve {fmt(stats.data?.reserve)} GAME
        </small>
      </section>
      <section className="panel stack">
        <h3>Your positions</h3>
        <Result error={positions.isError}>
          {!positions.data?.length && <p>No active stakes in this wallet.</p>}
          {positions.data?.map((p) => {
            const locked = p.unlockTime > (state?.now ?? 0n)
            const act = (claim: boolean) =>
              send({
                to: staking.address,
                data: encodeFunctionData({
                  abi: staking.abi,
                  functionName: claim ? 'claimRewards' : 'withdraw',
                  args: [p.id],
                }),
                success: claim ? 'Rewards claimed' : 'Stake and rewards withdrawn',
              })
            return (
              <div className="item stack" key={p.id}>
                <strong>{fmt(p.amount)} GAME</strong>
                <small>Rewards · {fmt(p.rewards, 8)} GAME</small>
                {locked && (
                  <small>Unlocks {new Date(Number(p.unlockTime) * 1000).toLocaleString()}</small>
                )}
                <div className="row">
                  <Action disabled={!p.rewards} onClick={() => act(true)}>
                    Claim rewards
                  </Action>
                  <Action disabled={locked} onClick={() => act(false)}>
                    Withdraw
                  </Action>
                </div>
              </div>
            )
          })}
        </Result>
      </section>
    </div>
  )
}
