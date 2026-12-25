// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";

/// @notice Audit proof tests for environment parsing and VRF v2.5 subscription ID sizing.
contract AuditEnvTest is Test {
    function test_KeyWithout0xParsedAsDecimal() public {
        vm.setEnv("AUDIT_KEY_NO0X", "123456");
        vm.setEnv("AUDIT_KEY_0X", "0x123456");
        uint256 noPrefix = vm.envUint("AUDIT_KEY_NO0X");
        uint256 withPrefix = vm.envUint("AUDIT_KEY_0X");
        assertEq(noPrefix, 123456);
        assertEq(withPrefix, 0x123456);
        assertNotEq(noPrefix, withPrefix);
    }

    function test_SubIdTruncatesToUint64() public pure {
        uint256 id = uint256(keccak256("a v2.5 subscription id"));
        assertTrue(uint256(uint64(id)) != id);
    }
}
