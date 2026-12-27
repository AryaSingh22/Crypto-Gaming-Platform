// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@chainlink/contracts/src/v0.8/vrf/dev/VRFConsumerBaseV2Plus.sol";

/**
 * @title VRFGameBase
 * @notice Shared VRF randomness safety primitives for CoinFlip, Lottery, and PvPBetting.
 * @dev Implements the owed-balance pull ledger (so callbacks never revert on token transfers),
 *      per-request coordinator binding, and the 48-hour refund delay (above Chainlink's 24h expiry).
 *      Remaining risk: the contract owner can still stop a pending result by calling the non-virtual
 *      `setCoordinator` on `VRFConsumerBaseV2Plus`, which causes the original coordinator's callback
 *      to revert and leads to a refund after `VRF_REFUND_DELAY`. After role handoff, the owner is
 *      the timelock.
 */
abstract contract VRFGameBase is VRFConsumerBaseV2Plus, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Wait period after a VRF request before refunds open (must stay above Chainlink's 24h expiry)
    uint256 public constant VRF_REFUND_DELAY = 48 hours;

    /// @notice Game token used for wagers, payouts, and refunds
    IERC20 public immutable gameToken;

    /// @notice Coordinator address that received each VRF request
    mapping(uint256 => address) public requestCoordinator;

    /// @notice Tokens owed to accounts whose transfer failed during settlement
    mapping(address => uint256) public owed;

    /// @notice Total tokens owed across all accounts
    uint256 public totalOwed;

    /// @notice Emitted when a failed settlement transfer is recorded as owed
    event OwedRecorded(address indexed account, uint256 amount);

    /// @notice Emitted when an owed balance is withdrawn to `account`
    event OwedWithdrawn(address indexed account, uint256 amount);

    /// @notice Reverted when `account` has no owed balance to withdraw
    error NoOwedBalance();

    /**
     * @param vrfCoordinatorAddress Chainlink VRF Coordinator address
     * @param gameTokenAddress ERC-20 game token address
     */
    constructor(
        address vrfCoordinatorAddress,
        address gameTokenAddress
    ) VRFConsumerBaseV2Plus(vrfCoordinatorAddress) {
        if (gameTokenAddress == address(0)) revert ZeroAddress();
        gameToken = IERC20(gameTokenAddress);
    }

    /**
     * @notice Withdraw tokens owed to `account` after a failed settlement transfer
     * @dev Callable by anyone (so contracts like PrizePool or treasury can be paid) and works while paused
     * @param account Recipient of the owed balance
     */
    function withdrawOwed(address account) external nonReentrant {
        uint256 amount = owed[account];
        if (amount == 0) revert NoOwedBalance();

        owed[account] = 0;
        totalOwed -= amount;

        gameToken.safeTransfer(account, amount);
        emit OwedWithdrawn(account, amount);
    }

    /**
     * @notice Record the active coordinator that received `requestId`
     * @param requestId VRF request ID
     */
    function _recordVRFRequest(uint256 requestId) internal {
        requestCoordinator[requestId] = address(s_vrfCoordinator);
    }

    /**
     * @notice Return true only if `requestId` was requested from `msg.sender`
     * @param requestId VRF request ID
     */
    function _isExpectedCoordinator(uint256 requestId) internal view returns (bool) {
        address recorded = requestCoordinator[requestId];
        return recorded != address(0) && msg.sender == recorded;
    }

    /**
     * @notice Attempt to transfer `amount` of `gameToken` to `to`; if it fails, record it as owed
     * @dev Uses a low-level call so token pauses or transfer reverts never revert a VRF callback
     * @param to Recipient address
     * @param amount Token amount to transfer
     * @return sent True if the transfer succeeded (or amount was zero), false if recorded as owed
     */
    function _tryTransferOrOwe(address to, uint256 amount) internal returns (bool sent) {
        if (amount == 0) return true;

        (bool ok, bytes memory data) = address(gameToken).call(
            abi.encodeCall(IERC20.transfer, (to, amount))
        );

        bool returnedTrue = data.length == 0;
        if (data.length == 32) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(data, 32))
            }
            returnedTrue = (word == bytes32(uint256(1)));
        }

        if (ok && returnedTrue) {
            return true;
        }

        owed[to] += amount;
        totalOwed += amount;
        emit OwedRecorded(to, amount);
        return false;
    }
}
