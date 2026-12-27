// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@chainlink/contracts/src/v0.8/vrf/dev/libraries/VRFV2PlusClient.sol";
import "./VRFGameBase.sol";
import "./interfaces/ICoinFlip.sol";
import "./interfaces/IPrizePool.sol";
import "./GamePass.sol";

/**
 * @title CoinFlip
 * @notice Provably fair coin flip game using Chainlink VRF
 * @dev Players bet on heads or tails, outcomes determined by VRF randomness
 */
contract CoinFlip is ICoinFlip, VRFGameBase, AccessControl, Pausable {
    using SafeERC20 for IERC20;

    /// @notice Role for pausing the contract
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    
    /// @notice Role for updating game parameters
    bytes32 public constant GAME_ADMIN_ROLE = keccak256("GAME_ADMIN_ROLE");

    /// @notice VRF subscription ID
    uint256 public immutable subscriptionId;

    /// @notice VRF key hash (gas lane)
    bytes32 private immutable keyHash;

    /// @notice VRF request confirmations
    uint16 private constant REQUEST_CONFIRMATIONS = 3;

    /// @notice VRF callback gas limit
    uint32 private constant CALLBACK_GAS_LIMIT = 400000;

    /// @notice Number of random words to request
    uint32 private constant NUM_WORDS = 1;

    /// @notice Prize pool contract
    IPrizePool public immutable prizePool;

    /// @notice Game pass contract for access control
    GamePass public immutable gamePass;

    /// @notice Minimum bet amount
    uint256 public minBet;

    /// @notice Maximum bet amount
    uint256 public maxBet;

    /// @notice Total open exposure (sum of potential payouts)
    uint256 public totalOpenExposure;

    /// @notice Total gross payouts owed to settled winners whose instant payout was deferred
    uint256 public totalPendingPayouts;

    /// @notice Pending gross payout owed per bet ID if PrizePool payout failed during callback
    mapping(uint256 => uint256) public pendingPayouts;

    /// @notice Next bet ID
    uint256 public nextBetId;

    /// @notice Mapping from VRF request ID to bet ID
    mapping(uint256 => uint256) private requestIdToBetId;

    /// @notice Mapping from bet ID to bet data
    mapping(uint256 => Bet) public bets;

    /// @notice Timestamp when each bet was placed (used for VRF_REFUND_DELAY)
    mapping(uint256 => uint256) public betPlacedAt;

    /// @notice Player bet history
    mapping(address => uint256[]) public playerBets;

    /// @notice Total bets placed
    uint256 public totalBets;

    /// @notice Total volume (sum of all bet amounts)
    uint256 public totalVolume;

    /// @notice Events
    event BetPlaced(uint256 indexed betId, address indexed player, uint256 amount, Side side, uint256 requestId);
    event BetSettled(uint256 indexed betId, address indexed player, bool won, uint256 payout, uint256 randomWord);
    event PayoutDeferred(uint256 indexed betId, address indexed player, uint256 grossPayout);
    event PayoutClaimed(uint256 indexed betId, address indexed player, uint256 grossPayout);
    event BetCancelled(uint256 indexed betId, address indexed player, uint256 refund);
    event MinBetUpdated(uint256 newMinBet);
    event MaxBetUpdated(uint256 newMaxBet);
    event VRFRequestFailed(uint256 indexed requestId, uint256 indexed betId);

    /// @notice Custom errors
    error ZeroAmount();
    error InvalidBetAmount();
    error InsufficientVaultBalance();
    error ExceedsMaxExposure();
    error PrizePoolPaused();
    error NoPendingPayout();
    error NoPassRequired();
    error BetAlreadySettled();
    error BetNotFound();
    error TooEarlyToCancel();
    error NotBetOwner();
    error InvalidSide();

    /// @notice Modifier to check if caller has a pass
    modifier requiresPass() {
        if (!gamePass.hasPass(msg.sender)) revert NoPassRequired();
        _;
    }

    /**
     * @notice Constructor
     * @param vrfCoordinatorAddress Chainlink VRF Coordinator address
     * @param subscriptionId_ VRF subscription ID
     * @param keyHash_ VRF key hash
     * @param prizePoolAddress Prize pool contract address
     * @param gameTokenAddress Game token address
     * @param gamePassAddress Game pass contract address
     * @param minBetAmount Minimum bet amount
     * @param maxBetAmount Maximum bet amount
     * @param admin Admin address
     */
    constructor(
        address vrfCoordinatorAddress,
        uint256 subscriptionId_,
        bytes32 keyHash_,
        address prizePoolAddress,
        address gameTokenAddress,
        address gamePassAddress,
        uint256 minBetAmount,
        uint256 maxBetAmount,
        address admin
    ) VRFGameBase(vrfCoordinatorAddress, gameTokenAddress) {
        if (
            prizePoolAddress == address(0) ||
            gamePassAddress == address(0) ||
            admin == address(0)
        ) revert ZeroAddress();

        if (minBetAmount == 0 || maxBetAmount == 0 || maxBetAmount < minBetAmount) {
            revert InvalidBetAmount();
        }

        subscriptionId = subscriptionId_;
        keyHash = keyHash_;
        prizePool = IPrizePool(prizePoolAddress);
        gamePass = GamePass(gamePassAddress);
        minBet = minBetAmount;
        maxBet = maxBetAmount;

        // Grant roles to admin
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(PAUSER_ROLE, admin);
        _grantRole(GAME_ADMIN_ROLE, admin);

        // VRFConsumerBaseV2Plus initializes ConfirmedOwner with msg.sender;
        // propose admin immediately so the deployer does not retain coordinator-swap control.
        if (admin != msg.sender) {
            transferOwnership(admin);
        }

        // Start bet IDs at 1
        nextBetId = 1;
    }

    /**
     * @notice Place a coin flip bet
     * @param side The side to bet on (Heads or Tails)
     * @param amount Amount of tokens to bet
     */
    function placeBet(Side side, uint256 amount) external override requiresPass whenNotPaused nonReentrant {
        if (uint8(side) > uint8(Side.Tails)) revert InvalidSide();
        if (amount < minBet || amount > maxBet) revert InvalidBetAmount();
        if (prizePool.paused()) revert PrizePoolPaused();

        // Calculate potential payout (2x bet amount)
        uint256 potentialPayout = amount * 2;

        // Check vault can cover the payout, deferred payouts, and exposure limits
        uint256 vaultBalance = prizePool.getAvailableBalance();
        if (vaultBalance < potentialPayout) revert InsufficientVaultBalance();
        if (totalOpenExposure + totalPendingPayouts + potentialPayout > vaultBalance) revert ExceedsMaxExposure();

        // Transfer bet amount from player
        gameToken.safeTransferFrom(msg.sender, address(this), amount);

        // Request randomness from VRF
        uint256 requestId = s_vrfCoordinator.requestRandomWords(
            VRFV2PlusClient.RandomWordsRequest({
                keyHash: keyHash,
                subId: subscriptionId,
                requestConfirmations: REQUEST_CONFIRMATIONS,
                callbackGasLimit: CALLBACK_GAS_LIMIT,
                numWords: NUM_WORDS,
                extraArgs: VRFV2PlusClient._argsToBytes(
                    VRFV2PlusClient.ExtraArgsV1({nativePayment: false})
                )
            })
        );

        // Store bet data
        uint256 betId = nextBetId++;
        bets[betId] = Bet({
            player: msg.sender,
            amount: uint96(amount),
            side: side,
            settled: false,
            blockNumber: block.number,
            requestId: requestId
        });

        // Map request ID to bet ID and record timestamp and coordinator
        requestIdToBetId[requestId] = betId;
        betPlacedAt[betId] = block.timestamp;
        _recordVRFRequest(requestId);

        // Update exposure and stats
        totalOpenExposure += potentialPayout;
        totalBets++;
        totalVolume += amount;
        playerBets[msg.sender].push(betId);

        emit BetPlaced(betId, msg.sender, amount, side, requestId);
    }

    /**
     * @notice Chainlink VRF callback function
     * @param requestId VRF request ID
     * @param randomWords Array of random words
     */
    function fulfillRandomWords(uint256 requestId, uint256[] calldata randomWords) internal override {
        if (!_isExpectedCoordinator(requestId)) return; // Wrong or unknown coordinator

        uint256 betId = requestIdToBetId[requestId];
        if (betId == 0) return; // Invalid request ID

        Bet storage bet = bets[betId];
        if (bet.settled) return; // Already settled

        // Settle the bet
        _settleBet(betId, randomWords[0]);
    }

    /**
     * @notice Internal function to settle a bet
     * @param betId ID of the bet to settle
     * @param randomWord Random word from VRF
     */
    function _settleBet(uint256 betId, uint256 randomWord) internal {
        Bet storage bet = bets[betId];
        
        // Determine outcome (0 = Heads, 1 = Tails)
        Side outcome = Side(randomWord % 2);
        bool won = (bet.side == outcome);

        // Calculate payout
        uint256 potentialPayout = uint256(bet.amount) * 2;
        uint256 payout = won ? potentialPayout : 0;

        // Update exposure
        totalOpenExposure -= potentialPayout;

        // Mark bet as settled
        bet.settled = true;

        uint256 remainingAmount = uint256(bet.amount);
        if (won) {
            // Try instant payout via PrizePool; if paused or temporarily underfunded,
            // keep the player's stake here and record a claimable payout so the win is never lost.
            // Note: PrizePool routes the house fee to treasury, keeping the pool EV-zero by design.
            try prizePool.payout(bet.player, payout) {
                if (remainingAmount > 0) {
                    _tryTransferOrOwe(address(prizePool), remainingAmount);
                }
            } catch {
                pendingPayouts[betId] = payout;
                totalPendingPayouts += payout;
                emit PayoutDeferred(betId, bet.player, payout);
            }
        } else if (remainingAmount > 0) {
            // Return losing bet stake to prize pool, or record as owed if transfer fails
            _tryTransferOrOwe(address(prizePool), remainingAmount);
        }

        emit BetSettled(betId, bet.player, won, payout, randomWord);
    }

    /**
     * @notice Claim a deferred winning payout once the PrizePool can pay it
     * @param betId ID of the winning bet with a pending payout
     */
    function claimPayout(uint256 betId) external nonReentrant {
        uint256 payout = pendingPayouts[betId];
        if (payout == 0) revert NoPendingPayout();

        Bet storage bet = bets[betId];
        pendingPayouts[betId] = 0;
        totalPendingPayouts -= payout;

        prizePool.payout(bet.player, payout);

        uint256 stake = uint256(bet.amount);
        if (stake > 0) {
            gameToken.safeTransfer(address(prizePool), stake);
        }

        emit PayoutClaimed(betId, bet.player, payout);
    }

    /**
     * @notice Cancel an unfulfilled bet (timeout protection)
     * @param betId ID of the bet to cancel
     */
    function cancelUnfulfilled(uint256 betId) external override nonReentrant {
        Bet storage bet = bets[betId];
        
        if (bet.player == address(0)) revert BetNotFound();
        if (bet.settled) revert BetAlreadySettled();
        if (bet.player != msg.sender && !hasRole(GAME_ADMIN_ROLE, msg.sender)) {
            revert NotBetOwner();
        }
        if (block.timestamp < betPlacedAt[betId] + VRF_REFUND_DELAY) revert TooEarlyToCancel();

        // Calculate refund amount
        uint256 refundAmount = uint256(bet.amount);
        uint256 potentialPayout = refundAmount * 2;

        // Update exposure
        totalOpenExposure -= potentialPayout;

        // Mark as settled to prevent double cancellation
        bet.settled = true;

        // Refund the bet amount
        gameToken.safeTransfer(bet.player, refundAmount);

        emit BetCancelled(betId, bet.player, refundAmount);
    }

    /**
     * @notice Update minimum bet amount
     * @param newMinBet New minimum bet amount
     */
    function setMinBet(uint256 newMinBet) external onlyRole(GAME_ADMIN_ROLE) {
        if (newMinBet == 0 || newMinBet > maxBet) revert InvalidBetAmount();
        minBet = newMinBet;
        emit MinBetUpdated(newMinBet);
    }

    /**
     * @notice Update maximum bet amount
     * @param newMaxBet New maximum bet amount
     */
    function setMaxBet(uint256 newMaxBet) external onlyRole(GAME_ADMIN_ROLE) {
        if (newMaxBet == 0 || newMaxBet < minBet) revert InvalidBetAmount();
        maxBet = newMaxBet;
        emit MaxBetUpdated(newMaxBet);
    }

    /**
     * @notice Pause the contract
     */
    function pause() external onlyRole(PAUSER_ROLE) {
        _pause();
    }

    /**
     * @notice Unpause the contract
     */
    function unpause() external onlyRole(PAUSER_ROLE) {
        _unpause();
    }

    /**
     * @notice Emergency withdrawal of stuck tokens (only when paused)
     * @param to Address to send tokens to
     * @param amount Amount to withdraw
     */
    function emergencyWithdraw(address to, uint256 amount) external onlyRole(DEFAULT_ADMIN_ROLE) whenPaused {
        if (to == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        uint256 reserved = (totalOpenExposure / 2) + (totalPendingPayouts / 2) + totalOwed;
        uint256 available = gameToken.balanceOf(address(this));
        if (available < reserved || amount > available - reserved) revert InsufficientVaultBalance();

        gameToken.safeTransfer(to, amount);
    }

    /**
     * @notice Get bet information
     * @param betId ID of the bet
     * @return Bet information
     */
    function getBet(uint256 betId) external view override returns (Bet memory) {
        return bets[betId];
    }

    /**
     * @notice Get player's bet history
     * @param player Player address
     * @return Array of bet IDs
     */
    function getPlayerBets(address player) external view returns (uint256[] memory) {
        return playerBets[player];
    }

    /**
     * @notice Get player's recent bets
     * @param player Player address
     * @param limit Maximum number of bets to return
     * @return Array of bet IDs (most recent first)
     */
    function getPlayerRecentBets(address player, uint256 limit) external view returns (uint256[] memory) {
        uint256[] memory allBets = playerBets[player];
        uint256 length = allBets.length;
        uint256 returnLength = length > limit ? limit : length;
        
        uint256[] memory recentBets = new uint256[](returnLength);
        for (uint256 i = 0; i < returnLength; i++) {
            recentBets[i] = allBets[length - 1 - i];
        }
        
        return recentBets;
    }

    /**
     * @notice Get the minimum bet amount
     * @return Minimum bet amount
     */
    function getMinBet() external view override returns (uint256) {
        return minBet;
    }

    /**
     * @notice Get the maximum bet amount
     * @return Maximum bet amount
     */
    function getMaxBet() external view override returns (uint256) {
        return maxBet;
    }

    /**
     * @notice Get total open exposure
     * @return Total open exposure amount
     */
    function getTotalOpenExposure() external view override returns (uint256) {
        return totalOpenExposure;
    }

    /**
     * @notice Get game statistics
     * @return totalBetsPlaced Total number of bets placed
     * @return totalVolumeTraded Total volume traded
     * @return currentOpenExposure Current open exposure
     * @return vaultBalance Current vault balance
     */
    function getGameStats() external view returns (
        uint256 totalBetsPlaced,
        uint256 totalVolumeTraded,
        uint256 currentOpenExposure,
        uint256 vaultBalance
    ) {
        totalBetsPlaced = totalBets;
        totalVolumeTraded = totalVolume;
        currentOpenExposure = totalOpenExposure;
        vaultBalance = prizePool.getAvailableBalance();
    }

    /**
     * @notice Check if a bet can be cancelled
     * @param betId ID of the bet
     * @return Whether the bet can be cancelled
     */
    function canCancelBet(uint256 betId) external view returns (bool) {
        Bet memory bet = bets[betId];
        return bet.player != address(0) && !bet.settled && block.timestamp >= betPlacedAt[betId] + VRF_REFUND_DELAY;
    }

    /**
     * @notice Support interface detection
     */
    function supportsInterface(bytes4 interfaceId) public view virtual override(AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}