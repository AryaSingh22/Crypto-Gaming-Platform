import './globals.css'
import { Providers } from '@/lib/platform'

export const metadata = {
  title: 'Arcadia · On-chain arcade',
  description: 'Play games, collect passes and stake test tokens on local Anvil.',
  icons: { icon: '/token.png' },
}

export default function Layout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>
        <Providers>{children}</Providers>
      </body>
    </html>
  )
}
