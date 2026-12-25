import {
  createPublicClient,
  formatEther,
  getContract,
  http,
  parseAbi,
  parseEther,
  type Address,
} from 'viem'
import { foundry } from 'viem/chains'
import config from '@/config/addresses.json'

export const rpc = 'http://127.0.0.1:8545'
export const chain = foundry
export const client = createPublicClient({
  chain,
  transport: http(rpc, { batch: true, retryCount: 0, timeout: 4000 }),
  pollingInterval: 500,
})
export const players: Address[] = [
  '0x70997970C51812dc3A010C7d01b50e0d17dc79C8',
  '0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC',
]
export const addresses = config.contracts as Record<keyof typeof config.contracts, Address>
export const tiers = ['Bronze', 'Silver', 'Gold']
export function fmt(v?: bigint, digits = 4) {
  if (v === undefined) return '—'
  if (v > 0n && v < 10n ** BigInt(18 - digits)) return '<' + 10 ** -digits
  return Number(formatEther(v)).toLocaleString('en-US', { maximumFractionDigits: digits })
}
export function amount(v: string) {
  return /^\d{1,48}(\.\d{0,18})?$/.test(v) ? parseEther(v) : 0n
}
export function short(v: string) {
  return v.slice(0, 6) + '…' + v.slice(-4)
}
export function same(a?: string, b?: string) {
  return !!a && a.toLowerCase() === b?.toLowerCase()
}
export const token = getContract({
  client,
  address: addresses.GameToken,
  abi: parseAbi([
    'function balanceOf(address) view returns (uint256)',
    'function allowance(address,address) view returns (uint256)',
    'function approve(address,uint256) returns (bool)',
  ]),
})
export const pass = getContract({
  client,
  address: addresses.GamePass,
  abi: parseAbi([
    'function balanceOf(address) view returns (uint256)',
    'function getHighestTier(address) view returns (uint8)',
    'function tierPrice(uint8) view returns (uint256)',
    'function tierSupply(uint8) view returns (uint256)',
    'function publicMintEnabled() view returns (bool)',
    'function mintPass(address,uint8) payable',
    'function tokenOfOwnerByIndex(address,uint256) view returns (uint256)',
    'function tierOf(uint256) view returns (uint8)',
    'function approve(address,uint256)',
    'function getApproved(uint256) view returns (address)',
    'event PassMinted(address indexed to,uint256 indexed tokenId,uint8 tier)',
  ]),
})
export const upgrade = getContract({
  client,
  address: addresses.PassUpgrade,
  abi: parseAbi([
    'function upgradePaths(uint256) view returns (uint8,uint8,uint8,uint256,uint256,uint256,bool)',
    'function instantUpgrade(uint256,uint256)',
  ]),
})
export const flip = getContract({
  client,
  address: addresses.CoinFlip,
  abi: parseAbi([
    'function placeBet(uint8,uint256)',
    'function minBet() view returns (uint256)',
    'function maxBet() view returns (uint256)',
    'function canCancelBet(uint256) view returns (bool)',
    'function cancelUnfulfilled(uint256)',
    'event BetPlaced(uint256 indexed betId,address indexed player,uint256 amount,uint8 side,uint256 requestId)',
    'event BetSettled(uint256 indexed betId,address indexed player,bool won,uint256 payout,uint256 randomWord)',
    'event BetCancelled(uint256 indexed betId,address indexed player,uint256 refund)',
  ]),
})
export const pool = getContract({
  client,
  address: addresses.PrizePool,
  abi: parseAbi([
    'function feeBps() view returns (uint16)',
    'event Payout(address indexed to,uint256 grossWin,uint256 fee,uint256 netWin)',
  ]),
})
export const lottery = getContract({
  client,
  address: addresses.Lottery,
  abi: parseAbi([
    'struct Round {uint256 startTime;uint256 endTime;uint256 totalTickets;uint256 prizeAmount;address[] winners;uint256[] winnerPrizes;bool drawn;bool prizesClaimed;uint256 vrfRequestId;}',
    'function currentRound() view returns (uint256)',
    'function getCurrentLottery() view returns (Round)',
    'function getUserTickets(address) view returns (uint256)',
    'function getRoundWinners(uint256) view returns (address[],uint256[])',
    'function ticketPrice() view returns (uint256)',
    'function quoteTickets(address,uint256) view returns (uint256,uint256)',
    'function buyTickets(uint256)',
    'function claimPrize(uint256)',
    'event TicketPurchased(uint256 indexed round,address indexed buyer,uint256 tickets,uint256 cost)',
    'event WinnersSelected(uint256 indexed round,address[] winners,uint256[] prizes)',
    'event PrizeClaimed(uint256 indexed round,address indexed winner,uint256 amount)',
  ]),
})
export const duel = getContract({
  client,
  address: addresses.PvPBetting,
  abi: parseAbi([
    'struct Bet {uint256 id;address creator;address opponent;uint256 amount;uint8 betType;uint8 status;string description;bytes32 propositionHash;address winner;uint256 createdAt;uint256 expiresAt;uint256 vrfRequestId;bool creatorSide;bool opponentSide;bytes32 resultHash;uint256 disputeDeadline;}',
    'function minBetAmount() view returns (uint256)',
    'function maxBetAmount() view returns (uint256)',
    'function platformFeeBps() view returns (uint16)',
    'function createBet(uint256,uint8,string,bytes32,bool)',
    'function getBet(uint256) view returns (Bet)',
    'function acceptBet(uint256,bool)',
    'function cancelBet(uint256)',
    'event BetCreated(uint256 indexed betId,address indexed creator,uint256 amount,uint8 betType,string description)',
    'event BetAccepted(uint256 indexed betId,address indexed opponent)',
    'event BetCompleted(uint256 indexed betId,address indexed winner,uint256 payout)',
    'event BetCancelled(uint256 indexed betId,address indexed canceller)',
  ]),
})
export const staking = getContract({
  client,
  address: addresses.StakingPool,
  abi: parseAbi([
    'struct Position {uint256 amount;uint256 lockPeriodId;uint256 startTime;uint256 unlockTime;uint256 lastRewardTime;uint256 accumulatedRewards;bool withdrawn;}',
    'function minStakeAmount() view returns (uint256)',
    'function userPositionCount(address) view returns (uint256)',
    'function getUserStake(address,uint256) view returns (Position)',
    'function getPendingRewards(address,uint256) view returns (uint256)',
    'function getAPY(uint256,uint8) view returns (uint256)',
    'function lockPeriods(uint256) view returns (uint256,uint256,bool)',
    'function lockPeriodCount() view returns (uint256)',
    'function totalStaked() view returns (uint256)',
    'function rewardReserve() view returns (uint256)',
    'function stake(uint256,uint256)',
    'function claimRewards(uint256)',
    'function withdraw(uint256)',
    'event Staked(address indexed user,uint256 indexed positionId,uint256 amount,uint256 lockPeriodId,uint256 unlockTime)',
    'event Withdrawn(address indexed user,uint256 indexed positionId,uint256 amount,uint256 rewards,bool emergency)',
    'event RewardsClaimed(address indexed user,uint256 amount)',
  ]),
})
export const market = getContract({
  client,
  address: addresses.NFTMarketplace,
  abi: parseAbi([
    'struct Listing {uint256 listingId;address seller;uint256 tokenId;uint8 listingType;uint8 status;uint256 price;uint256 currentBid;address currentBidder;uint256 startTime;uint256 endTime;uint256 bidCount;}',
    'function getListing(uint256) view returns (Listing)',
    'function createFixedPriceListing(uint256,uint256)',
    'function createAuction(uint256,uint256,uint256)',
    'function buyFixedPrice(uint256)',
    'function placeBid(uint256,uint256)',
    'function endAuction(uint256)',
    'function withdrawReturns()',
    'function pendingReturns(address) view returns (uint256)',
    'function cancelListing(uint256)',
    'function royaltyFee() view returns (uint16)',
    'function marketplaceFee() view returns (uint16)',
    'event ListingCreated(uint256 indexed listingId,address indexed seller,uint256 indexed tokenId,uint8 listingType,uint256 price,uint256 endTime)',
    'event ListingSold(uint256 indexed listingId,address indexed seller,address indexed buyer,uint256 tokenId,uint256 price)',
    'event ListingCancelled(uint256 indexed listingId)',
    'event AuctionEnded(uint256 indexed listingId,address indexed winner,uint256 winningBid)',
    'event BidPlaced(uint256 indexed listingId,address indexed bidder,uint256 amount,uint256 bidCount)',
  ]),
})
export const referrals = getContract({
  client,
  address: addresses.ReferralSystem,
  abi: parseAbi([
    'function userReferralCodes(address) view returns (string)',
    'function registerWithReferral(string,string)',
    'function getUserReferralData(address) view returns ((address referrer,uint256 totalReferrals,uint256 activeReferrals,uint256 totalRewards,uint256 totalVolume,uint256 tierLevel,uint256 registrationTime,bool isActive))',
  ]),
})
