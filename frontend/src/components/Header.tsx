import { Gamepad2, Layers, Store, Ticket, Trophy, Wallet } from 'lucide-react'
import { useGame } from '@/lib/platform'
import { fmt, short } from '@/lib/contracts'

const links = [
  ['lobby', 'Lobby', Gamepad2],
  ['passes', 'Game Pass', Ticket],
  ['market', 'Marketplace', Store],
  ['staking', 'Staking', Layers],
  ['ranks', 'Leaderboard', Trophy],
] as const
export default function Header({ page }: { page: string }) {
  const { account, address, online, wallet, failed } = useGame()
  return (
    <header>
      <div className="wrap bar">
        <a href="#lobby" className="brand" aria-label="Arcadia home">
          <svg viewBox="0 0 13 10" width="40" fill="currentColor" aria-hidden>
            <path
              fillRule="evenodd"
              d="M2 0h1v1H2zM10 0h1v1h-1zM3 1h1v1H3zm6 0h1v1H9zM2 3h2V2h5v1h2v1h1v1h1v3h-2V6h-1v2H3V6H2v2H0V5h1V4h1zm1 1v2h2V4zm5 0v2h2V4zM2 8h2v1h1v1H2zm7 0h2v2H8V9h1z"
            />
          </svg>
          Arcadia
        </a>
        <nav>
          {links.map(([id, name, Icon]) => (
            <a
              key={id}
              href={'#' + id}
              aria-current={
                page === id || (id === 'lobby' && ['coin', 'duel', 'lottery'].includes(page))
                  ? 'page'
                  : undefined
              }
            >
              <Icon />
              {name}
            </a>
          ))}
        </nav>
        <div className="actions">
          {account ? (
            <span className="balance">{fmt(account.balance, 2)} GAME</span>
          ) : (
            <span className="network">
              <i className={online ? 'dot' : 'dot off'} />
              {failed ? 'Offline' : 'Anvil'}
              <span>Local</span>
            </span>
          )}
          <button className="primary" onClick={wallet}>
            <Wallet />
            {address ? short(address) : 'Connect wallet'}
          </button>
        </div>
      </div>
    </header>
  )
}
