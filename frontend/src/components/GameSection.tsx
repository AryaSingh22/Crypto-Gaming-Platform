import { useGame } from '@/lib/platform'
import { fmt } from '@/lib/contracts'

export function Amount({
  value,
  change,
  min,
  max,
  label = 'Amount',
}: {
  value: string
  change: (v: string) => void
  min?: bigint
  max?: bigint
  label?: string
}) {
  const { account } = useGame()
  return (
    <label>
      {label}{' '}
      <span className="input">
        <input
          inputMode="decimal"
          value={value}
          onChange={(e) => change(e.target.value)}
          aria-label={label}
          placeholder="0"
        />
        GAME
      </span>
      <small>
        {min !== undefined && 'Min ' + fmt(min)} {max !== undefined && ' · Max ' + fmt(max)}{' '}
        {account && ' · Balance ' + fmt(account.balance)}
      </small>
    </label>
  )
}
export function Side({ heads, choose }: { heads: boolean; choose: (v: boolean) => void }) {
  return (
    <div className="segment">
      {['Heads', 'Tails'].map((v, i) => (
        <button key={v} aria-pressed={heads === (i === 0)} onClick={() => choose(i === 0)}>
          {v}
        </button>
      ))}
    </div>
  )
}
export function Access() {
  const { account } = useGame()
  return account?.count ? (
    <small>Game Pass active</small>
  ) : (
    <small>
      A <a href="#passes">Game Pass</a> is required to play.
    </small>
  )
}
export function Result({ error, children }: { error: boolean; children: React.ReactNode }) {
  const { reload } = useGame()
  return error ? (
    <p role="alert">
      Couldn’t read contract data. <button onClick={reload}>Retry</button>
    </p>
  ) : (
    <>{children}</>
  )
}
