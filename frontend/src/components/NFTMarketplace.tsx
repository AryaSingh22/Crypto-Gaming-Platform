import { useState } from 'react'
import { encodeFunctionData } from 'viem'
import { amount, fmt, market, pass, same, short, tiers } from '@/lib/contracts'
import { Action, useGame, useLive } from '@/lib/platform'
import { Amount, Result } from './GameSection'
import { useOwned } from './PassSection'

export default function NFTMarketplace() {
  const { state, address, send } = useGame()
  const [value, change] = useState('500')
  const [id, setId] = useState('')
  const [hours, duration] = useState('0')
  const owned = useOwned()
  const nft = owned.data?.find((p) => String(p.id) === id)?.id ?? owned.data?.[0]?.id
  const price = amount(value)
  const offers = useLive('market', async () => {
    const events = state?.events ?? []
    const closed = new Set(
      events.flatMap((e) =>
        ['ListingSold', 'ListingCancelled', 'AuctionEnded'].includes(e.eventName) &&
        'listingId' in e.args
          ? [e.args.listingId]
          : [],
      ),
    )
    const listings = await Promise.all(
      events.flatMap((e) =>
        e.eventName === 'ListingCreated' && !closed.has(e.args.listingId)
          ? [market.read.getListing([e.args.listingId])]
          : [],
      ),
    )
    const items = await Promise.all(
      listings
        .filter((l) => l.status === 0)
        .map(async (l) => ({ ...l, tier: await pass.read.tierOf([l.tokenId]) })),
    )
    const [royalty, fee, refund] = await Promise.all([
      market.read.royaltyFee(),
      market.read.marketplaceFee(),
      address ? market.read.pendingReturns([address]) : 0n,
    ])
    return { items, refund, fees: (royalty + fee) / 100 }
  })
  return (
    <div className="split">
      <section className="panel stack">
        <h2>Marketplace</h2>
        <p>
          Trade Game Pass NFTs in GAME. The seller pays {offers.data?.fees ?? '—'}% in combined fees.
        </p>
        <Result error={offers.isError}>
          {!!offers.data?.refund && (
            <Action
              onClick={() =>
                send({
                  to: market.address,
                  data: encodeFunctionData({ abi: market.abi, functionName: 'withdrawReturns' }),
                  success: 'Bid refunded',
                })
              }
            >
              Recover {fmt(offers.data.refund)} GAME
            </Action>
          )}
          {!offers.data?.items.length && <p>No active listings.</p>}
          {offers.data?.items.map((l) => {
            const mine = same(l.seller, address),
              auction = l.listingType === 1,
              ended = auction && l.endTime <= (state?.now ?? 0n)
            const cost = l.currentBid ? l.currentBid + l.currentBid / 20n : l.price
            const action = ended
              ? 'endAuction'
              : mine
                ? 'cancelListing'
                : auction
                  ? 'placeBid'
                  : 'buyFixedPrice'
            const transact = () =>
              send({
                to: market.address,
                cost: mine || ended ? undefined : cost,
                data:
                  action === 'placeBid'
                    ? encodeFunctionData({
                        abi: market.abi,
                        functionName: action,
                        args: [l.listingId, cost],
                      })
                    : encodeFunctionData({ abi: market.abi, functionName: action, args: [l.listingId] }),
                success: ended
                  ? 'Auction closed'
                  : mine
                    ? 'Listing cancelled'
                    : auction
                      ? 'Bid confirmed'
                      : 'Pass purchased',
              })
            return (
              <div className="row item" key={l.listingId}>
                <div>
                  <strong>
                    {tiers[l.tier]} #{String(l.tokenId)} · {fmt(l.currentBid || l.price)} GAME
                  </strong>
                  <small>Seller · {mine ? 'You' : short(l.seller)}</small>
                  {auction && <small>Ends {new Date(Number(l.endTime) * 1000).toLocaleString()}</small>}
                </div>
                <Action
                  cost={mine || ended ? 0n : cost}
                  disabled={!ended && ((mine && !!l.currentBid) || same(l.currentBidder, address))}
                  onClick={transact}
                >
                  {ended
                    ? 'End auction'
                    : mine
                      ? l.currentBid
                        ? 'Bid received'
                        : 'Cancel listing'
                      : auction
                        ? same(l.currentBidder, address)
                          ? 'Highest bid'
                          : 'Bid ' + fmt(cost) + ' GAME'
                        : 'Buy pass'}
                </Action>
              </div>
            )
          })}
        </Result>
      </section>
      <section className="panel stack">
        <h3>Sell a pass</h3>
        <Result error={owned.isError}>
          {nft ? (
            <>
              <label>
                Pass
                <select value={String(nft)} onChange={(e) => setId(e.target.value)}>
                  {owned.data?.map((p) => (
                    <option key={p.id} value={String(p.id)}>
                      {tiers[p.tier]} #{String(p.id)}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                Sale type
                <select value={hours} onChange={(e) => duration(e.target.value)}>
                  <option value="0">Fixed price</option>
                  <option value="24">24-hour auction</option>
                  <option value="168">7-day auction</option>
                </select>
              </label>
              <Amount {...{ value, change }} label={hours === '0' ? 'Price' : 'Starting bid'} />
              <p>
                The marketplace holds your pass until sold or cancelled. Its benefits are suspended while
                listed.
              </p>
              <Action
                disabled={!price}
                onClick={() =>
                  send({
                    to: market.address,
                    nft,
                    data:
                      hours === '0'
                        ? encodeFunctionData({
                            abi: market.abi,
                            functionName: 'createFixedPriceListing',
                            args: [nft, price],
                          })
                        : encodeFunctionData({
                            abi: market.abi,
                            functionName: 'createAuction',
                            args: [nft, price, BigInt(hours) * 3600n],
                          }),
                    success: 'Pass listed',
                  })
                }
              >
                List pass
              </Action>
            </>
          ) : (
            <p>
              You need a pass in your wallet to list it. <a href="#passes">Get a Game Pass</a>
            </p>
          )}
        </Result>
      </section>
    </div>
  )
}
