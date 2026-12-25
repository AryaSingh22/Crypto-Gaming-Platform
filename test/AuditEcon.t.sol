// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;
import "forge-std/Test.sol";
import "../src/GameToken.sol"; import "../src/GamePass.sol"; import "../src/PrizePool.sol"; import "../src/StakingPool.sol";
import "../src/Lottery.sol"; import "../src/ReferralSystem.sol"; import "../src/PassUpgrade.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
contract EconTest is Test {
    VRFCoordinatorV2_5Mock vrf; GameToken t; GamePass p; PrizePool pool; StakingPool s; Lottery lot; ReferralSystem ref; PassUpgrade up;
    address a = address(0xA11CE); address b = address(0xB0B); address c = address(0xCAFE);
    function setUp() public {
        vm.warp(1_700_000_000);
        vrf = new VRFCoordinatorV2_5Mock(0.1 ether, 1e9, 1e18); uint256 sub = vrf.createSubscription(); vrf.fundSubscription(sub, 1000 ether);
        t = new GameToken("G","G",1_000_000e18,10_000_000e18,address(this),address(this));
        p = new GamePass("P","P","u",address(0x7EA),address(this));
        pool = new PrizePool(address(t),address(this),200,address(this));
        s = new StakingPool(address(t),address(p),address(this),address(this));
        lot = new Lottery(address(vrf),sub,bytes32("k"),address(t),address(pool),address(p),address(this),50e18,address(this));
        vrf.addConsumer(sub,address(lot));
        ref = new ReferralSystem(address(t),address(p),address(this),address(this));
        ref.grantRole(ref.ACTIVITY_RECORDER_ROLE(),address(lot)); lot.setReferrals(ref); t.approve(address(ref),100_000e18);
        up = new PassUpgrade(address(t),address(p),address(s),address(this),address(this)); p.grantRole(p.UPGRADER_ROLE(),address(up));
        address[3] memory us=[a,b,c]; for(uint i;i<3;i++){ t.transfer(us[i],20_000e18); vm.startPrank(us[i]); t.approve(address(s),type(uint256).max); t.approve(address(lot),type(uint256).max); t.approve(address(up),type(uint256).max); vm.stopPrank(); }
        t.approve(address(s),type(uint256).max);
    }
    // reserve can always be topped up while users are staked, and APY drops to 0 when exhausted
    function test_ReserveCannotBeToppedUp() public {
        s.distributeRewards(1e18); // tiny reserve so that it exhausts quickly
        vm.prank(a); s.stake(1000e18,0); vm.warp(1_700_000_000+365 days);
        s.setMinStakeAmount(100e18); vm.prank(a); s.claimRewards(0); assertEq(s.rewardReserve(),0,"exhausted");
        assertEq(s.getAPY(0,GamePass.Tier.Bronze),0,"APY is 0 when reserve exhausted");
        s.distributeRewards(100_000e18); assertEq(s.rewardReserve(),100_000e18,"top-up reaches the reserve");
        assertGt(s.getAPY(0,GamePass.Tier.Bronze),0,"APY restored after top-up");
        vm.prank(a); s.claimRewards(0);
        vm.warp(1_700_000_000+730 days); assertGt(s.getPendingRewards(a,0),0,"earns rewards after top-up");
    }
    function test_DustStakerCapturesInitialFunding() public {
        vm.prank(a); s.stake(100e18,0); uint256 x=t.balanceOf(a);
        s.distributeRewards(100_000e18); // what the deploy scripts do as "fund rewards"
        vm.prank(a); s.withdraw(0);
        assertEq(t.balanceOf(a)-x,100e18,"dust staker cannot flash-capture reserve funding");
        assertEq(s.rewardReserve(),100_000e18,"funding remains in reserve");
    }
    function test_OneGoldPassBoostsManyWallets() public {
        p.adminMint(a,GamePass.Tier.Gold); address[3] memory us=[a,b,c];
        for(uint i;i<3;i++){
            vm.prank(us[i]); s.stake(100e18,4);
            uint256 expected = i == 0 ? 450e18 : 300e18;
            assertEq(s.positionWeight(us[i],0),expected,"only first wallet gets Gold boost while staked");
            if(i<2){ vm.prank(us[i]); p.transferFrom(us[i],us[i+1],1);}
        }
        vm.warp(block.timestamp+365 days);
        vm.prank(a); s.withdraw(0);
        assertEq(s.passBoundTo(1),address(0),"pass unbound after position withdrawn");
        vm.prank(c); s.stake(100e18,4);
        assertEq(s.positionWeight(c,1),450e18,"new owner gets boost once previous stake ends");
    }
    function test_PauseBreaksLock() public {
        vm.prank(a); s.stake(100e18,4); vm.prank(b); s.stake(100e18,0); s.distributeRewards(1000e18); s.pause();
        vm.prank(a); vm.expectRevert(StakingPool.StakeStillLocked.selector); s.emergencyWithdraw(0);
        uint256 x=t.balanceOf(b); vm.prank(b); s.emergencyWithdraw(0);
        assertEq(t.balanceOf(b)-x,100e18,"unlocked staker exits with principal only on day 0");
    }
    // Lottery takes a 10% treasury fee and caps referral payouts by that fee => no risk-free arbitrage
    function test_LotteryReferralArbitrage() public {
        p.adminMint(a,GamePass.Tier.Gold); vm.prank(a); ref.registerWithReferral("","A");
        address[5] memory z; for(uint i;i<5;i++){ z[i]=address(uint160(0x9000+i)); vm.prank(a); t.transfer(z[i],1000*1e18); }
        for(uint i;i<5;i++){ vm.startPrank(z[i]); ref.registerWithReferral("A",string(abi.encodePacked("Z",bytes1(uint8(65+i))))); t.approve(address(lot),type(uint256).max); lot.buyTickets(20); vm.stopPrank(); }
        uint256 before=20_000e18; vm.warp(block.timestamp+7 days); lot.drawLottery(); uint256 r=lot.getCurrentLottery().vrfRequestId; vrf.fulfillRandomWords(r,address(lot));
        (address[] memory w,)=lot.getRoundWinners(1); for(uint i;i<w.length;i++){ vm.prank(w[i]); try lot.claimPrize(1) {} catch {} }
        uint256 tot=t.balanceOf(a); for(uint i;i<5;i++) tot+=t.balanceOf(z[i]);
        assertLt(tot,before,"sybil lottery loop must lose money");
        emit log_named_decimal_uint("net loss on 5000 GAME staked for one round",before-tot,18);
    }
    function test_TierRewardRateIgnored() public {
        ref.setReferralTier(0,0,10_000,0,"x"); // 100% rate at tier 0
        vm.prank(a); ref.registerWithReferral("","A"); vm.prank(b); ref.registerWithReferral("A","B");
        uint256 x=t.balanceOf(a); vm.prank(b); lot.buyTickets(1);
        assertEq(t.balanceOf(a)-x,5e18,"tier rate honored up to 10% lottery fee cap");
        uint256 x2=t.balanceOf(a); vm.prank(address(lot)); ref.recordActivity(b,ReferralSystem.ActivityType.GamePlay,50e18);
        assertEq(t.balanceOf(a)-x2,50e18,"direct recordActivity honors full 100% tier rate");
    }
    function test_UnpaidRewardsRecordedAsPaid() public {
        vm.prank(a); ref.registerWithReferral("","A"); vm.prank(b); ref.registerWithReferral("A","B");
        ref.setTreasury(address(0xDEAD1)); vm.prank(b); lot.buyTickets(1);
        ReferralSystem.ActivityRecord[] memory h=ref.getUserActivityHistory(b,1,1);
        assertEq(h[0].rewards,0,"unpaid reward must be recorded as 0");
        assertEq(ref.getUserReferralData(a).totalRewards,0);
    }
    function test_ReleasedCodeHijack() public {
        vm.prank(a); ref.registerWithReferral("","ALICE"); vm.prank(a); ref.updateReferralCode("ALICE2");
        vm.prank(b); vm.expectRevert(ReferralSystem.CodeAlreadyExists.selector); ref.registerWithReferral("","ALICE");
    }
    function test_BuyerOfPassLockedOutOfUpgrades() public {
        p.adminMint(a,GamePass.Tier.Bronze); vm.startPrank(a); up.startStakeUpgrade(1,2); p.transferFrom(a,b,1); vm.stopPrank();
        vm.warp(block.timestamp+400 days);
        vm.prank(b); vm.expectRevert(PassUpgrade.TokenNotOwned.selector); up.completeStakeUpgrade(1);
        vm.prank(b); up.instantUpgrade(1,0);
        assertEq(uint8(p.tierOf(1)),1,"buyer can upgrade transferred pass");
        uint256 aBefore=t.balanceOf(a);
        vm.prank(a); up.completeStakeUpgrade(1);
        assertEq(t.balanceOf(a)-aBefore,2000e18,"original staker recovers stake");
        assertEq(uint8(p.tierOf(1)),1,"buyer upgrade preserved");
    }
    function test_UpgradeLostIfCapHit() public {
        p.adminMint(a,GamePass.Tier.Bronze); vm.prank(a); up.startStakeUpgrade(1,2); p.adminMint(b,GamePass.Tier.Silver); p.setTierSupplyCap(GamePass.Tier.Silver,1);
        vm.warp(block.timestamp+30 days);
        uint256 aBefore=t.balanceOf(a);
        vm.prank(a); up.completeStakeUpgrade(1);
        assertEq(t.balanceOf(a)-aBefore,2000e18,"stake returned immediately even when cap hit");
        assertEq(uint8(p.tierOf(1)),0,"still bronze while cap hit");
        p.setTierSupplyCap(GamePass.Tier.Silver,2);
        vm.prank(a); up.completeStakeUpgrade(1);
        assertEq(uint8(p.tierOf(1)),1,"upgrade completes once cap opens");
        assertEq(t.balanceOf(a)-aBefore,2000e18,"stake not withdrawn twice");
        vm.prank(a); vm.expectRevert(PassUpgrade.UpgradeAlreadyCompleted.selector); up.completeStakeUpgrade(1);
    }
    function test_BurnDuringPendingUpgradeUnreachable() public {
        for(uint i;i<3;i++) p.adminMint(a,GamePass.Tier.Bronze); vm.startPrank(a); up.startStakeUpgrade(2,2);
        uint256[] memory ids=new uint256[](3); ids[0]=1; ids[1]=2; ids[2]=3; vm.expectRevert(PassUpgrade.TokenBeingUpgraded.selector); up.upgradeByBurning(ids,4); vm.stopPrank();
    }
    function test_SilverCheaperViaBronzeBurn() public {
        p.setPublicMintEnabled(true); vm.deal(a,1 ether); uint256 e=a.balance; vm.startPrank(a); uint256[] memory ids=new uint256[](3);
        for(uint i;i<3;i++){ ids[i]=p.getNextTokenId(); p.mintPass{value:0.001 ether}(a,GamePass.Tier.Bronze);} up.upgradeByBurning(ids,4); vm.stopPrank();
        assertEq(uint8(p.tierOf(ids[0])),1); assertEq(e-a.balance,0.003 ether); assertEq(p.tierPrice(GamePass.Tier.Silver),0.005 ether);
    }
    function test_SplitPurchasesLoseBonus() public {
        p.adminMint(a,GamePass.Tier.Gold); (,uint256 e4)=lot.quoteTickets(a,4); (,uint256 e20)=lot.quoteTickets(a,20); assertEq(e4,4); assertEq(e20,24);
    }
}
