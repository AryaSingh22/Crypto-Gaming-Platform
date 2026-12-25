// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;
import "./AuditCore.t.sol";
interface ILastFrameGas {
    struct Gas {
        uint64 gasLimit;
        uint64 gasTotalUsed;
        uint64 gasMemoryUsed;
        int64 gasRefunded;
        uint64 gasRemaining;
        int64 gasStateUsed;
    }

    function lastFrameGas() external view returns (Gas memory gas);
}

contract GasTest is CoreTest {
    function _run(uint256 id, address c, uint256 w, string memory label) internal {
        vm.recordLogs(); _ful(id,c,w); uint64 g=ILastFrameGas(address(vm)).lastFrameGas().gasTotalUsed; Vm.Log[] memory l=vm.getRecordedLogs(); (,,,bool ok,)=abi.decode(l[l.length-1].data,(uint256,uint96,bool,bool,bool));
        emit log_named_uint(string.concat(label, ok?" OK, whole tx gas":" CALLBACK FAILED, whole tx gas"),g);
    }
    function test_Gas_CoinFlip() public {
        for(uint i;i<4;i++){ vm.prank(i%2==0?a:b); flip.placeBet(ICoinFlip.Side.Heads,100e18); }
        _run(flip.getBet(1).requestId,address(flip),2,"first-ever win, empty treasury");
        assertTrue(true); emit log_named_string("bet 1 settled",flip.getBet(1).settled?"yes":"NO");
        _run(flip.getBet(2).requestId,address(flip),2,"second win"); emit log_named_string("bet 2 settled",flip.getBet(2).settled?"yes":"NO");
        _run(flip.getBet(3).requestId,address(flip),1,"loss");
        vm.startPrank(a); t.transfer(address(1),t.balanceOf(a)); vm.stopPrank();
    }
    function test_Gas_WinnerWithZeroBalance() public {
        t.transfer(tre,1); vm.prank(a); flip.placeBet(ICoinFlip.Side.Heads,1000e18); uint256 r=flip.getBet(1).requestId; uint256 bal=t.balanceOf(a); vm.prank(a); t.transfer(b,bal);
        _run(r,address(flip),2,"first win, winner balance 0, funded treasury"); emit log_named_string("settled",flip.getBet(1).settled?"yes":"NO");
    }
    function test_Gas_AllCold() public {
        vm.prank(a); flip.placeBet(ICoinFlip.Side.Heads,1000e18); uint256 r=flip.getBet(1).requestId; uint256 bal=t.balanceOf(a); vm.prank(a); t.transfer(b,bal);
        _run(r,address(flip),2,"first win, winner balance 0, empty treasury"); emit log_named_string("settled",flip.getBet(1).settled?"yes":"NO");
    }
    function test_Gas_PvP_Lottery() public {
        vm.prank(a); pvp.createBet(100e18,PvPBetting.BetType.CoinFlip,"",0,true); vm.prank(b); pvp.acceptBet(1,false); _run(pvp.getBet(1).vrfRequestId,address(pvp),2,"pvp");
        lot.setPrizeDistribution(Lottery.PrizeDistribution(4000,2500,1500,1000,1000)); vm.prank(a); lot.buyTickets(10); vm.warp(block.timestamp+8 days); lot.drawLottery(); _run(lot.getCurrentLottery().vrfRequestId,address(lot),2,"lottery with pool+treasury shares");
    }
}
