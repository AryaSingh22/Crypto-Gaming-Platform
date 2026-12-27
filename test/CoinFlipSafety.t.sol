// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "../src/GameToken.sol";
import "../src/GamePass.sol";
import "../src/PrizePool.sol";
import "../src/CoinFlip.sol";
import "../src/VRFGameBase.sol";

/// @dev Minimal ERC20 helper that can selectively block transfers to one recipient
///      or return non-standard ABI responses to exercise VRFGameBase._tryTransferOrOwe.
contract FlakyERC20 is ERC20 {
    address public blockedRecipient;
    uint8 public mode; // 0 = normal, 1 = revert, 2 = return false, 3 = return malformed word, 4 = empty return

    constructor() ERC20("Flaky", "FLK") {
        _mint(msg.sender, 1_000_000e18);
    }

    function setBlocked(address recipient, uint8 mode_) external {
        blockedRecipient = recipient;
        mode = mode_;
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        if (to == blockedRecipient && mode != 0) {
            if (mode == 1) revert("blocked transfer");
            if (mode == 2) return false;
            if (mode == 3) {
                assembly {
                    mstore(0x00, 2)
                    return(0x00, 0x20)
                }
            }
            if (mode == 4) {
                _transfer(msg.sender, to, amount);
                assembly {
                    return(0x00, 0x00)
                }
            }
        }
        return super.transfer(to, amount);
    }
}

contract CoinFlipSafetyTest is Test {
    VRFCoordinatorV2_5Mock internal vrf;
    uint256 internal sub;
    GameToken internal token;
    GamePass internal pass;
    PrizePool internal pool;
    CoinFlip internal flip;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal treasury = address(0x7EA);

    function setUp() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        vrf = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        sub = vrf.createSubscription();
        vrf.fundSubscription(sub, 100 ether);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        pass = new GamePass("P", "P", "", treasury, address(this));
        pool = new PrizePool(address(token), treasury, 200, address(this));
        flip = new CoinFlip(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(pool),
            address(token),
            address(pass),
            10e18,
            1000e18,
            address(this)
        );
        vrf.addConsumer(sub, address(flip));
        pool.authorizeGame(address(flip), true);
        token.transfer(address(pool), 100_000e18);

        address[2] memory users = [alice, bob];
        for (uint256 i = 0; i < 2; i++) {
            token.transfer(users[i], 20_000e18);
            vm.startPrank(users[i]);
            token.approve(address(flip), type(uint256).max);
            vm.stopPrank();
        }
        pass.adminMint(alice, GamePass.Tier.Bronze);
        pass.adminMint(bob, GamePass.Tier.Bronze);
    }

    function _fulfill(address coordinator, uint256 req, address consumer, uint256 word) internal {
        uint256[] memory words = new uint256[](1);
        words[0] = word;
        VRFCoordinatorV2_5Mock(coordinator).fulfillRandomWordsWithOverride(req, consumer, words);
    }

    // Flipped regression test for PocFunds test_4
    function test_4_CoinFlipEmergencyWithdrawReservesOpenStakes() public {
        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 1000e18);

        flip.pause();
        vm.expectRevert(CoinFlip.InsufficientVaultBalance.selector);
        flip.emergencyWithdraw(treasury, 1000e18);
        assertEq(token.balanceOf(address(flip)), 1000e18);

        vm.warp(block.timestamp + 48 hours);
        vm.prank(alice);
        flip.cancelUnfulfilled(1);
        assertEq(token.balanceOf(address(flip)), 0);
        assertEq(token.balanceOf(alice), 20_000e18);
    }

    // Flipped regression test for PocFunds test_5
    function test_5_CoinFlipCancelBlockedUntil48Hours() public {
        uint256 before = token.balanceOf(alice);
        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 1000e18);
        uint256 req = flip.getBet(1).requestId;

        vm.roll(block.number + 200);
        vm.prank(alice);
        vm.expectRevert(CoinFlip.TooEarlyToCancel.selector);
        flip.cancelUnfulfilled(1);

        _fulfill(address(vrf), req, address(flip), 1); // Tails, alice loses
        assertEq(token.balanceOf(alice), before - 1000e18);
        assertTrue(flip.getBet(1).settled);
    }

    function test_CallbackLossWhileTokenPausedRecordsOwedAndWithdrawWorksWhilePaused() public {
        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 500e18);
        uint256 req = flip.getBet(1).requestId;
        uint256 poolBefore = token.balanceOf(address(pool));

        token.pause();
        _fulfill(address(vrf), req, address(flip), 1); // loss

        assertTrue(flip.getBet(1).settled);
        assertEq(flip.getTotalOpenExposure(), 0);
        assertEq(flip.owed(address(pool)), 500e18);
        assertEq(flip.totalOwed(), 500e18);
        assertEq(token.balanceOf(address(flip)), 500e18);

        // Owed stake is protected from emergencyWithdraw while paused
        flip.pause();
        vm.expectRevert(CoinFlip.InsufficientVaultBalance.selector);
        flip.emergencyWithdraw(treasury, 1);

        // Unpause token only; withdrawOwed must still succeed while CoinFlip is paused and callable by anyone
        token.unpause();
        vm.prank(bob);
        flip.withdrawOwed(address(pool));

        assertEq(flip.owed(address(pool)), 0);
        assertEq(flip.totalOwed(), 0);
        assertEq(token.balanceOf(address(flip)), 0);
        assertEq(token.balanceOf(address(pool)), poolBefore + 500e18);

        vm.expectRevert(VRFGameBase.NoOwedBalance.selector);
        flip.withdrawOwed(address(pool));
    }

    function test_CallbackWinWhileTokenPausedDefersPayoutAndReservesStake() public {
        uint256 aliceBefore = token.balanceOf(alice);
        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 400e18);
        uint256 req = flip.getBet(1).requestId;
        uint256 poolBefore = token.balanceOf(address(pool));

        token.pause();
        _fulfill(address(vrf), req, address(flip), 0); // win

        assertTrue(flip.getBet(1).settled);
        assertEq(flip.pendingPayouts(1), 800e18);
        assertEq(flip.totalPendingPayouts(), 800e18);
        assertEq(flip.totalOwed(), 0);

        flip.pause();
        vm.expectRevert(CoinFlip.InsufficientVaultBalance.selector);
        flip.emergencyWithdraw(treasury, 1);

        token.unpause();
        vm.prank(bob);
        flip.claimPayout(1);

        uint256 fee = (800e18 * 200) / 10000;
        assertEq(flip.pendingPayouts(1), 0);
        assertEq(flip.totalPendingPayouts(), 0);
        assertEq(token.balanceOf(alice), aliceBefore - 400e18 + (800e18 - fee));
        assertEq(token.balanceOf(treasury), fee);
        assertEq(token.balanceOf(address(pool)), poolBefore - 800e18 + 400e18);
    }

    function test_CallbackWinStakeTransferFailureAndNonStandardResponses() public {
        FlakyERC20 flaky = new FlakyERC20();
        PrizePool flakyPool = new PrizePool(address(flaky), treasury, 200, address(this));
        CoinFlip flakyFlip = new CoinFlip(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(flakyPool),
            address(flaky),
            address(pass),
            10e18,
            1000e18,
            address(this)
        );
        vrf.addConsumer(sub, address(flakyFlip));
        flakyPool.authorizeGame(address(flakyFlip), true);
        flaky.transfer(address(flakyPool), 100_000e18);
        flaky.transfer(alice, 10_000e18);
        vm.prank(alice);
        flaky.approve(address(flakyFlip), type(uint256).max);

        // Mode 1 (revert), 2 (return false), 3 (malformed bool word) must record owed without reverting callback
        for (uint8 mode = 1; mode <= 3; mode++) {
            uint256 betId = mode;
            vm.prank(alice);
            flakyFlip.placeBet(ICoinFlip.Side.Heads, 100e18);
            uint256 req = flakyFlip.getBet(betId).requestId;

            flaky.setBlocked(address(flakyPool), mode);
            _fulfill(address(vrf), req, address(flakyFlip), 0); // win; payout succeeds, stake transfer fails

            assertTrue(flakyFlip.getBet(betId).settled);
            assertEq(flakyFlip.pendingPayouts(betId), 0);
            assertEq(flakyFlip.owed(address(flakyPool)), uint256(mode) * 100e18);
            assertEq(flakyFlip.totalOwed(), uint256(mode) * 100e18);
        }

        // Mode 4 (empty return data, USDT-style) counts as success
        vm.prank(alice);
        flakyFlip.placeBet(ICoinFlip.Side.Heads, 100e18);
        uint256 req4 = flakyFlip.getBet(4).requestId;
        flaky.setBlocked(address(flakyPool), 4);
        uint256 poolBeforeMode4 = flaky.balanceOf(address(flakyPool));
        _fulfill(address(vrf), req4, address(flakyFlip), 1); // loss
        assertEq(flaky.balanceOf(address(flakyPool)), poolBeforeMode4 + 100e18);
        assertEq(flakyFlip.totalOwed(), 300e18);

        // Unblock and flush owed stake
        flaky.setBlocked(address(0), 0);
        uint256 poolBeforeWithdraw = flaky.balanceOf(address(flakyPool));
        vm.prank(bob);
        flakyFlip.withdrawOwed(address(flakyPool));
        assertEq(flaky.balanceOf(address(flakyPool)), poolBeforeWithdraw + 300e18);
        assertEq(flakyFlip.totalOwed(), 0);
        assertEq(flaky.balanceOf(address(flakyFlip)), 0);
    }

    function test_CoordinatorSwapIgnoresWrongCoordinatorCallback() public {
        VRFCoordinatorV2_5Mock vrf2 = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        uint256 sub2 = vrf2.createSubscription();
        vrf2.fundSubscription(sub2, 100 ether);
        vrf2.addConsumer(sub2, address(flip));

        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 100e18);
        uint256 req = flip.getBet(1).requestId;
        assertEq(flip.requestCoordinator(req), address(vrf));

        // Switch coordinator to vrf2: callback from vrf2 is ignored silently
        flip.setCoordinator(address(vrf2));
        uint256[] memory words = new uint256[](1);
        words[0] = 1;
        vm.prank(address(vrf2));
        flip.rawFulfillRandomWords(req, words);

        assertFalse(flip.getBet(1).settled);
        assertEq(flip.getTotalOpenExposure(), 200e18);

        // Callback from original coordinator reverts until restored (non-virtual setCoordinator)
        vm.prank(address(vrf));
        vm.expectRevert(
            abi.encodeWithSelector(
                VRFConsumerBaseV2Plus.OnlyCoordinatorCanFulfill.selector,
                address(vrf),
                address(vrf2)
            )
        );
        flip.rawFulfillRandomWords(req, words);

        // Restoring original coordinator lets the original request settle normally
        flip.setCoordinator(address(vrf));
        _fulfill(address(vrf), req, address(flip), 1);
        assertTrue(flip.getBet(1).settled);
        assertEq(flip.getTotalOpenExposure(), 0);
    }

    function test_CancelUnfulfilledWorksWhilePausedAndLateCallbackIgnored() public {
        uint256 aliceBefore = token.balanceOf(alice);
        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 250e18);
        uint256 req = flip.getBet(1).requestId;

        flip.pause();
        vm.warp(block.timestamp + flip.VRF_REFUND_DELAY());
        assertTrue(flip.canCancelBet(1));

        vm.prank(alice);
        flip.cancelUnfulfilled(1);
        assertEq(token.balanceOf(alice), aliceBefore);
        assertTrue(flip.getBet(1).settled);
        assertEq(flip.getTotalOpenExposure(), 0);

        // Late callback after refund does nothing
        uint256 poolBefore = token.balanceOf(address(pool));
        _fulfill(address(vrf), req, address(flip), 0);
        assertEq(token.balanceOf(alice), aliceBefore);
        assertEq(token.balanceOf(address(pool)), poolBefore);
        assertEq(flip.totalPendingPayouts(), 0);
        assertEq(flip.totalOwed(), 0);
    }

    function test_EmergencyWithdrawReservesOpenDeferredAndOwed() public {
        // Bet 1: open (100e18)
        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 100e18);

        // Bet 2: deferred win (200e18)
        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 200e18);
        uint256 req2 = flip.getBet(2).requestId;
        pool.pause();
        _fulfill(address(vrf), req2, address(flip), 0);
        pool.unpause();

        // Bet 3: owed loss (300e18)
        vm.prank(alice);
        flip.placeBet(ICoinFlip.Side.Heads, 300e18);
        uint256 req3 = flip.getBet(3).requestId;
        token.pause();
        _fulfill(address(vrf), req3, address(flip), 1);
        token.unpause();

        // Send 75e18 excess directly to CoinFlip
        uint256 excess = 75e18;
        token.transfer(address(flip), excess);

        flip.pause();
        uint256 expectedReserved = 100e18 + 200e18 + 300e18;
        assertEq(flip.totalOpenExposure() / 2, 100e18);
        assertEq(flip.totalPendingPayouts() / 2, 200e18);
        assertEq(flip.totalOwed(), 300e18);
        assertEq(token.balanceOf(address(flip)), expectedReserved + excess);

        vm.expectRevert(CoinFlip.InsufficientVaultBalance.selector);
        flip.emergencyWithdraw(treasury, excess + 1);

        flip.emergencyWithdraw(treasury, excess);
        assertEq(token.balanceOf(treasury), excess);
        assertEq(token.balanceOf(address(flip)), expectedReserved);

        // Every reserved obligation can still be cleared cleanly
        flip.withdrawOwed(address(pool));
        flip.claimPayout(2);
        vm.warp(block.timestamp + 48 hours);
        vm.prank(alice);
        flip.cancelUnfulfilled(1);

        assertEq(token.balanceOf(address(flip)), 0);
        assertEq(flip.totalOpenExposure(), 0);
        assertEq(flip.totalPendingPayouts(), 0);
        assertEq(flip.totalOwed(), 0);
    }

    function test_CanCancelBetFalseForNonexistentBet() public view {
        assertFalse(flip.canCancelBet(999));
    }
}

contract CoinFlipHandler is Test {
    VRFCoordinatorV2_5Mock public vrf;
    GameToken public token;
    PrizePool public pool;
    CoinFlip public flip;
    address public treasury;
    address[] public players;
    uint256[] public betIds;

    constructor(
        VRFCoordinatorV2_5Mock vrf_,
        GameToken token_,
        PrizePool pool_,
        CoinFlip flip_,
        address treasury_,
        address[] memory players_
    ) {
        vrf = vrf_;
        token = token_;
        pool = pool_;
        flip = flip_;
        treasury = treasury_;
        players = players_;
    }

    function placeBet(uint256 playerSeed, bool heads, uint96 rawAmount) external {
        if (flip.paused() || pool.paused() || token.paused()) return;
        address player = players[playerSeed % players.length];
        uint256 amount = bound(uint256(rawAmount), flip.getMinBet(), flip.getMaxBet());
        uint256 vaultBal = pool.getAvailableBalance();
        if (
            vaultBal < amount * 2 ||
            flip.totalOpenExposure() + flip.totalPendingPayouts() + amount * 2 > vaultBal ||
            token.balanceOf(player) < amount
        ) return;

        vm.prank(player);
        flip.placeBet(heads ? ICoinFlip.Side.Heads : ICoinFlip.Side.Tails, amount);
        betIds.push(flip.nextBetId() - 1);
    }

    function fulfillBet(uint256 betSeed, uint256 word) external {
        if (betIds.length == 0) return;
        uint256 betId = betIds[betSeed % betIds.length];
        ICoinFlip.Bet memory bet = flip.getBet(betId);
        if (bet.settled) return;

        uint256[] memory words = new uint256[](1);
        words[0] = word;
        vrf.fulfillRandomWordsWithOverride(bet.requestId, address(flip), words);
    }

    function cancelBet(uint256 betSeed) external {
        if (betIds.length == 0 || token.paused()) return;
        uint256 betId = betIds[betSeed % betIds.length];
        ICoinFlip.Bet memory bet = flip.getBet(betId);
        if (bet.settled || !flip.canCancelBet(betId)) return;

        vm.prank(bet.player);
        flip.cancelUnfulfilled(betId);
    }

    function claimDeferred(uint256 betSeed) external {
        if (betIds.length == 0 || pool.paused() || token.paused()) return;
        uint256 betId = betIds[betSeed % betIds.length];
        uint256 payout = flip.pendingPayouts(betId);
        if (payout == 0 || pool.getAvailableBalance() < payout) return;

        flip.claimPayout(betId);
    }

    function withdrawOwedPool() external {
        if (token.paused() || flip.owed(address(pool)) == 0) return;
        flip.withdrawOwed(address(pool));
    }

    function togglePoolPause() external {
        if (pool.paused()) pool.unpause();
        else pool.pause();
    }

    function toggleTokenPause() external {
        if (token.paused()) token.unpause();
        else token.pause();
    }

    function toggleFlipPause() external {
        if (flip.paused()) flip.unpause();
        else flip.pause();
    }

    function warpTime(uint32 delta) external {
        vm.warp(block.timestamp + bound(uint256(delta), 0, 72 hours));
    }

    function donateExtra(uint96 rawAmount) external {
        if (token.paused()) return;
        uint256 amount = bound(uint256(rawAmount), 1, 500e18);
        if (token.balanceOf(address(this)) < amount) return;
        token.transfer(address(flip), amount);
    }

    function emergencyWithdraw(uint96 rawAmount) external {
        if (!flip.paused() || token.paused()) return;
        uint256 bal = token.balanceOf(address(flip));
        if (bal == 0) return;
        uint256 amount = bound(uint256(rawAmount), 1, bal);
        try flip.emergencyWithdraw(treasury, amount) {} catch {}
    }
}

contract CoinFlipSolvencyInvariantTest is Test {
    VRFCoordinatorV2_5Mock internal vrf;
    GameToken internal token;
    GamePass internal pass;
    PrizePool internal pool;
    CoinFlip internal flip;
    CoinFlipHandler internal handler;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal treasury = address(0x7EA);

    function setUp() public {
        vm.warp(1_700_000_000);
        vrf = new VRFCoordinatorV2_5Mock(0, 0, 1e18);
        uint256 sub = vrf.createSubscription();
        vrf.fundSubscription(sub, 100 ether);
        token = new GameToken("G", "G", 1_000_000e18, 0, address(this), address(this));
        pass = new GamePass("P", "P", "", treasury, address(this));
        pool = new PrizePool(address(token), treasury, 200, address(this));
        flip = new CoinFlip(
            address(vrf),
            sub,
            bytes32(uint256(1)),
            address(pool),
            address(token),
            address(pass),
            10e18,
            1000e18,
            address(this)
        );
        vrf.addConsumer(sub, address(flip));
        pool.authorizeGame(address(flip), true);
        token.transfer(address(pool), 200_000e18);

        address[] memory players = new address[](2);
        players[0] = alice;
        players[1] = bob;
        for (uint256 i = 0; i < players.length; i++) {
            pass.adminMint(players[i], GamePass.Tier.Bronze);
            token.transfer(players[i], 100_000e18);
            vm.prank(players[i]);
            token.approve(address(flip), type(uint256).max);
        }

        handler = new CoinFlipHandler(vrf, token, pool, flip, treasury, players);
        // Transfer admin ownership and roles used by the handler
        token.grantRole(token.PAUSER_ROLE(), address(handler));
        pool.grantRole(pool.PAUSER_ROLE(), address(handler));
        flip.grantRole(flip.PAUSER_ROLE(), address(handler));
        flip.grantRole(flip.DEFAULT_ADMIN_ROLE(), address(handler));
        token.transfer(address(handler), 50_000e18);

        targetContract(address(handler));
    }

    function invariant_BalanceCoversOpenDeferredAndOwed() public view {
        uint256 openExposure = flip.totalOpenExposure();
        uint256 pendingPayouts = flip.totalPendingPayouts();
        uint256 owedTotal = flip.totalOwed();

        assertEq(openExposure % 2, 0, "open exposure must stay even");
        assertEq(pendingPayouts % 2, 0, "pending payouts must stay even");
        assertEq(flip.owed(address(pool)), owedTotal, "only prize pool is owed in CoinFlip");

        uint256 required = (openExposure / 2) + (pendingPayouts / 2) + owedTotal;
        assertGe(token.balanceOf(address(flip)), required, "CoinFlip insolvent");
    }
}
