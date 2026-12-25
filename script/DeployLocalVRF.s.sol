// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "forge-std/console.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";

/**
 * @title DeployLocalVRF
 * @notice Step 1 of local deployment: deploys VRFCoordinatorV2_5Mock and creates a subscription.
 * @dev Kept in its own script/broadcast so the blockhash-derived uint256 subId is finalized on-chain
 *      and read from SubscriptionCreated logs before DeployAllLocal deploys consumers.
 */
contract DeployLocalVRF is Script {
    function run() external {
        require(block.chainid == 31337, "Local Anvil only");
        require(block.number > 0, "Mine at least 1 block before createSubscription()");
        uint256 deployerPrivateKey = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

        vm.startBroadcast(deployerPrivateKey);
        VRFCoordinatorV2_5Mock vrfMock = new VRFCoordinatorV2_5Mock(0.1 ether, 1e9, 1e18);
        uint256 subscriptionId = vrfMock.createSubscription();
        vm.stopBroadcast();

        console.log("VRFCoordinatorV2_5Mock:", address(vrfMock));
        console.log("Simulated VRF Subscription ID (read on-chain event before Step 2):", subscriptionId);
    }
}
