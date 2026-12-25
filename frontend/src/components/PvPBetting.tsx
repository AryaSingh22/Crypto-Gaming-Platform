import { useState } from 'react'
import { encodeFunctionData, zeroHash } from 'viem'
import { amount, duel, fmt, same, short } from '@/lib/contracts'
import { Action, useGame, useLive } from '@/lib/platform'
import { Amount, Access, Result, Side } from './GameSection'

export default function PvPBetting() {
  const { state, address, send } = useGame()
  const [value, change] = useState('50')
  const [heads, choose] = useState(true)
  const cost = amount(value)
  const matches = useLive('duels', async () => {
    const [max, fee] = await Promise.all([duel.read.maxBetAmount(), duel.read.platformFeeBps()])
    const events = state?.events ?? []
    const removed = new Set(
      events.flatMap((e) =>
        e.eventName === 'BetCancelled' && same(e.address, duel.address) ? [e.args.betId] : [],
      ),
    )
    const joined = new Set(
      events.flatMap((e) =>
        e.eventName === 'BetAccepted' && same(e.args.opponent, address) ? [e.args.betId] : [],
      ),
    )
    const taken = new Set(events.flatMap((e) => (e.eventName === 'BetAccepted' ? [e.args.betId] : [])))
    const ids = events.flatMap((e) =>
      e.eventName === 'BetCreated' &&
      e.args.betType === 0 &&
      !removed.has(e.args.betId) &&
      (!taken.has(e.args.betId) || joined.has(e.args.betId) || same(address, e.args.creator))
        ? [e.args.betId]
        : [],
    )
    const bets = await Promise.all(ids.map((id) => duel.read.getBet([id])))
    return {
      max,
      fee,
      bets: bets.filter(
        (b) => b.status !== 0 || same(address, b.creator) || b.expiresAt > (state?.now ?? 0n),
      ),
    }
  })
  return (
    <div className="split">
      <section className="panel stack">
        <h2>PvP Duel</h2>
        <Access />
        <p>
          Challenge a player to a coin flip. The winner takes both stakes minus a{' '}
          {Number(matches.data?.fee ?? 0) / 100}% fee.
        </p>
        <Side heads={heads} choose={choose} />
        <Amount {...{ value, change }} min={state?.duelMin} max={matches.data?.max} />
        <Action
          cost={cost}
          needsPass
          disabled={!state || !matches.data || cost < state.duelMin || cost > matches.data.max}
          onClick={() =>
            send({
              to: duel.address,
              cost,
              data: encodeFunctionData({
                abi: duel.abi,
                functionName: 'createBet',
                args: [cost, 0, 'Open match', zeroHash, heads],
              }),
              success: 'Duel opened for 24 hours',
            })
          }
        >
          Create duel
        </Action>
      </section>
      <section className="panel stack">
        <div className="art duel" />
        <h3>Open duels & your results</h3>
        <Result error={matches.isError}>
          {!matches.data?.bets.length && <p>No open matches yet.</p>}
          {matches.data?.bets.map((b) => {
            const mine = same(b.creator, address)
            const expired = b.expiresAt <= (state?.now ?? 0n)
            return (
              <div className="row item" key={b.id}>
                <div>
                  <strong>
                    #{String(b.id)} · {fmt(b.amount)} GAME
                  </strong>
                  <small>
                    {mine ? 'You' : short(b.creator)} · {b.creatorSide ? 'Heads' : 'Tails'}
                  </small>
                </div>
                {b.status === 3 ? (
                  <b>{same(b.winner, address) ? 'You won' : 'You lost'}</b>
                ) : b.status !== 0 ? (
                  'Drawing…'
                ) : mine ? (
                  <Action
                    onClick={() =>
                      send({
                        to: duel.address,
                        data: encodeFunctionData({
                          abi: duel.abi,
                          functionName: 'cancelBet',
                          args: [b.id],
                        }),
                        success: 'Stake refunded',
                      })
                    }
                  >
                    Cancel duel
                  </Action>
                ) : expired ? (
                  'Expired'
                ) : (
                  <Action
                    needsPass
                    cost={b.amount}
                    onClick={() =>
                      send({
                        to: duel.address,
                        cost: b.amount,
                        data: encodeFunctionData({
                          abi: duel.abi,
                          functionName: 'acceptBet',
                          args: [b.id, !b.creatorSide],
                        }),
                        success: 'Duel accepted',
                      })
                    }
                  >
                    Join · {b.creatorSide ? 'Tails' : 'Heads'}
                  </Action>
                )}
              </div>
            )
          })}
        </Result>
      </section>
    </div>
  )
}
