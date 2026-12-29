# Arcadia · Crypto Gaming Platform

Arcadia is a local, multiplayer on-chain arcade. The product loop is to connect a test wallet, collect a Game Pass, play games with GAME, and trade or stake the assets you earn. The wallet, lobby, game history and leaderboard all use the same Anvil deployment.

**Local test environment only.** There is no cash value, live token, deposit service or public-chain deployment. The randomness coordinator is a test double, and local Anvil accounts are unlocked and shared. Use only test accounts. Restarting the launcher resets the chain.

## Run the arcade

Use Node.js 22 or later, npm, Git with the repository submodules, and Foundry with `forge` and `anvil` on PATH. Solidity 0.8.19 is selected in `foundry.toml`. From a fresh checkout, run these commands at the repository root.

```sh
git submodule update --init --recursive
npm ci
npm --prefix frontend ci
npm run dev
```

Open [localhost:3000](http://localhost:3000). First compilation can take several minutes. The launcher needs ports 8545 and 3000 free. It starts a fresh Anvil node, deploys and checks 19 contracts, initializes the lobby, runs the local randomness and lottery operator, and starts Next.js. No external keys or environment file are needed. Stop it with Ctrl+C.

For a production-mode **local preview**, use `npm run build` and then `npm start` from the root. Run a single launcher at a time. For a separate frontend process, `npm run chain` runs the chain and operator alone. Use `npm --prefix frontend run dev` in another terminal.

## Try a complete session

1. Choose **Connect wallet** and **Player 1**. Each selectable wallet starts with 50,000 GAME and test ETH. Anvil signs these local transactions automatically. A browser wallet can also connect using the injected provider with chain ID 31337, RPC `http://127.0.0.1:8545` and symbol ETH. Bring a funded development account for that option.
2. Open **Game Pass** and mint Bronze. Play Coin Flip and check the result and updated balance. You can upgrade a pass by burning GAME.
3. Create a PvP duel. In another browser tab, disconnect the shared selection if necessary and choose Player 2. Mint a pass, join the opposing side, and check both players' results.
4. List a pass in the marketplace and buy it from the other player. A listed pass is held in escrow. Auctions support bidding, closing and refunds after being outbid.
5. Stake GAME in a flexible position to try claiming and withdrawing. Fixed periods lock principal. Rewards use the multiplier at deposit and depend on the funded reserve. The rates in the interface are annualized test rates.
6. Buy lottery tickets with or without a pass. A local operator draws every seven chain days. Check past draws to claim all winnings for a round. The referral link in the footer lets players register before purchasing tickets.

The initial jackpot, two marketplace listings and open duel come from transactions by a separate demonstration account. A fresh round after the first draw starts empty. The operator uses local random bytes and the Chainlink VRF V2.5 mock. It mines a block about every ten seconds when idle. Keep the launcher running for settlement. A pending coin flip can be refunded after 48 hours.

## Verification

| Command from the root | Coverage |
| --- | --- |
| `npm test` | Foundry unit, fuzz and integration suites |
| `npm run test:rpc` | Starts its own temporary Anvil on port 8546, deploys contracts, runs sanity checks and two 35-case viem suites, then stops the node |
| `npm --prefix frontend run type-check` | Strict TypeScript |
| `npm --prefix frontend run lint` | Next.js and React lint rules |
| `npm run build` | Optimized Next.js build |
| `npm run test:browser` | Chromium interactions, balance and ownership assertions, wallet rejection and retry, mobile overflow checks |

For browser tests install Chromium once with `npx --prefix frontend playwright install chromium` or set `CHROMIUM_PATH` to a Chromium executable. Run the browser test in another terminal against a **fresh, dedicated** session at localhost:3000. It advances chain time by two weeks and restores a snapshot afterward. Concurrent player transactions during this test would be reverted. The injected-provider test uses a local EIP-1193 adapter. It does not automate a third-party extension.

## Implementation and limits

- `src/` and `test/` hold the Solidity modules and Foundry suites. `script/DeployAllLocal.s.sol` is the canonical local deployment. It writes `deployments/anvil-local.json` and `frontend/src/config/addresses.json`. Older phase manifests are unused.
- `script/local.mjs` runs the chain, seeds the games, and handles draws. `script/verify.mjs` isolates integration tests from automatic settlement.
- `frontend/src/lib/` provides typed viem contract calls, Wagmi wallet connections, indexed event history, and TanStack Query caching. Approvals use the requested amount or individual NFT. The Next.js UI is in `frontend/src/app/` and `frontend/src/components/`. Rebuild original pixel art with `cd frontend` followed by `node art.cjs`.
- The playable release focuses on the three games, pass economy, marketplace, staking, referrals and rankings. Governance, bridging, tournaments, social features, analytics, monitoring and advanced tokenomics are experimental contract modules. They have no supported public product flows. Whoever holds GDAO controls `GameFiDAO` until distributed; production handoffs must transfer the deployer's entire balance to a multisig or vesting contract (`GOVERNANCE_TOKEN_HOLDER`), enforce zero existing proposals and a 2-day execution delay after voting ends, and run `HandoffRoles.verify()` in a later block.
- Do not expose this Anvil node or publish the local launcher. Public deployment would require a separate network configuration, independently reviewed contracts and economics, a real randomness provider, protected operator infrastructure, durable indexing and appropriate compliance review.

## License

MIT
