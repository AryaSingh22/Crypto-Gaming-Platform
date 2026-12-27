// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "@openzeppelin/contracts/utils/Strings.sol";
import "../src/tokenomics/AdvancedTokenomics.sol";
import "../src/GameToken.sol";
import "../src/MonitoringSystem.sol";

contract AdvancedTokenomicsTest is Test {
    AdvancedTokenomics public tokenomics;
    GameToken public gameToken;
    MonitoringSystem public monitoringSystem;
    
    address public admin = address(0x1);
    address public treasury = address(0x2);
    address public lp = address(0x3);

    function setUp() public {
        vm.startPrank(admin);
        
        gameToken = new GameToken("Game Token", "GAME", 1_000_000e18, 0, admin, admin);
        monitoringSystem = new MonitoringSystem(admin);
        
        tokenomics = new AdvancedTokenomics(
            address(gameToken),
            treasury,
            lp,
            address(monitoringSystem)
        );
        
        vm.stopPrank();
    }

    function testInitialState() public view {
        assertTrue(tokenomics.hasRole(tokenomics.DEFAULT_ADMIN_ROLE(), admin));
    }

    function testPauseAndUnpauseControls() public {
        address nonAdmin = address(0x99);
        address user = address(0x42);

        bytes memory missingPauserErr = abi.encodePacked(
            "AccessControl: account ",
            Strings.toHexString(uint256(uint160(nonAdmin)), 20),
            " is missing role ",
            Strings.toHexString(uint256(tokenomics.PAUSER_ROLE()), 32)
        );

        vm.prank(nonAdmin);
        vm.expectRevert(missingPauserErr);
        tokenomics.pause();

        vm.prank(admin);
        tokenomics.pause();
        assertTrue(tokenomics.paused());

        vm.prank(admin);
        vm.expectRevert("Pausable: paused");
        tokenomics.updateTokenPrice(100);

        vm.prank(admin);
        vm.expectRevert("Pausable: paused");
        tokenomics.recordUserActivity(user, 10e18, address(0x123));

        vm.prank(admin);
        vm.expectRevert("Pausable: paused");
        tokenomics.executeBuyback();

        vm.prank(nonAdmin);
        vm.expectRevert(missingPauserErr);
        tokenomics.unpause();

        vm.prank(admin);
        tokenomics.unpause();
        assertFalse(tokenomics.paused());

        vm.prank(admin);
        tokenomics.updateTokenPrice(100);
        assertEq(tokenomics.getTokenMetrics().currentPrice, 100);
    }
}
