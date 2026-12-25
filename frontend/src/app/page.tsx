'use client'

import { useEffect, useState } from 'react'
import { ArrowLeft } from 'lucide-react'
import Header from '@/components/Header'
import GameDashboard from '@/components/GameDashboard'
import CoinFlipGame from '@/components/CoinFlipGame'
import PvPBetting from '@/components/PvPBetting'
import LotteryGame from '@/components/LotteryGame'
import PassSection from '@/components/PassSection'
import NFTMarketplace from '@/components/NFTMarketplace'
import StakingInterface from '@/components/StakingInterface'
import RecentActivity from '@/components/RecentActivity'
import ReferralSystem from '@/components/ReferralSystem'
import { useGame } from '@/lib/platform'

const pages = {
  lobby: GameDashboard,
  coin: CoinFlipGame,
  duel: PvPBetting,
  lottery: LotteryGame,
  passes: PassSection,
  market: NFTMarketplace,
  staking: StakingInterface,
  ranks: () => <RecentActivity ranks />,
  referrals: ReferralSystem,
}
export default function Home() {
  const [page, setPage] = useState<keyof typeof pages>('lobby')
  const { failed, reload } = useGame()
  useEffect(() => {
    const change = () => {
      const id = location.hash.slice(1)
      setPage(Object.hasOwn(pages, id) ? (id as keyof typeof pages) : 'lobby')
      window.scrollTo(0, 0)
    }
    change()
    window.addEventListener('hashchange', change)
    return () => window.removeEventListener('hashchange', change)
  }, [])
  const Page = pages[page]
  return (
    <>
      <Header page={page} />
      <main className="wrap">
        {failed && (
          <div className="warning row" role="alert">
            Local chain unavailable. Run npm run dev from the project root.
            <button onClick={reload}>Retry</button>
          </div>
        )}
        {page !== 'lobby' && (
          <a className="quiet back" href="#lobby">
            <ArrowLeft />
            Back to lobby
          </a>
        )}
        <Page />
      </main>
      <footer className="wrap row">
        <span>Arcadia · Local test tokens only · No cash value</span>
        <a href="#referrals">Referrals</a>
      </footer>
    </>
  )
}
