'use client'

import { createContext, useContext, useState, useEffect, useRef, type ReactNode } from 'react'
import { QueryClient, QueryClientProvider, useQuery, useQueryClient } from '@tanstack/react-query'
import {
  createConfig,
  http,
  injected,
  useAccount,
  useConnect,
  useDisconnect,
  useSendTransaction,
  useSwitchChain,
  WagmiProvider,
} from 'wagmi'
import {
  BaseError,
  createWalletClient,
  encodeFunctionData,
  parseEventLogs,
  zeroAddress,
  type Address,
  type Hex,
  type Log,
} from 'viem'
import { Wallet, X, LoaderCircle, CheckCircle2, CircleAlert, LogOut } from 'lucide-react'
import {
  chain,
  client,
  rpc,
  players,
  pass,
  token,
  lottery,
  flip,
  duel,
  staking,
  market,
  pool,
  same,
  fmt,
  short,
} from './contracts'

const config = createConfig({
  chains: [chain],
  connectors: [injected()],
  transports: { [chain.id]: http(rpc) },
  ssr: true,
})
const sources = [flip, lottery, duel, pass, staking, market, pool]
const abi = [
  ...flip.abi,
  ...lottery.abi,
  ...duel.abi,
  ...pass.abi,
  ...staking.abi,
  ...market.abi,
  ...pool.abi,
] as const

// Only fetch new blocks between polls. Reset on a local restart or snapshot revert.
let cursor: { block: bigint; hash: Hex; logs: Log[] } | undefined
async function snapshot(block: { number: bigint; hash: Hex; timestamp: bigint }) {
  const old = cursor
  if (!old || old.hash !== block.hash) {
    const append =
      old &&
      block.number > old.block &&
      (await client.getBlock({ blockNumber: old.block })).hash === old.hash
    const logs = await client.getLogs({
      address: sources.map((s) => s.address),
      fromBlock: append ? old.block + 1n : 0n,
      toBlock: block.number,
    })
    cursor = { block: block.number, hash: block.hash, logs: append ? [...old.logs, ...logs] : logs }
  }
  const [round, roundId, price, fee, min, duelMin] = await Promise.all([
    lottery.read.getCurrentLottery(),
    lottery.read.currentRound(),
    lottery.read.ticketPrice(),
    pool.read.feeBps(),
    flip.read.minBet(),
    duel.read.minBetAmount(),
  ])
  return {
    round,
    roundId,
    price,
    fee,
    min,
    duelMin,
    hash: block.hash,
    block: block.number,
    now: block.timestamp,
    events: parseEventLogs({ abi, logs: cursor!.logs }).reverse(),
  }
}
export type State = Awaited<ReturnType<typeof snapshot>>
export type Event = State['events'][number]
type Request = { to: Address; data: Hex; value?: bigint; cost?: bigint; nft?: bigint; success: string }
type Notice = { message: string; kind: 'busy' | 'ok' | 'error'; hash?: Hex }
const Context = createContext<{
  state?: State
  address?: Address
  account?: { balance: bigint; count: bigint; tier: number; eth: bigint }
  online: boolean
  failed: boolean
  wallet: () => void
  busy: boolean
  send: (tx: Request) => Promise<void>
  reload: () => void
} | null>(null)
export function useGame() {
  return useContext(Context)!
}
export function useLive<T>(key: string, read: () => Promise<T>, enabled = true) {
  const { address, online, state } = useGame()
  return useQuery({
    queryKey: ['live', key, address, state?.hash],
    queryFn: read,
    enabled: online && enabled,
    gcTime: 10000,
    staleTime: Infinity,
    placeholderData: (previous, query) =>
      online && enabled && query?.queryKey[1] === key && query.queryKey[2] === address
        ? previous
        : undefined,
  })
}
function friendly(error: unknown) {
  const reason =
    error instanceof BaseError
      ? error.shortMessage
      : error instanceof Error
        ? error.message
        : 'Transaction failed.'
  if (/rejected|denied/i.test(reason)) return 'Wallet request declined.'
  if (/insufficient funds/i.test(reason)) return 'You need test ETH for gas. Try a funded local player.'
  if (/execution reverted|reverted|execution failed/i.test(reason))
    return 'Contract rejected the action. Check your pass, funds and current game status.'
  return reason.slice(0, 180)
}

export function Providers({ children }: { children: ReactNode }) {
  const [cache] = useState(
    () =>
      new QueryClient({
        defaultOptions: { queries: { retry: false, refetchOnWindowFocus: true, staleTime: 1500 } },
      }),
  )
  return (
    <WagmiProvider config={config}>
      <QueryClientProvider client={cache}>
        <Session>{children}</Session>
      </QueryClientProvider>
    </WagmiProvider>
  )
}
function Session({ children }: { children: ReactNode }) {
  const cache = useQueryClient()
  const injectedAccount = useAccount()
  const { connectAsync, connectors, isPending } = useConnect()
  const { disconnect } = useDisconnect()
  const { switchChainAsync } = useSwitchChain()
  const { sendTransactionAsync } = useSendTransaction()
  const [player, setPlayer] = useState<Address>()
  const [notice, setNotice] = useState<Notice>()
  const [error, setError] = useState('')
  const dialog = useRef<HTMLDialogElement>(null)
  const lock = useRef(false)
  const address = injectedAccount.address ?? player
  const wrongNetwork = !!injectedAccount.address && injectedAccount.chainId !== chain.id
  const busy = notice?.kind === 'busy'
  const live = useQuery({
    queryKey: ['chain'],
    queryFn: async () => {
      const [id, block] = await Promise.all([client.getChainId(), client.getBlock()])
      if (id !== chain.id) throw Error('Expected Anvil on chain 31337.')
      const previous = cache.getQueryData<State>(['chain'])
      return previous?.hash === block.hash ? previous : snapshot(block)
    },
    refetchInterval: 2400,
  })
  const online = !!live.data && !live.isError
  const account = useQuery({
    queryKey: ['account', address, live.data?.hash],
    enabled: online && !!address,
    gcTime: 10000,
    placeholderData: (previous, query) => (query?.queryKey[1] === address ? previous : undefined),
    queryFn: async () => {
      const user = address!
      const [balance, count, tier, eth] = await Promise.all([
        token.read.balanceOf([user]),
        pass.read.balanceOf([user]),
        pass.read.getHighestTier([user]),
        client.getBalance({ address: user }),
      ])
      return { balance, count, tier, eth }
    },
  })
  useEffect(() => {
    const p = players.find((a) => a === sessionStorage.getItem('local-player'))
    if (p) setPlayer(p)
  }, [])
  useEffect(() => {
    if (!notice || busy) return
    const timer = window.setTimeout(() => setNotice(undefined), 6500)
    return () => clearTimeout(timer)
  }, [notice, busy])
  function wallet() {
    setError('')
    dialog.current?.showModal()
  }
  function select(p?: Address) {
    if (injectedAccount.isConnected) disconnect()
    setPlayer(p)
    if (p) sessionStorage.setItem('local-player', p)
    else sessionStorage.removeItem('local-player')
    dialog.current?.close()
  }
  async function connect() {
    setError('')
    try {
      if (!('ethereum' in window))
        throw Error('No browser wallet detected. Select a local player below.')
      await connectAsync({
        connector: connectors.find((c) => c.id === 'injected') ?? connectors[0],
        chainId: chain.id,
      })
      setPlayer(undefined)
      sessionStorage.removeItem('local-player')
      dialog.current?.close()
    } catch (e) {
      setError(friendly(e))
    }
  }
  async function send(tx: Request) {
    if (lock.current) return
    if (!address) return wallet()
    lock.current = true
    setNotice({ kind: 'busy', message: 'Checking transaction…' })
    let approved = false
    try {
      if (!online || (await client.getChainId()) !== chain.id)
        throw Error('Local chain unavailable. Start npm run dev in the project root.')
      const local = !injectedAccount.address && !!player
      if (!local && injectedAccount.chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      const transact = async (to: Address, data: Hex, value = 0n, approval = false) => {
        const message = approval ? 'Approve spending' : 'Confirm transaction'
        setNotice({
          kind: 'busy',
          message: local ? 'Submitting on Anvil…' : message + ' in your wallet…',
        })
        const params = { account: address, to, data, value }
        const estimate = await client.estimateGas(params)
        const request = { ...params, gas: (estimate * 125n) / 100n }
        const hash = local
          ? await createWalletClient({ chain, transport: http(rpc) }).sendTransaction(request)
          : await sendTransactionAsync({ ...request, chainId: chain.id })
        setNotice({
          kind: 'busy',
          message: approval ? 'Confirming approval…' : 'Waiting for confirmation…',
          hash,
        })
        const receipt = await client.waitForTransactionReceipt({ hash, timeout: 60000 })
        if (receipt.status !== 'success') throw Error('Transaction reverted. No action completed.')
        return hash
      }
      if (tx.cost && (await token.read.allowance([address, tx.to])) < tx.cost) {
        await transact(
          token.address,
          encodeFunctionData({ abi: token.abi, functionName: 'approve', args: [tx.to, tx.cost] }),
          0n,
          true,
        )
        approved = true
      }
      if (tx.nft && !same(await pass.read.getApproved([tx.nft]), tx.to)) {
        await transact(
          pass.address,
          encodeFunctionData({ abi: pass.abi, functionName: 'approve', args: [tx.to, tx.nft] }),
          0n,
          true,
        )
        approved = true
      }
      const hash = await transact(tx.to, tx.data, tx.value)
      await cache.invalidateQueries({ queryKey: ['chain'] })
      setNotice({ kind: 'ok', message: tx.success, hash })
    } catch (e) {
      setNotice({ kind: 'error', message: (approved ? 'Approval confirmed. ' : '') + friendly(e) })
    } finally {
      lock.current = false
    }
  }
  return (
    <Context.Provider
      value={{
        state: online ? live.data : undefined,
        address,
        account: online ? account.data : undefined,
        online,
        failed: live.isError || account.isError,
        wallet,
        busy,
        send,
        reload: () => cache.invalidateQueries(),
      }}
    >
      {wrongNetwork && (
        <div className="wrap warning row" role="alert">
          Switch your wallet to the local Anvil network to play.
          <button
            onClick={async () => {
              try {
                await switchChainAsync({ chainId: chain.id })
              } catch (e) {
                setNotice({ kind: 'error', message: friendly(e) })
              }
            }}
          >
            Switch network
          </button>
        </div>
      )}
      {children}
      <dialog
        ref={dialog}
        aria-labelledby="wallet-title"
        onClick={(e) => {
          if (e.target === e.currentTarget) dialog.current?.close()
        }}
      >
        <section className="stack">
          <div className="row">
            <h2 id="wallet-title">{address ? 'Your wallet' : 'Connect wallet'}</h2>
            <button aria-label="Close" onClick={() => dialog.current?.close()}>
              <X />
            </button>
          </div>
          <p>Local Anvil · Chain 31337 · Test funds only</p>
          {address ? (
            <>
              <code>{address}</code>
              {account.data && (account.data.eth === 0n || account.data.balance === 0n) && (
                <p>Use a local player for test ETH and GAME. Disconnect to switch accounts.</p>
              )}
              <strong>
                {fmt(account.data?.balance)} GAME · {fmt(account.data?.eth)} ETH
              </strong>
              <button className="secondary" disabled={busy} onClick={() => select()}>
                <LogOut /> Disconnect
              </button>
            </>
          ) : (
            <>
              <button className="primary" disabled={isPending} onClick={connect}>
                <Wallet />
                Use browser wallet
              </button>
              <p>
                Or try a shared, pre-funded Anvil account. Transactions are signed automatically on this
                computer.
              </p>
              {players.map((p, i) => (
                <button
                  className="secondary row"
                  key={p}
                  disabled={!online || isPending}
                  onClick={() => select(p)}
                >
                  Player {i + 1} <code>{short(p)}</code>
                </button>
              ))}
            </>
          )}
          {!online && <p>Start the local chain to use test accounts.</p>}
          {error && <p role="alert">{error}</p>}
        </section>
      </dialog>
      {notice && (
        <aside role="status" className={'toast ' + notice.kind}>
          {busy ? (
            <LoaderCircle className="spin" />
          ) : notice.kind === 'ok' ? (
            <CheckCircle2 />
          ) : (
            <CircleAlert />
          )}
          <div>
            {notice.message}
            {notice.hash && <small title={notice.hash}>Tx {short(notice.hash)}</small>}
          </div>
          {!busy && (
            <button aria-label="Dismiss" onClick={() => setNotice(undefined)}>
              <X />
            </button>
          )}
        </aside>
      )}
    </Context.Provider>
  )
}

export function Action({
  children,
  disabled = false,
  needsPass = false,
  cost = 0n,
  onClick,
}: {
  children: ReactNode
  disabled?: boolean
  needsPass?: boolean
  cost?: bigint
  onClick: () => void
}) {
  const { wallet, address, account, busy, online } = useGame()
  if (!address)
    return (
      <button className="primary" onClick={wallet}>
        <Wallet />
        Connect wallet
      </button>
    )
  if (account && needsPass && !account.count)
    return (
      <a className="primary" href="#passes">
        Get a Game Pass
      </a>
    )
  const low = account && cost > account.balance
  return (
    <button
      className="primary"
      disabled={disabled || busy || !online || !account || low}
      onClick={onClick}
    >
      {busy ? (
        <>
          <LoaderCircle className="spin" />
          Confirming…
        </>
      ) : low ? (
        'Insufficient GAME'
      ) : (
        children
      )}
    </button>
  )
}
export const viewer = (address?: Address) => address ?? zeroAddress
