// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@chainlink/contracts/src/v0.8/vrf/dev/libraries/VRFV2PlusClient.sol";
import "./VRFGameBase.sol";
import "./interfaces/IPrizePool.sol";
import "./GamePass.sol";
import "./ReferralSystem.sol";

/**
 * @title Lottery
 * @notice Weekly lottery system with VRF-powered fair draws
 * @dev Users buy tickets with GAME tokens, winners determined by VRF randomness
 */
contract Lottery is VRFGameBase, AccessControl, Pausable {
    using SafeERC20 for IERC20;

    /// @notice Role for lottery administration
    bytes32 public constant LOTTERY_ADMIN_ROLE = keccak256("LOTTERY_ADMIN_ROLE");
    
    /// @notice Role for pausing the contract
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");

    /// @notice VRF subscription ID
    uint256 public immutable subscriptionId;

    /// @notice VRF key hash (gas lane)
    bytes32 private immutable keyHash;

    /// @notice VRF request confirmations
    uint16 private constant REQUEST_CONFIRMATIONS = 3;

    /// @notice VRF callback gas limit (raised from 500k so worst-case 3-winner cold draws stay under 75%)
    uint32 private constant CALLBACK_GAS_LIMIT = 600000;

    /// @notice Number of random words to request
    uint32 private constant NUM_WORDS = 1;

    /// @notice Lottery duration (1 week)
    uint256 public constant LOTTERY_DURATION = 7 days;

    /// @notice Delay after round end before anyone may call drawLottery
    uint256 public constant PERMISSIONLESS_DRAW_DELAY = 24 hours;

    /// @notice Maximum tickets per user per round
    uint256 public constant MAX_TICKETS_PER_USER = 100;

    /// @notice Prize pool for funding prizes
    IPrizePool public immutable prizePool;

    /// @notice Game pass contract for bonus entries
    GamePass public immutable gamePass;

    /// @notice Ticket price in GAME tokens
    uint256 public ticketPrice;
    ReferralSystem public referrals;
    event ReferralSkipped(address indexed player);

    function setReferrals(ReferralSystem system) external onlyRole(DEFAULT_ADMIN_ROLE) {
        referrals = system;
    }

    /// @notice Current lottery round
    uint256 public currentRound;

    /// @notice Prize distribution percentages (basis points)
    struct PrizeDistribution {
        uint16 firstPlace;    // Winner 1 percentage
        uint16 secondPlace;   // Winner 2 percentage
        uint16 thirdPlace;    // Winner 3 percentage
        uint16 prizePool;     // Back to prize pool
        uint16 treasury;      // Platform fee
    }

    /// @notice Current prize distribution
    PrizeDistribution public prizeDistribution;

    /// @notice Lottery round information
    struct LotteryRound {
        uint256 startTime;
        uint256 endTime;
        uint256 totalTickets;
        uint256 prizeAmount;
        address[] winners;
        uint256[] winnerPrizes;
        bool drawn;
        bool prizesClaimed;
        uint256 vrfRequestId;
    }

    /// @notice Mapping from round to lottery info
    mapping(uint256 => LotteryRound) public lotteryRounds;

    /// @notice Mapping from round to user ticket count
    mapping(uint256 => mapping(address => uint256)) public userTickets;

    /// @notice Mapping from round to ticket owners
    mapping(uint256 => address[]) public ticketOwners;

    /// @notice Mapping from VRF request ID to round
    mapping(uint256 => uint256) private vrfRequestToRound;

    /// @notice Timestamp when each round's VRF draw was requested
    mapping(uint256 => uint256) public drawRequestedAt;

    /// @notice Whether a round was voided after an unfulfilled VRF draw timeout
    mapping(uint256 => bool) public roundVoided;

    /// @notice Tokens each user spent on tickets in each round (exact refund if voided)
    mapping(uint256 => mapping(address => uint256)) public userSpent;

    /// @notice Treasury address
    address public treasury;

    /// @notice Events
    event LotteryStarted(uint256 indexed round, uint256 startTime, uint256 endTime);
    event TicketPurchased(uint256 indexed round, address indexed buyer, uint256 tickets, uint256 cost);
    event LotteryDrawn(uint256 indexed round, uint256 vrfRequestId);
    event DrawVoided(uint256 indexed round, uint256 vrfRequestId);
    event RefundClaimed(uint256 indexed round, address indexed player, uint256 amount);
    event WinnersSelected(uint256 indexed round, address[] winners, uint256[] prizes);
    event PrizeClaimed(uint256 indexed round, address indexed winner, uint256 amount);
    event TicketPriceUpdated(uint256 newPrice);
    event PrizeDistributionUpdated(PrizeDistribution newDistribution);

    /// @notice Custom errors
    error LotteryNotActive();
    error LotteryEnded();
    error InvalidTicketCount();
    error ExceedsMaxTickets();
    error LotteryNotEnded();
    error UnauthorizedDraw();
    error AlreadyDrawn();
    error RoundNotFound();
    error RoundAlreadyVoided();
    error DrawNotRequested();
    error TooEarlyToVoid();
    error RoundNotVoided();
    error NoRefundAvailable();
    error NotWinner();
    error PrizeAlreadyClaimed();
    error InvalidPrizeDistribution();

    /**
     * @notice Constructor
     * @param vrfCoordinatorAddress Chainlink VRF Coordinator
     * @param subscriptionId_ VRF subscription ID
     * @param keyHash_ VRF key hash
     * @param gameTokenAddress Game token address
     * @param prizePoolAddress Prize pool address
     * @param gamePassAddress Game pass address
     * @param treasuryAddress Treasury address
     * @param initialTicketPrice Initial ticket price
     * @param admin Admin address
     */
    constructor(
        address vrfCoordinatorAddress,
        uint256 subscriptionId_,
        bytes32 keyHash_,
        address gameTokenAddress,
        address prizePoolAddress,
        address gamePassAddress,
        address treasuryAddress,
        uint256 initialTicketPrice,
        address admin
    ) VRFGameBase(vrfCoordinatorAddress, gameTokenAddress) {
        if (
            prizePoolAddress == address(0) ||
            gamePassAddress == address(0) ||
            treasuryAddress == address(0) ||
            admin == address(0)
        ) revert ZeroAddress();

        subscriptionId = subscriptionId_;
        keyHash = keyHash_;
        prizePool = IPrizePool(prizePoolAddress);
        gamePass = GamePass(gamePassAddress);
        treasury = treasuryAddress;
        ticketPrice = initialTicketPrice;

        // Grant roles
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(LOTTERY_ADMIN_ROLE, admin);
        _grantRole(PAUSER_ROLE, admin);

        // VRFConsumerBaseV2Plus initializes ConfirmedOwner with msg.sender;
        // propose admin immediately so the deployer does not retain coordinator-swap control.
        if (admin != msg.sender) {
            transferOwnership(admin);
        }

        // Set default prize distribution (50%, 25%, 15%, 0%, 10% house take)
        // Ensures house take exceeds maximum referral payouts to prevent risk-free arbitrage.
        prizeDistribution = PrizeDistribution({
            firstPlace: 5000,
            secondPlace: 2500, 
            thirdPlace: 1500,
            prizePool: 0,
            treasury: 1000
        });

        // Start first lottery
        _startNewLottery();
    }

    /**
     * @notice Buy lottery tickets
     * @param ticketCount Number of tickets to buy
     */
    function buyTickets(uint256 ticketCount) external whenNotPaused nonReentrant {
        if (ticketCount == 0) revert InvalidTicketCount();
        
        LotteryRound storage round = lotteryRounds[currentRound];
        if (block.timestamp >= round.endTime) revert LotteryEnded();
        
        uint256 userCurrentTickets = userTickets[currentRound][msg.sender];
        if (userCurrentTickets + ticketCount > MAX_TICKETS_PER_USER) {
            revert ExceedsMaxTickets();
        }

        (uint256 totalCost, uint256 entries) = quoteTickets(msg.sender, ticketCount);
        
        gameToken.safeTransferFrom(msg.sender, address(this), totalCost);
        userTickets[currentRound][msg.sender] = userCurrentTickets + ticketCount;
        userSpent[currentRound][msg.sender] += totalCost;
        address[] storage owners = ticketOwners[currentRound];
        for (uint256 i; i < entries; ++i) owners.push(msg.sender);
        round.totalTickets += entries;
        round.prizeAmount += totalCost;

        if (address(referrals) != address(0)) {
            uint256 feeBudget = (totalCost * prizeDistribution.treasury) / 10000;
            try referrals.recordActivityWithFee(
                msg.sender,
                ReferralSystem.ActivityType.GamePlay,
                totalCost,
                feeBudget
            ) {} catch {
                emit ReferralSkipped(msg.sender);
            }
        }
        emit TicketPurchased(currentRound, msg.sender, ticketCount, totalCost);
    }

    /**
     * @notice Draw lottery winners (admin at round end, anyone 24 hours later)
     */
    function drawLottery() external {
        LotteryRound storage round = lotteryRounds[currentRound];
        
        if (block.timestamp < round.endTime) revert LotteryNotEnded();
        if (
            !hasRole(LOTTERY_ADMIN_ROLE, msg.sender) &&
            block.timestamp < round.endTime + PERMISSIONLESS_DRAW_DELAY
        ) {
            revert UnauthorizedDraw();
        }
        if (round.drawn || round.vrfRequestId != 0 || roundVoided[currentRound]) revert AlreadyDrawn();
        if (round.totalTickets == 0) {
            // No tickets sold, start new round
            _startNewLottery();
            return;
        }

        // Request VRF randomness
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

        round.vrfRequestId = requestId;
        vrfRequestToRound[requestId] = currentRound;
        drawRequestedAt[currentRound] = block.timestamp;
        _recordVRFRequest(requestId);

        emit LotteryDrawn(currentRound, requestId);
    }

    /**
     * @notice Void a stuck draw after VRF_REFUND_DELAY and start a new round
     * @dev Callable by anyone and works while paused; players reclaim exact spend via claimRefund
     * @param roundId Round whose draw request is unfulfilled
     */
    function voidDraw(uint256 roundId) external {
        LotteryRound storage round = lotteryRounds[roundId];
        if (round.startTime == 0) revert RoundNotFound();
        if (roundVoided[roundId]) revert RoundAlreadyVoided();
        if (round.drawn) revert AlreadyDrawn();
        if (round.vrfRequestId == 0) revert DrawNotRequested();
        if (block.timestamp < drawRequestedAt[roundId] + VRF_REFUND_DELAY) revert TooEarlyToVoid();

        roundVoided[roundId] = true;
        emit DrawVoided(roundId, round.vrfRequestId);

        _startNewLottery();
    }

    /**
     * @notice Claim exact ticket spend refunded from a voided round
     * @dev Works while paused
     * @param roundId Voided round ID
     */
    function claimRefund(uint256 roundId) external nonReentrant {
        if (!roundVoided[roundId]) revert RoundNotVoided();
        uint256 refundAmount = userSpent[roundId][msg.sender];
        if (refundAmount == 0) revert NoRefundAvailable();

        userSpent[roundId][msg.sender] = 0;
        gameToken.safeTransfer(msg.sender, refundAmount);

        emit RefundClaimed(roundId, msg.sender, refundAmount);
    }

    /**
     * @notice VRF callback to select winners
     * @param requestId VRF request ID
     * @param randomWords Random words from VRF
     */
    function fulfillRandomWords(uint256 requestId, uint256[] calldata randomWords) internal override {
        if (!_isExpectedCoordinator(requestId)) return; // Wrong or unknown coordinator

        uint256 roundId = vrfRequestToRound[requestId];
        if (roundId == 0) return; // Unknown request ID

        LotteryRound storage round = lotteryRounds[roundId];
        if (roundVoided[roundId] || round.drawn) return; // Voided or already processed

        uint256 randomWord = randomWords[0];
        _selectWinners(roundId, randomWord);
        
        round.drawn = true;
        
        // Start next lottery
        _startNewLottery();
    }

    /**
     * @notice Claim lottery prize
     * @param roundId Round to claim prize from
     */
    function claimPrize(uint256 roundId) external nonReentrant {
        LotteryRound storage round = lotteryRounds[roundId];
        
        if (!round.drawn) revert LotteryNotEnded();
        
        bool winner;
        uint256 prizeAmount;
        for (uint256 i; i < round.winners.length; ++i) {
            if (round.winners[i] == msg.sender) {
                winner = true;
                prizeAmount += round.winnerPrizes[i];
                round.winnerPrizes[i] = 0;
            }
        }
        if (!winner) revert NotWinner();
        if (prizeAmount == 0) revert PrizeAlreadyClaimed();

        // Transfer prize
        gameToken.safeTransfer(msg.sender, prizeAmount);
        
        emit PrizeClaimed(roundId, msg.sender, prizeAmount);
    }

    /**
     * @notice Set ticket price
     * @param newPrice New ticket price
     */
    function setTicketPrice(uint256 newPrice) external onlyRole(LOTTERY_ADMIN_ROLE) {
        ticketPrice = newPrice;
        emit TicketPriceUpdated(newPrice);
    }

    /**
     * @notice Set prize distribution
     * @param newDistribution New prize distribution
     */
    function setPrizeDistribution(PrizeDistribution calldata newDistribution) 
        external 
        onlyRole(LOTTERY_ADMIN_ROLE) 
    {
        if (lotteryRounds[currentRound].totalTickets > 0) revert AlreadyDrawn();
        if (newDistribution.firstPlace + newDistribution.secondPlace + 
            newDistribution.thirdPlace + newDistribution.prizePool + 
            newDistribution.treasury != 10000) {
            revert InvalidPrizeDistribution();
        }
        
        prizeDistribution = newDistribution;
        emit PrizeDistributionUpdated(newDistribution);
    }

    /**
     * @notice Set treasury address
     * @param newTreasury New treasury address
     */
    function setTreasury(address newTreasury) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newTreasury == address(0)) revert ZeroAddress();
        treasury = newTreasury;
    }

    /**
     * @notice Pause contract
     */
    function pause() external onlyRole(PAUSER_ROLE) {
        _pause();
    }

    /**
     * @notice Unpause contract
     */
    function unpause() external onlyRole(PAUSER_ROLE) {
        _unpause();
    }

    /**
     * @notice Get current lottery info
     * @return Current lottery round information
     */
    function getCurrentLottery() external view returns (LotteryRound memory) {
        return lotteryRounds[currentRound];
    }

    /**
     * @notice Get user ticket count for current round
     * @param user User address
     * @return Number of tickets owned
     */
    function getUserTickets(address user) external view returns (uint256) {
        return userTickets[currentRound][user];
    }

    /**
     * @notice Get lottery round winners
     * @param roundId Round ID
     * @return winners Winner addresses
     * @return prizes Prize amounts
     */
    function getRoundWinners(uint256 roundId) 
        external 
        view 
        returns (address[] memory winners, uint256[] memory prizes) 
    {
        LotteryRound storage round = lotteryRounds[roundId];
        return (round.winners, round.winnerPrizes);
    }

    /**
     * @notice Check whether a round's draw can be voided
     * @param roundId Round ID to check
     * @return Whether voidDraw(roundId) is currently eligible
     */
    function canVoidDraw(uint256 roundId) external view returns (bool) {
        LotteryRound storage round = lotteryRounds[roundId];
        return (
            round.startTime != 0 &&
            !roundVoided[roundId] &&
            !round.drawn &&
            round.vrfRequestId != 0 &&
            block.timestamp >= drawRequestedAt[roundId] + VRF_REFUND_DELAY
        );
    }

    /**
     * @notice Start new lottery round
     */
    function _startNewLottery() internal {
        currentRound++;
        
        LotteryRound storage newRound = lotteryRounds[currentRound];
        newRound.startTime = block.timestamp;
        newRound.endTime = block.timestamp + LOTTERY_DURATION;
        
        emit LotteryStarted(currentRound, newRound.startTime, newRound.endTime);
    }

    /**
     * @notice Select winners from ticket holders
     * @param roundId Round ID
     * @param randomWord Random number from VRF
     */
    function _selectWinners(uint256 roundId, uint256 randomWord) internal {
        LotteryRound storage round = lotteryRounds[roundId];
        address[] storage tickets = ticketOwners[roundId];
        
        if (tickets.length == 0) return;
        
        // Calculate number of winners (max 3)
        uint256 numWinners = tickets.length >= 3 ? 3 : tickets.length;
        
        round.winners = new address[](numWinners);
        round.winnerPrizes = new uint256[](numWinners);
        
        // Partial Fisher-Yates sampling. At most three iterations, no retry loop.
        uint256[3] memory selected;
        uint256 allocated;
        for (uint256 i; i < numWinners; ++i) {
            uint256 winnerIndex = uint256(keccak256(abi.encode(randomWord, i))) % (tickets.length - i);
            selected[i] = winnerIndex;
            for (uint256 j = i; j > 0; --j) {
                if (winnerIndex == selected[j - 1]) winnerIndex = tickets.length - j;
            }
            address winner = tickets[winnerIndex];
            round.winners[i] = winner;
            
            // Calculate prize amount
            uint256 prizePercentage;
            if (i == 0) prizePercentage = prizeDistribution.firstPlace;
            else if (i == 1) prizePercentage = prizeDistribution.secondPlace;
            else prizePercentage = prizeDistribution.thirdPlace;
            
            uint256 prizeAmount = (round.prizeAmount * prizePercentage) / 10000;
            allocated += prizeAmount;
            round.winnerPrizes[i] = prizeAmount;
        }
        
        // Distribute remaining funds
        uint256 prizePoolShare = (round.prizeAmount * prizeDistribution.prizePool) / 10000;
        uint256 treasuryShare = (round.prizeAmount * prizeDistribution.treasury) / 10000;
        
        // Unfilled places and rounding dust go to first place.
        round.winnerPrizes[0] += round.prizeAmount - allocated - prizePoolShare - treasuryShare;
        if (prizePoolShare > 0) {
            _tryTransferOrOwe(address(prizePool), prizePoolShare);
        }
        
        if (treasuryShare > 0) {
            _tryTransferOrOwe(treasury, treasuryShare);
        }
        
        emit WinnersSelected(roundId, round.winners, round.winnerPrizes);
    }

    /// @notice Single source of truth for the checkout total and bonus entries.
    function quoteTickets(address user, uint256 count) public view returns (uint256 cost, uint256 entries) {
        cost = count * ticketPrice;
        entries = count;
        if (!gamePass.hasPass(user)) return (cost, entries);
        GamePass.Tier tier = gamePass.getHighestTier(user);
        uint256 discount = tier == GamePass.Tier.Gold ? 500 : tier == GamePass.Tier.Silver ? 300 : 100;
        cost = cost * (10000 - discount) / 10000;
        if (tier == GamePass.Tier.Gold) entries += count / 5;
        else if (tier == GamePass.Tier.Silver) entries += count / 10;
    }

    /**
     * @notice Support interface detection
     */
    function supportsInterface(bytes4 interfaceId) public view virtual override(AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}