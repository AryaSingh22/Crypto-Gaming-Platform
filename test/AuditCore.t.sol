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
    function test_CallbackGas() public {
        vm.prank(a); flip.placeBet(ICoinFlip.Side.Heads,100e18); uint256 r=flip.getBet(1).requestId;
        uint256[] memory w=new uint256[](1); w[0]=2; vm.prank(address(vrf)); uint256 g=gasleft(); flip.rawFulfillRandomWords(r,w); emit log_named_uint("coinflip win gas (limit 400000)",g-gasleft());
        vm.prank(a); pvp.createBet(100e18,PvPBetting.BetType.CoinFlip,"",0,true); vm.prank(b); pvp.acceptBet(1,false);
        r=pvp.getBet(1).vrfRequestId; vm.prank(address(vrf)); g=gasleft(); pvp.rawFulfillRandomWords(r,w); emit log_named_uint("pvp gas (limit 300000)",g-gasleft());
        Lottery.PrizeDistribution memory d=Lottery.PrizeDistribution(4000,2500,1500,1000,1000); lot.setPrizeDistribution(d);
        vm.prank(a); lot.buyTickets(10); vm.warp(block.timestamp+8 days); lot.drawLottery(); r=lot.getCurrentLottery().vrfRequestId;
        vm.prank(address(vrf)); g=gasleft(); lot.rawFulfillRandomWords(r,w); emit log_named_uint("lottery gas (limit 500000)",g-gasleft());
    }
    function test_Uint96TruncationUnreachable() public view { assertGt(uint256(type(uint96).max), t.MAX_SUPPLY()); }
}
