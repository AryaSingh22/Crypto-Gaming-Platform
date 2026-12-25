import { useState } from 'react'
import { Activity, Trophy } from 'lucide-react'
import { useGame, type Event } from '@/lib/platform'
import { fmt, short, same, tiers } from '@/lib/contracts'

function entry(e: Event) {
  switch (e.eventName) {
    case 'BetPlaced':
      return [e.args.player, 'Coin Flip', 'Placed', e.args.amount] as const
    case 'BetSettled':
      return [e.args.player, 'Coin Flip', e.args.won ? 'Won' : 'Lost', e.args.payout] as const
    case 'BetCreated':
      return [e.args.creator, 'PvP Duel', 'Opened', e.args.amount] as const
    case 'BetCompleted':
      return [e.args.winner, 'PvP Duel', 'Won', e.args.payout] as const
    case 'TicketPurchased':
      return [
        e.args.buyer,
        'Lottery',
        String(e.args.tickets) + ' ticket' + (e.args.tickets === 1n ? '' : 's'),
        e.args.cost,
      ] as const
    case 'PrizeClaimed':
      return [e.args.winner, 'Lottery', 'Claimed', e.args.amount] as const
    case 'Staked':
      return [e.args.user, 'Staking', 'Staked', e.args.amount] as const
    case 'RewardsClaimed':
      return [e.args.user, 'Staking', 'Claimed', e.args.amount] as const
    case 'Withdrawn':
      return [e.args.user, 'Staking', 'Withdrawn', e.args.amount] as const
    case 'PassMinted':
      return [e.args.to, 'Game Pass', 'Minted', tiers[e.args.tier] + ' #' + e.args.tokenId] as const
    case 'ListingCreated':
      return [e.args.seller, 'Marketplace', 'Listed', e.args.price] as const
    case 'ListingSold':
      return [e.args.buyer, 'Marketplace', 'Bought', e.args.price] as const
    case 'BidPlaced':
      return [e.args.bidder, 'Marketplace', 'Bid', e.args.amount] as const
  }
}
export default function RecentActivity({ ranks = false }: { ranks?: boolean }) {
  const { address, state } = useGame()
  const [mine, setMine] = useState(false)
  const [limit, setLimit] = useState(6)
  const payouts = new Map(
    state?.events.flatMap((e) =>
      e.eventName === 'Payout' ? [[e.transactionHash, e.args.netWin] as const] : [],
    ),
  )
  const rows =
    state?.events.flatMap((e) => {
      const row = entry(e)
      if (!row || (mine && !same(address, row[0]))) return []
      const [actor, game, result, amount] = row
      const paid =
        e.eventName === 'BetSettled' && e.args.won ? payouts.get(e.transactionHash) : undefined
      return [
        {
          actor,
          game,
          result,
          amount: paid ?? amount,
          block: e.blockNumber,
          key: e.transactionHash + '-' + e.logIndex,
        },
      ]
    }) ?? []
  if (ranks) {
    const scores = new Map<string, bigint>()
    for (const row of rows)
      if (
        (row.result === 'Won' || (row.game === 'Lottery' && row.result === 'Claimed')) &&
        typeof row.amount === 'bigint'
      )
        scores.set(row.actor, (scores.get(row.actor) ?? 0n) + row.amount)
    return (
      <section className="panel stack">
        <h2>
          <Trophy />
          Leaderboard
        </h2>
        <p>Game payouts and claimed lottery prizes in this Anvil session.</p>
        {!scores.size && (
          <p>
            No winners yet. <a href="#coin">Play Coin Flip</a>
          </p>
        )}
        {[...scores]
          .sort((a, b) => Number(b[1] - a[1]))
          .map(([a, v], i) => (
            <div className="row item" key={a}>
              <strong>
                #{i + 1}　{short(a)}
              </strong>
              <b>{fmt(v)} GAME</b>
            </div>
          ))}
      </section>
    )
  }
  return (
    <section>
      <div className="row heading">
        <h2>
          <Activity />
          Live activity
        </h2>
        {address && (
          <button className="quiet" onClick={() => setMine(!mine)}>
            {mine ? 'Show everyone' : 'My activity'}
          </button>
        )}
      </div>
      <div className="table">
        <div className="tr labels">
          <span>Player</span>
          <span>Activity</span>
          <span>Amount / NFT</span>
          <span>Result</span>
          <span>Block</span>
        </div>
        {rows.slice(0, limit).map(({ actor, game, result, amount, block, key }) => (
          <div className="tr" key={key}>
            <span className="player">
              <i style={{ backgroundColor: actor.slice(0, 8).replace('0x', '#') }} />
              {same(address, actor) ? 'You' : short(actor)}
            </span>
            <span>{game}</span>
            <span>{typeof amount === 'string' ? amount : fmt(amount) + ' GAME'}</span>
            <span className={result === 'Lost' ? 'loss' : ''}>{result}</span>
            <span>#{String(block)}</span>
          </div>
        ))}
        {!rows.length && <p className="empty">{state ? 'No activity yet.' : 'Waiting for Anvil…'}</p>}
        {rows.length > limit && (
          <button className="more" onClick={() => setLimit(limit + 10)}>
            Show more
          </button>
        )}
      </div>
    </section>
  )
}
