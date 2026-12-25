// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/analytics/AIAnalyticsEngine.sol";
import "../src/MonitoringSystem.sol";

contract AIAnalyticsEngineTest is Test {
    AIAnalyticsEngine public analytics;
    MonitoringSystem public monitoringSystem;
    
    address public admin = address(0x1);
    address public operator = address(0x2);

    function setUp() public {
        vm.startPrank(admin);
        
        monitoringSystem = new MonitoringSystem(admin);
        analytics = new AIAnalyticsEngine(address(monitoringSystem));
        
        analytics.grantRole(analytics.AI_OPERATOR_ROLE(), operator);
        
        vm.stopPrank();
    }

    function testRecordUserAction() public {
        vm.prank(operator);
        analytics.recordUserAction(address(0x3), AIAnalyticsEngine.ActionType.GamePlay, 100, "");
    }
}
