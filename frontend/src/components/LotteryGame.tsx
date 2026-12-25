import { useState } from 'react'
import { encodeFunctionData } from 'viem'
import { fmt, lottery, same, short } from '@/lib/contracts'
import { Action, useGame, useLive, viewer } from '@/lib/platform'
import { Countdown } from './GameDashboard'
import { Result } from './GameSection'

export default function LotteryGame() {
  const { state, send, address } = useGame()
  const [quantity, set] = useState('1')
  const count = /^\d{1,3}$/.test(quantity) ? BigInt(quantity) : 0n
  const tickets = useLive('tickets', () => lottery.read.getUserTickets([viewer(address)]))
  const quote = useLive(
    'quote' + count,
    () => lottery.read.quoteTickets([viewer(address), count]),
    count > 0n && count <= 100n,
  )
  const limit = 100 - Number(tickets.data ?? 0)
  const closed = state && state.now >= state.round.endTime
  const draws = state?.events.filter((e) => e.eventName === 'WinnersSelected') ?? []
  return (
    <div className="split">
      <section className="panel stack">
        <h2>Lottery · Round {state?.roundId.toString()}</h2>
        <Countdown />
        <p>
          {fmt(state?.price)} GAME per ticket before pass discounts. Up to 100 paid tickets per round.
        </p>
        <label>
          Tickets
          <span className="segment">
            <button
              aria-label="Remove ticket"
              onClick={() => set(String(count - 1n))}
              disabled={count <= 1n}
            >
              −
            </button>
            <input
              inputMode="numeric"
              aria-label="Ticket quantity"
              value={quantity}
              onChange={(e) => set(e.target.value)}
            />
            <button
              aria-label="Add ticket"
              disabled={count >= limit}
              onClick={() => set(String(count + 1n))}
            >
              +
            </button>
          </span>
        </label>
        <div className="segment">
          {[1, 5, 10, 25].map((i) => (
            <button
              key={i}
              disabled={limit < i}
              aria-pressed={i === Number(count)}
              onClick={() => set(String(i))}
            >
              {i}
            </button>
          ))}
        </div>
        <p>
          {tickets.data?.toString() ?? '—'} purchased · {limit} remaining
        </p>
        <Result error={tickets.isError || quote.isError}>
          <strong>
            {String(quote.data?.[1] ?? 0)} entries · {fmt(quote.data?.[0])} GAME
          </strong>
          <Action
            cost={quote.data?.[0]}
            disabled={!quote.data || closed || count > limit || count === 0n}
            onClick={() =>
              send({
                to: lottery.address,
                cost: quote.data?.[0],
                data: encodeFunctionData({
                  abi: lottery.abi,
                  functionName: 'buyTickets',
                  args: [count],
                }),
                success: 'Tickets purchased',
              })
            }
          >
            {closed ? 'Sales closed' : count > limit ? 'Over ticket limit' : 'Buy tickets'}
          </Action>
        </Result>
      </section>
      <section className="panel stack">
        <div className="art lottery" />
        <h3>{fmt(state?.round.prizeAmount)} GAME jackpot</h3>
        <p>
          {String(state?.round.totalTickets ?? '—')} entries. Up to three winning tickets split the pot
          50%, 25% and 15%, with 10% going to the treasury. Unfilled shares go to first place.
        </p>
        <h3>Past draws</h3>
        {!draws.length && <p>Results appear here after the first draw.</p>}
        {draws.map((e) => {
          if (e.eventName !== 'WinnersSelected') return null
          const { round, winners, prizes } = e.args
          const claimed = state?.events.some(
            (x) =>
              x.eventName === 'PrizeClaimed' && x.args.round === round && same(x.args.winner, address),
          )
          const won = winners.reduce((v, a, i) => v + (same(a, address) ? prizes[i] : 0n), 0n)
          return (
            <div className="item stack" key={round}>
              <strong>Round {String(round)}</strong>
              {winners.map((a, i) => (
                <small key={i}>
                  {same(a, address) ? 'You' : short(a)} · {fmt(prizes[i])} GAME
                </small>
              ))}
              {won > 0n &&
                (claimed ? (
                  <b>Claimed</b>
                ) : (
                  <Action
                    onClick={() =>
                      send({
                        to: lottery.address,
                        data: encodeFunctionData({
                          abi: lottery.abi,
                          functionName: 'claimPrize',
                          args: [round],
                        }),
                        success: 'Lottery prize claimed',
                      })
                    }
                  >
                    Claim {fmt(won)} GAME
                  </Action>
                ))}
            </div>
          )
        })}
      </section>
    </div>
  )
}
