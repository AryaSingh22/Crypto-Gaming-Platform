import { useEffect, useRef, useState } from 'react'
import { ArrowRight, CircleHelp, Clock3, Gamepad2, Play, Ticket, Trophy, X } from 'lucide-react'
import { useGame } from '@/lib/platform'
import { fmt } from '@/lib/contracts'
import RecentActivity from './RecentActivity'

export function Countdown() {
  const { state } = useGame()
  const [time, setTime] = useState(0)
  const end = state?.round.endTime,
    now = state?.now
  useEffect(() => {
    if (!end || !now) return
    const started = Date.now()
    const update = () =>
      setTime(Math.max(0, Number(end - now) - Math.floor((Date.now() - started) / 1000)))
    update()
    const t = setInterval(update, 1000)
    return () => clearInterval(t)
  }, [end, now])
  return (
    <span className="timer">
      <Clock3 />
      Next draw in{' '}
      <strong>
        {!state
          ? '—'
          : !time
            ? 'Drawing…'
            : [86400, 3600, 60, 1]
                .map(
                  (s, i) =>
                    String(Math.floor(time / s) % [100, 24, 60, 60][i]).padStart(2, '0') + 'dhms'[i],
                )
                .join(' ')}
      </strong>
    </span>
  )
}
export default function GameDashboard() {
  const { state } = useGame()
  const help = useRef<HTMLDialogElement>(null)
  const games = [
    ['coin', 'Coin Flip', 'Heads or tails', fmt(state?.min) + ' GAME min'],
    ['lottery', 'Lottery', 'Weekly draw', fmt(state?.price) + ' GAME / ticket'],
    ['duel', 'PvP Duel', 'Player vs player', fmt(state?.duelMin) + ' GAME min'],
  ]
  return (
    <>
      <section className="hero">
        <div className="heroText">
          <div className="eyebrow">
            <Trophy />
            Weekly jackpot
          </div>
          <h1>
            <i aria-hidden className="coin" />
            {fmt(state?.round.prizeAmount, 2)} <span>GAME</span>
          </h1>
          <Countdown />
          <a href="#lottery" className="primary">
            <Ticket />
            Buy tickets
            <ArrowRight />
          </a>
        </div>
      </section>
      <section>
        <div className="row heading">
          <h2>
            <Gamepad2 />
            Game lobby
          </h2>
          <button className="quiet" onClick={() => help.current?.showModal()}>
            <CircleHelp />
            How to play
          </button>
        </div>
        <div className="grid">
          {games.map(([id, name, description, limit]) => (
            <a className="game" href={'#' + id} key={id}>
              <div className={'art ' + id} role="img" aria-label={name + ' pixel art'} />
              <div className="row gameText">
                <div>
                  <h3>{name}</h3>
                  <small>
                    {description}
                    <em /> {limit}
                  </small>
                </div>
                <span className="play">
                  <Play fill="currentColor" />
                </span>
              </div>
            </a>
          ))}
        </div>
      </section>
      <RecentActivity />
      <dialog ref={help} aria-label="How to play">
        <section className="stack">
          <div className="row">
            <h2>How to play</h2>
            <button aria-label="Close" onClick={() => help.current?.close()}>
              <X />
            </button>
          </div>
          <h3>1. Pick a wallet</h3>
          <p>
            Connect a browser wallet on Anvil or choose a funded local player. GAME and ETH here are test
            tokens with no cash value.
          </p>
          <h3>2. Choose a game</h3>
          <p>
            Lottery tickets are open to everyone. Mint a Game Pass to flip a coin or duel a second
            player.
          </p>
          <h3>3. Confirm and check the result</h3>
          <p>
            Spending GAME may require an approval first. Anvil signs for local players automatically. A
            local test oracle settles bets and the weekly draw. All players share the same temporary
            chain.
          </p>
          <button className="primary" onClick={() => help.current?.close()}>
            Got it
          </button>
        </section>
      </dialog>
    </>
  )
}
