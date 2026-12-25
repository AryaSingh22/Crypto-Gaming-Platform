import { useState } from 'react'
import { encodeFunctionData } from 'viem'
import { amount, flip, fmt, same } from '@/lib/contracts'
import { useGame, Action, useLive } from '@/lib/platform'
import { Amount, Side, Access, Result } from './GameSection'

export default function CoinFlipGame() {
  const { address, state, send, busy } = useGame()
  const [heads, choose] = useState(true)
  const [value, change] = useState('50')
  const cost = amount(value)
  const max = useLive('maxBet', () => flip.read.maxBet())
  const bets =
    state?.events.filter((e) => e.eventName === 'BetPlaced' && same(e.args.player, address)) ?? []
  const results = bets.flatMap((b) => {
    if (b.eventName !== 'BetPlaced') return []
    const id = b.args.betId
    const end = state?.events.find(
      (e) =>
        (e.eventName === 'BetSettled' ||
          (e.eventName === 'BetCancelled' && same(e.address, flip.address))) &&
        e.args.betId === id,
    )
    const paid = state?.events.find(
      (e) => e.eventName === 'Payout' && end?.transactionHash === e.transactionHash,
    )
    const result =
      end?.eventName === 'BetSettled'
        ? (end.args.randomWord % 2n ? 'Tails' : 'Heads') +
          ' · ' +
          (end.args.won
            ? 'Won ' + fmt(paid?.eventName === 'Payout' ? paid.args.netWin : end.args.payout) + ' GAME'
            : 'Lost')
        : end
          ? 'Refunded'
          : 'Flipping…'
    return [{ id, result, side: b.args.side ? 'Tails' : 'Heads', stake: b.args.amount, open: !end }]
  })
  const pending = results.some((r) => r.open)
  const payout = state ? cost * 2n - (cost * 2n * BigInt(state.fee)) / 10000n : undefined
  return (
    <div className="split">
      <section className="panel stack">
        <h2>Coin Flip</h2>
        <Access />
        <Side heads={heads} choose={choose} />
        <Amount {...{ value, change }} label="Bet amount" min={state?.min} max={max.data} />
        <p>
          Win payout <strong>{fmt(payout)} GAME</strong> after {(state?.fee ?? 0) / 100}% fee
        </p>
        <Result error={max.isError}>
          <Action
            cost={cost}
            needsPass
            disabled={!state || !max.data || cost < state.min || cost > max.data || pending}
            onClick={() =>
              send({
                to: flip.address,
                cost,
                data: encodeFunctionData({
                  abi: flip.abi,
                  functionName: 'placeBet',
                  args: [heads ? 0 : 1, cost],
                }),
                success: 'Bet placed. Waiting for the local draw.',
              })
            }
          >
            Flip coin
          </Action>
        </Result>
      </section>
      <section className="panel stack">
        <div className={'art coin ' + (pending || busy ? 'flipping' : '')} />
        <h3>Your flips</h3>
        {!results.length && <p>Choose a side and place a bet to see your result.</p>}
        {results
          .filter((r, i) => i < 8 || r.open)
          .map((r) => (
            <div key={r.id} className="row item">
              <small>
                {r.side} · {fmt(r.stake)} GAME
              </small>
              <strong>{r.result}</strong>
              {r.open && <Cancel id={r.id} />}
            </div>
          ))}
      </section>
    </div>
  )
}
function Cancel({ id }: { id: bigint }) {
  const { send } = useGame()
  const can = useLive('cancel' + id, () => flip.read.canCancelBet([id]))
  return can.data ? (
    <Action
      onClick={() =>
        send({
          to: flip.address,
          data: encodeFunctionData({ abi: flip.abi, functionName: 'cancelUnfulfilled', args: [id] }),
          success: 'Bet refunded',
        })
      }
    >
      Refund
    </Action>
  ) : null
}
