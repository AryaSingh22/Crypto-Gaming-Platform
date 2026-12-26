// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;
import "forge-std/Test.sol";
import "../src/GameToken.sol"; import "../src/GamePass.sol"; import "../src/PrizePool.sol";
import "../src/CoinFlip.sol"; import "../src/PvPBetting.sol"; import "../src/NFTMarketplace.sol"; import "../src/Lottery.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";

contract NoReceiver { // plain contract wallet without onERC721Received
    function bid(GameToken t, NFTMarketplace m, uint256 id, uint256 a) external { t.approve(address(m), a); m.placeBid(id, a); }
    function claim(NFTMarketplace m, uint256 tokenId, address to) external { m.claimNFT(tokenId, to); }
}
contract CoreTest is Test {
    VRFCoordinatorV2_5Mock vrf; GameToken t; GamePass p; PrizePool pool; CoinFlip flip; PvPBetting pvp; NFTMarketplace m; Lottery lot;
    address a = address(0xA11CE); address b = address(0xB0B); address tre = address(0x7EA);
    event RandomWordsFulfilled(uint256 indexed requestId, uint256 outputSeed, uint256 indexed subId, uint96 payment, bool nativePayment, bool success, bool onlyPremium);
    function setUp() public {
        vrf = new VRFCoordinatorV2_5Mock(0.1 ether, 1e9, 1e18); uint256 sub = vrf.createSubscription(); vrf.fundSubscription(sub, 1000 ether);
        t = new GameToken("G","G",1_000_000e18,10_000_000e18,address(this),address(this));
        p = new GamePass("P","P","u",tre,address(this));
        pool = new PrizePool(address(t),tre,200,address(this));
        flip = new CoinFlip(address(vrf),sub,bytes32("k"),address(pool),address(t),address(p),10e18,1000e18,address(this));
        pvp = new PvPBetting(address(vrf),sub,bytes32("k"),address(t),address(p),tre,1,1000e18,address(this));
        m = new NFTMarketplace(address(t),address(p),tre,address(this));
        lot = new Lottery(address(vrf),sub,bytes32("k"),address(t),address(pool),address(p),tre,50e18,address(this));
        vrf.addConsumer(sub,address(flip)); vrf.addConsumer(sub,address(pvp)); vrf.addConsumer(sub,address(lot));
        pool.authorizeGame(address(flip),true); t.approve(address(pool),200_000e18); pool.deposit(200_000e18);
        p.adminMint(a,GamePass.Tier.Bronze); p.adminMint(b,GamePass.Tier.Bronze);
        t.transfer(a,50_000e18); t.transfer(b,50_000e18);
        vm.startPrank(a); t.approve(address(flip),type(uint256).max); t.approve(address(pvp),type(uint256).max); t.approve(address(m),type(uint256).max); t.approve(address(lot),type(uint256).max); vm.stopPrank();
        vm.startPrank(b); t.approve(address(flip),type(uint256).max); t.approve(address(pvp),type(uint256).max); t.approve(address(m),type(uint256).max); t.approve(address(lot),type(uint256).max); vm.stopPrank();
    }
    function _ful(uint256 id, address c, uint256 w) internal { uint256[] memory ws = new uint256[](1); ws[0]=w; vrf.fulfillRandomWordsWithOverride(id,c,ws); }
    function _settled(uint256 id) internal view returns (bool) { return flip.getBet(id).settled; }

    // Pausing PrizePool blocks new bets and defers in-flight wins instead of voiding them
    function test_PausedPool_WinsVoided_LossesSettle() public {
        pool.pause();
        vm.prank(a); vm.expectRevert(CoinFlip.PrizePoolPaused.selector); flip.placeBet(ICoinFlip.Side.Heads,100e18);
        pool.unpause();
        vm.startPrank(a); flip.placeBet(ICoinFlip.Side.Heads,100e18); flip.placeBet(ICoinFlip.Side.Heads,100e18); vm.stopPrank();
        uint256 r1 = flip.getBet(1).requestId; uint256 r2 = flip.getBet(2).requestId;
        pool.pause();
        _ful(r1,address(flip),2); // win during pause -> settled with deferred payout
        _ful(r2,address(flip),1); // loss during pause -> settled
        assertTrue(_settled(1),"win settled with deferred payout"); assertTrue(_settled(2),"loss settled");
        assertEq(flip.pendingPayouts(1),200e18,"gross win reserved");
        assertEq(flip.totalPendingPayouts(),200e18,"pending payout tracked");
        vm.roll(block.number+200); vm.prank(a); vm.expectRevert(CoinFlip.BetAlreadySettled.selector); flip.cancelUnfulfilled(1);
        pool.unpause();
        uint256 bal=t.balanceOf(a); flip.claimPayout(1);
        assertEq(t.balanceOf(a)-bal,196e18,"winner receives full net payout, not just stake");
        assertEq(t.balanceOf(tre),4e18,"treasury receives fee");
        assertEq(flip.pendingPayouts(1),0,"pending payout cleared");
        assertEq(flip.totalPendingPayouts(),0,"total pending cleared");
    }
    // Intentional design: PrizePool routes the 2% fee directly to treasury, so the vault itself is EV-zero
    function test_PoolHasZeroEdge() public {
        uint256 s=t.balanceOf(address(pool));
        vm.startPrank(a); flip.placeBet(ICoinFlip.Side.Heads,1000e18); flip.placeBet(ICoinFlip.Side.Heads,1000e18); vm.stopPrank();
        _ful(flip.getBet(1).requestId,address(flip),2); _ful(flip.getBet(2).requestId,address(flip),1);
        assertEq(t.balanceOf(address(pool)),s,"one win + one loss = pool unchanged"); assertEq(t.balanceOf(tre),40e18);
    }
    function test_AuctionBrickedByNonReceiver() public {
        vm.startPrank(a); p.approve(address(m),1); m.createAuction(1,10e18,1 hours); vm.stopPrank();
        NoReceiver n=new NoReceiver(); t.transfer(address(n),10e18); n.bid(t,m,1,10e18);
        uint256 sellerBefore=t.balanceOf(a);
        vm.warp(block.timestamp+2 hours);
        m.endAuction(1);
        assertEq(t.balanceOf(a)-sellerBefore,9.25e18,"seller paid immediately");
        assertEq(m.pendingNFTs(1),address(n),"NFT held in safe claim escrow");
        n.claim(m,1,b);
        assertEq(p.ownerOf(1),b,"winner claimed NFT to safe address");
        assertEq(m.pendingNFTs(1),address(0),"claim escrow cleared");
    }
    function test_AuctionClockRunsWhilePaused() public {
        uint256 t0=block.timestamp;
        vm.startPrank(a); p.approve(address(m),1); m.createAuction(1,10e18,1 hours); vm.stopPrank();
        vm.prank(b); m.placeBid(1,10e18); m.pause(); vm.warp(t0+1 hours);
        vm.expectRevert("Pausable: paused"); m.endAuction(1);
        m.unpause();
        vm.expectRevert(NFTMarketplace.AuctionNotEnded.selector); m.endAuction(1);
        vm.warp(t0+2 hours);
        m.endAuction(1);
        assertEq(p.ownerOf(1),b,"auction ends only after full unpaused duration");
    }
    function test_SellerFeeCanBeRaisedTo100AfterListing() public {
        vm.startPrank(a); p.approve(address(m),1); m.createFixedPriceListing(1,1000e18); vm.stopPrank();
        m.setRoyaltyFee(0); m.setMarketplaceFee(10000); uint256 s=t.balanceOf(a);
        vm.prank(b); m.buyFixedPrice(1);
        assertEq(t.balanceOf(a)-s,925e18,"seller receives proceeds using snapshotted 7.5% fee");
    }
    function test_DirectPassSendStuck() public {
        vm.prank(a); vm.expectRevert(NFTMarketplace.DirectTransferNotAllowed.selector); p.safeTransferFrom(a,address(m),1);
        vm.prank(a); p.transferFrom(a,address(m),1);
        m.recoverERC721(address(p),1,a);
        assertEq(p.ownerOf(1),a,"admin recovers non-safe direct transfer");
    }
    function test_PvPDrawOneWei() public {
        pvp.setTrustedProvider(address(this),true);
        uint256 amt=30; // fee = 60*250/10000 = 1 (odd)
        vm.prank(a); pvp.createBet(amt,PvPBetting.BetType.SkillBased,"",0,true); vm.prank(b); pvp.acceptBet(1,false);
        pvp.submitResult(1,bytes32(uint256(1)),address(0)); vm.warp(block.timestamp+2 hours);
        uint256 aBefore=t.balanceOf(a); uint256 bBefore=t.balanceOf(b); uint256 treBefore=t.balanceOf(tre);
        pvp.finalizeResult(1);
        assertEq(t.balanceOf(a)-aBefore,30,"creator refunded evenly");
        assertEq(t.balanceOf(b)-bBefore,30,"opponent refunded evenly");
        assertEq(t.balanceOf(tre)-treBefore,0,"odd 1-wei fee dropped");
        assertEq(t.balanceOf(address(pvp)),0,"no wei stranded");
    }
    function test_PvPProviderCanBeParticipant() public {
        pvp.setTrustedProvider(a,true);
        pvp.setTrustedProvider(b,true);
        vm.prank(a); pvp.createBet(100e18,PvPBetting.BetType.SkillBased,"",0,true); vm.prank(b); pvp.acceptBet(1,false);
        vm.prank(a); vm.expectRevert(PvPBetting.ParticipantCannotSubmitResult.selector); pvp.submitResult(1,bytes32(uint256(1)),a);
        vm.prank(b); vm.expectRevert(PvPBetting.ParticipantCannotSubmitResult.selector); pvp.submitResult(1,bytes32(uint256(1)),b);
        pvp.setTrustedProvider(address(0xCAFE),true);
        vm.prank(address(0xCAFE)); pvp.submitResult(1,bytes32(uint256(1)),a); vm.warp(block.timestamp+2 hours);
        uint256 s=t.balanceOf(a); pvp.finalizeResult(1); assertEq(t.balanceOf(a)-s,195e18);
    }
    uint256 constant COINFLIP_CALLBACK_GAS_LIMIT = 400_000;
    uint256 constant PVP_CALLBACK_GAS_LIMIT = 300_000;
    uint256 constant LOTTERY_CALLBACK_GAS_LIMIT = 500_000;

    function _coolCallbackAccounts(address player1, address player2) internal {
        vm.cool(address(flip));
        vm.cool(address(pvp));
        vm.cool(address(lot));
        vm.cool(address(pool));
        vm.cool(address(t));
        vm.cool(address(p));
        vm.cool(address(vrf));
        vm.cool(tre);
        if (player1 != address(0)) vm.cool(player1);
        if (player2 != address(0)) vm.cool(player2);
    }

    function _assertCallbackGas(
        address target,
        uint256 requestId,
        uint256 word,
        uint256 limit,
        address player1,
        address player2,
        string memory label
    ) internal returns (uint256 used) {
        uint256[] memory w = new uint256[](1);
        w[0] = word;
        _coolCallbackAccounts(player1, player2);
        vm.prank(address(vrf));
        uint256 g = gasleft();
        VRFConsumerBaseV2Plus(target).rawFulfillRandomWords(requestId, w);
        used = g - gasleft();
        uint256 maxAllowed = (limit * 75) / 100;
        emit log_named_uint(string.concat(label, " callback gas"), used);
        emit log_named_uint(string.concat(label, " 75% limit"), maxAllowed);
        assertLe(used, maxAllowed, string.concat(label, " exceeds 75% of CALLBACK_GAS_LIMIT"));
    }

    function _resetTreasury() internal {
        uint256 treBal = t.balanceOf(tre);
        if (treBal > 0) {
            vm.prank(tre);
            t.transfer(address(0xDEAD), treBal);
        }
    }

    function test_CallbackGas() public {
        // CoinFlip win (cold, empty treasury)
        vm.prank(a);
        flip.placeBet(ICoinFlip.Side.Heads, 100e18);
        _assertCallbackGas(
            address(flip),
            flip.getBet(1).requestId,
            2,
            COINFLIP_CALLBACK_GAS_LIMIT,
            a,
            address(0),
            "coinflip win"
        );
        assertTrue(flip.getBet(1).settled, "coinflip win settled");

        // CoinFlip loss (cold)
        vm.prank(a);
        flip.placeBet(ICoinFlip.Side.Heads, 100e18);
        _assertCallbackGas(
            address(flip),
            flip.getBet(2).requestId,
            1,
            COINFLIP_CALLBACK_GAS_LIMIT,
            a,
            address(0),
            "coinflip loss"
        );
        assertTrue(flip.getBet(2).settled, "coinflip loss settled");

        // CoinFlip deferred win (pool paused, cold)
        vm.prank(a);
        flip.placeBet(ICoinFlip.Side.Heads, 100e18);
        pool.pause();
        _assertCallbackGas(
            address(flip),
            flip.getBet(3).requestId,
            2,
            COINFLIP_CALLBACK_GAS_LIMIT,
            a,
            address(0),
            "coinflip deferred win"
        );
        assertEq(flip.pendingPayouts(3), 200e18, "coinflip deferred win recorded");
        pool.unpause();

        // PvP CoinFlip win (cold, empty treasury)
        _resetTreasury();
        vm.prank(a);
        pvp.createBet(100e18, PvPBetting.BetType.CoinFlip, "", 0, true);
        vm.prank(b);
        pvp.acceptBet(1, false);
        _assertCallbackGas(
            address(pvp),
            pvp.getBet(1).vrfRequestId,
            2,
            PVP_CALLBACK_GAS_LIMIT,
            a,
            b,
            "pvp win"
        );
        assertEq(uint256(pvp.getBet(1).status), uint256(PvPBetting.BetStatus.Completed), "pvp settled");

        // Lottery three-winner draw with pool and treasury shares (cold, empty treasury)
        _resetTreasury();
        address c = address(0xC0FFEE);
        p.adminMint(c, GamePass.Tier.Bronze);
        t.transfer(c, 50_000e18);
        vm.prank(c);
        t.approve(address(lot), type(uint256).max);

        Lottery.PrizeDistribution memory d = Lottery.PrizeDistribution(4000, 2500, 1500, 1000, 1000);
        lot.setPrizeDistribution(d);
        vm.prank(a);
        lot.buyTickets(1);
        vm.prank(b);
        lot.buyTickets(1);
        vm.prank(c);
        lot.buyTickets(1);
        vm.warp(block.timestamp + 8 days);
        lot.drawLottery();
        uint256 poolBefore = t.balanceOf(address(pool));
        uint256 r = lot.getCurrentLottery().vrfRequestId;
        vm.cool(c);
        _assertCallbackGas(
            address(lot),
            r,
            2,
            LOTTERY_CALLBACK_GAS_LIMIT,
            a,
            b,
            "lottery 3-winner draw"
        );
        (address[] memory winners, ) = lot.getRoundWinners(1);
        assertEq(winners.length, 3, "lottery selected 3 winners");
        assertGt(t.balanceOf(address(pool)), poolBefore, "lottery paid prize pool share");
        assertGt(t.balanceOf(tre), 0, "lottery paid treasury share");
    }
    function test_Uint96TruncationUnreachable() public view { assertGt(uint256(type(uint96).max), t.MAX_SUPPLY()); }
}
