// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import "@chainlink/contracts/src/v0.8/vrf/dev/VRFConsumerBaseV2Plus.sol";
import "../src/GameToken.sol";
import "../src/GamePass.sol";
import "../src/PrizePool.sol";
import "../src/CoinFlip.sol";
import "../src/Lottery.sol";
import "../src/PvPBetting.sol";

/// @notice Audit proof tests for environment parsing and VRF v2.5 invariants.
contract AuditEnvTest is Test {
    bytes32 internal constant AMOY_V2_5_KEY_HASH =
        0x816bedba8a50b294e5cbd47842baf240c2385f2eaf719edbd4f250a137a8c899;

    event OwnershipTransferRequested(address indexed from, address indexed to);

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

    function _deployStack(address deployer, address admin, address player)
        internal
        returns (
            VRFCoordinatorV2_5Mock vrf,
            uint256 subId,
            CoinFlip flip,
            Lottery lot,
            PvPBetting pvp,
            GameToken token
        )
    {
        vrf = new VRFCoordinatorV2_5Mock(0.1 ether, 1e9, 1e18);
        vm.roll(2);
        vm.startPrank(deployer);
        subId = vrf.createSubscription();
        assertTrue(uint256(uint64(subId)) != subId, "mock subId must exceed uint64");
        vrf.fundSubscription(subId, 100 ether);

        token = new GameToken("Game", "GAME", 1_000_000e18, 10_000_000e18, admin, admin);
        GamePass pass = new GamePass("Pass", "GPASS", "u/", admin, admin);
        PrizePool pool = new PrizePool(address(token), admin, 200, admin);

        flip = new CoinFlip(
            address(vrf),
            subId,
            AMOY_V2_5_KEY_HASH,
            address(pool),
            address(token),
            address(pass),
            10e18,
            1000e18,
            admin
        );
        lot = new Lottery(
            address(vrf),
            subId,
            AMOY_V2_5_KEY_HASH,
            address(token),
            address(pool),
            address(pass),
            admin,
            50e18,
            admin
        );
        pvp = new PvPBetting(
            address(vrf),
            subId,
            AMOY_V2_5_KEY_HASH,
            address(token),
            address(pass),
            admin,
            10e18,
            1000e18,
            admin
        );

        vrf.addConsumer(subId, address(flip));
        vrf.addConsumer(subId, address(lot));
        vrf.addConsumer(subId, address(pvp));
        vm.stopPrank();

        vm.startPrank(admin);
        pool.authorizeGame(address(flip), true);
        token.approve(address(pool), 100_000e18);
        pool.deposit(100_000e18);
        pass.adminMint(player, GamePass.Tier.Bronze);
        token.transfer(player, 1_000e18);
        vm.stopPrank();
    }

    function test_VRFv25_FullUint256SubIdNoTruncation() public {
        address admin = makeAddr("admin");
        address player = makeAddr("player");
        (
            VRFCoordinatorV2_5Mock vrf,
            uint256 subId,
            CoinFlip flip,
            Lottery lot,
            PvPBetting pvp,
            GameToken token
        ) = _deployStack(address(this), admin, player);

        assertEq(flip.subscriptionId(), subId);
        assertEq(lot.subscriptionId(), subId);
        assertEq(pvp.subscriptionId(), subId);
        assertNotEq(flip.subscriptionId(), uint256(uint64(subId)));

        vm.startPrank(player);
        token.approve(address(flip), 100e18);
        flip.placeBet(ICoinFlip.Side.Heads, 100e18);
        vm.stopPrank();

        uint256 reqId = flip.getBet(1).requestId;
        uint256[] memory words = new uint256[](1);
        words[0] = 2; // Heads
        vrf.fulfillRandomWordsWithOverride(reqId, address(flip), words);
        assertTrue(flip.getBet(1).settled);
    }

    function test_VRFv25_CallbackAuthorization() public {
        address admin = makeAddr("admin");
        address player = makeAddr("player");
        address attacker = makeAddr("attacker");
        (
            VRFCoordinatorV2_5Mock vrf,
            ,
            CoinFlip flip,
            Lottery lot,
            PvPBetting pvp,
        ) = _deployStack(address(this), admin, player);

        uint256[] memory words = new uint256[](1);
        words[0] = 42;

        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(
                VRFConsumerBaseV2Plus.OnlyCoordinatorCanFulfill.selector,
                attacker,
                address(vrf)
            )
        );
        flip.rawFulfillRandomWords(1, words);

        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(
                VRFConsumerBaseV2Plus.OnlyCoordinatorCanFulfill.selector,
                attacker,
                address(vrf)
            )
        );
        lot.rawFulfillRandomWords(1, words);

        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(
                VRFConsumerBaseV2Plus.OnlyCoordinatorCanFulfill.selector,
                attacker,
                address(vrf)
            )
        );
        pvp.rawFulfillRandomWords(1, words);
    }

    function test_VRFv25_ConfirmedOwnerTransferBlocksDeployerCoordinatorSwap() public {
        address deployer = makeAddr("deployer");
        address admin = makeAddr("admin");
        address player = makeAddr("player");
        address evilCoordinator = makeAddr("evilCoordinator");

        (
            VRFCoordinatorV2_5Mock vrf,
            ,
            CoinFlip flip,
            Lottery lot,
            PvPBetting pvp,
        ) = _deployStack(deployer, admin, player);

        // Constructors propose admin immediately when admin != deployer.
        vm.startPrank(admin);
        flip.acceptOwnership();
        lot.acceptOwnership();
        pvp.acceptOwnership();
        vm.stopPrank();

        assertEq(flip.owner(), admin);
        assertEq(lot.owner(), admin);
        assertEq(pvp.owner(), admin);

        vm.startPrank(deployer);
        vm.expectRevert(
            abi.encodeWithSelector(
                VRFConsumerBaseV2Plus.OnlyOwnerOrCoordinator.selector,
                deployer,
                admin,
                address(vrf)
            )
        );
        flip.setCoordinator(evilCoordinator);

        vm.expectRevert(
            abi.encodeWithSelector(
                VRFConsumerBaseV2Plus.OnlyOwnerOrCoordinator.selector,
                deployer,
                admin,
                address(vrf)
            )
        );
        lot.setCoordinator(evilCoordinator);

        vm.expectRevert(
            abi.encodeWithSelector(
                VRFConsumerBaseV2Plus.OnlyOwnerOrCoordinator.selector,
                deployer,
                admin,
                address(vrf)
            )
        );
        pvp.setCoordinator(evilCoordinator);
        vm.stopPrank();
    }

    function test_VRFv25_ZeroAddressReverts() public {
        address admin = makeAddr("admin");
        VRFCoordinatorV2_5Mock vrf = new VRFCoordinatorV2_5Mock(0.1 ether, 1e9, 1e18);
        vm.expectRevert(VRFConsumerBaseV2Plus.ZeroAddress.selector);
        new CoinFlip(
            address(0),
            1,
            AMOY_V2_5_KEY_HASH,
            address(vrf),
            address(vrf),
            address(vrf),
            10e18,
            1000e18,
            admin
        );
    }

    function test_VRFv25_SameDeployerAndAdminSetsOwnerWithoutSelfTransfer() public {
        address admin = makeAddr("admin");
        address player = makeAddr("player");
        (
            ,
            ,
            CoinFlip flip,
            Lottery lot,
            PvPBetting pvp,
        ) = _deployStack(admin, admin, player);

        assertEq(flip.owner(), admin);
        assertEq(lot.owner(), admin);
        assertEq(pvp.owner(), admin);
    }
}
