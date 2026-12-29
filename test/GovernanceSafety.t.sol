// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../script/HandoffRoles.s.sol";
import "../src/governance/GameFiDAO.sol";

contract HandoffGovernanceCaller is HandoffRoles {
    function callHandoff(HandoffConfig memory cfg, DeploymentAddresses memory addrs) external {
        vm.startPrank(cfg.deployer);
        handoff(cfg, addrs);
        vm.stopPrank();
    }

    function callHandoffNoPrank(HandoffConfig memory cfg, DeploymentAddresses memory addrs) external {
        handoff(cfg, addrs);
    }

    function callVerify(address deployer, uint256 handoffBlock, DeploymentAddresses memory addrs) external view {
        verifyGovernanceAfterHandoff(deployer, handoffBlock, addrs);
    }
}

// Flipped regression proof copied from docs/remediation/proofs/PocOps.t.sol (test_4)
// plus unit and fuzz coverage for Session 7 governance hardening.
contract GovernanceSafetyTest is Test, HandoffRoles {
    address internal dep = address(0xD001);
    address internal lock = address(0x7100);
    address internal ms = address(0xA115);
    address internal guard = address(0x60A2);
    address internal holder = address(0x60A0); // placeholder GDAO holder (D1)
    address internal treasury = address(0x7EA);
    address internal thirdParty = address(0x9999);

    function _deployGovAndDao() internal returns (GovernanceToken gov, GameFiDAO dao, DeploymentAddresses memory a) {
        vm.startPrank(dep);
        gov = new GovernanceToken();
        dao = new GameFiDAO(address(gov), treasury, 1 days, 7 days, 1_000_000e18, 10);
        gov.grantRole(gov.MINTER_ROLE(), address(dao));
        vm.stopPrank();

        a.governanceToken = address(gov);
        a.gameFiDAO = address(dao);
    }

    function _defaultCfg(address tokenHolder) internal view returns (HandoffConfig memory) {
        return HandoffConfig({
            deployer: dep,
            timelock: lock,
            multisig: ms,
            guardian: guard,
            governanceTokenHolder: tokenHolder,
            grantTimelockDaoAdmin: true
        });
    }

    function test_4_DeployerCannotRetakeDaoAfterHandoff() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov, GameFiDAO dao, DeploymentAddresses memory a) = _deployGovAndDao();

        vm.startPrank(dep);
        handoff(_defaultCfg(holder), a);
        assertFalse(dao.hasRole(0x00, dep));
        assertFalse(gov.hasRole(0x00, dep));
        assertEq(gov.balanceOf(dep), 0);
        assertEq(gov.getVotes(dep), 0);
        assertEq(gov.balanceOf(holder), gov.totalSupply());

        gov.delegate(dep);
        vm.roll(102);
        vm.expectRevert("Below proposal threshold");
        dao.propose(
            "t",
            "d",
            GameFiDAO.ProposalType.Parameter,
            address(dao),
            0,
            abi.encodeWithSignature("grantRole(bytes32,address)", bytes32(0), dep)
        );
        vm.stopPrank();

        verifyGovernanceAfterHandoff(dep, 100, a);
        assertFalse(dao.hasRole(0x00, dep));
    }

    function test_HandoffTransfersSelfDelegatedGdaoAndCatchesSameBlockProposal() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov, GameFiDAO dao, DeploymentAddresses memory a) = _deployGovAndDao();
        HandoffGovernanceCaller caller = new HandoffGovernanceCaller();

        vm.prank(dep);
        gov.delegate(dep);

        // Handoff in block 101; previous-block snapshot (block 100) still has dep's votes
        vm.roll(101);
        caller.callHandoff(_defaultCfg(holder), a);
        assertEq(gov.balanceOf(dep), 0);
        assertEq(gov.getVotes(dep), 0);
        assertEq(gov.balanceOf(holder), gov.totalSupply());

        // Same-block verification must fail
        vm.expectRevert("Run verification in a later block");
        caller.callVerify(dep, 101, a);

        // Simulate a proposal slipping into the same block right after handoff
        vm.prank(dep);
        uint256 id = dao.propose(
            "sneak",
            "same-block snapshot",
            GameFiDAO.ProposalType.Parameter,
            address(dao),
            0,
            abi.encodeWithSignature("grantRole(bytes32,address)", bytes32(0), dep)
        );
        assertEq(id, 1);

        // Later-block verification catches the proposal that slipped into the handoff block
        vm.roll(102);
        vm.expectRevert("Existing DAO proposals after handoff");
        caller.callVerify(dep, 101, a);

        // Even if it passes voting, guardian can cancel during the 2-day execution delay
        uint256 startTime = dao.getProposal(id).startTime;
        uint256 endTime = dao.getProposal(id).endTime;
        vm.warp(startTime);
        vm.prank(dep);
        dao.castVote(id, 1, "");

        vm.warp(endTime + 1);
        vm.expectRevert("Execution delay not met");
        dao.execute(id);

        vm.prank(guard);
        dao.cancel(id);
        assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Cancelled));
        assertFalse(dao.hasRole(0x00, dep));
    }

    function test_HandoffRejectsZeroOrDeployerGovernanceTokenHolder() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov,, DeploymentAddresses memory a) = _deployGovAndDao();
        HandoffGovernanceCaller caller = new HandoffGovernanceCaller();

        vm.expectRevert("Invalid governance token holder");
        caller.callHandoffNoPrank(_defaultCfg(address(0)), a);

        vm.expectRevert("Governance token holder must differ from deployer");
        caller.callHandoffNoPrank(_defaultCfg(dep), a);

        // Even after deployer already holds zero GDAO, zero and deployer remain invalid when token is configured
        uint256 bal = gov.balanceOf(dep);
        vm.prank(dep);
        require(gov.transfer(holder, bal));

        vm.expectRevert("Invalid governance token holder");
        caller.callHandoffNoPrank(_defaultCfg(address(0)), a);

        vm.expectRevert("Governance token holder must differ from deployer");
        caller.callHandoffNoPrank(_defaultCfg(dep), a);

        // Partial handoff without governanceToken does not require governanceTokenHolder
        DeploymentAddresses memory emptyAddrs;
        caller.callHandoffNoPrank(_defaultCfg(address(0)), emptyAddrs);
    }

    function test_HandoffRejectsExistingProposals() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov, GameFiDAO dao, DeploymentAddresses memory a) = _deployGovAndDao();
        HandoffGovernanceCaller caller = new HandoffGovernanceCaller();

        uint256 bal = gov.balanceOf(dep);
        vm.prank(dep);
        require(gov.transfer(holder, bal));
        vm.prank(holder);
        gov.delegate(holder);

        vm.roll(101);
        vm.prank(holder);
        dao.propose("existing", "must block handoff", GameFiDAO.ProposalType.Treasury, address(0), 0, "");

        vm.expectRevert("Existing DAO proposals at handoff");
        caller.callHandoff(_defaultCfg(holder), a);
    }

    function test_HandoffFailsIfDeployerRetainsDelegatedVotes() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov,, DeploymentAddresses memory a) = _deployGovAndDao();
        HandoffGovernanceCaller caller = new HandoffGovernanceCaller();

        uint256 bal = gov.balanceOf(dep);
        vm.prank(dep);
        require(gov.transfer(thirdParty, bal));
        vm.prank(thirdParty);
        gov.delegate(dep);

        assertEq(gov.balanceOf(dep), 0);
        assertEq(gov.getVotes(dep), gov.totalSupply());

        vm.expectRevert("Deployer retains GovernanceToken votes");
        caller.callHandoff(_defaultCfg(holder), a);
    }

    function test_HandoffSweepsGdaoEvenWithoutAdminRole() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov, GameFiDAO dao, DeploymentAddresses memory a) = _deployGovAndDao();

        // Simulate deployer having already given up GovernanceToken admin roles while keeping GDAO balance
        vm.startPrank(dep);
        gov.revokeRole(gov.MINTER_ROLE(), dep);
        gov.grantRole(DEFAULT_ADMIN_ROLE, lock);
        gov.renounceRole(DEFAULT_ADMIN_ROLE, dep);
        handoff(_defaultCfg(holder), a);
        vm.stopPrank();

        assertEq(gov.balanceOf(dep), 0);
        assertEq(gov.getVotes(dep), 0);
        assertEq(gov.balanceOf(holder), gov.totalSupply());
        assertFalse(dao.hasRole(DEFAULT_ADMIN_ROLE, dep));

        vm.roll(101);
        verifyGovernanceAfterHandoff(dep, 100, a);
    }

    function test_VerifyGovernanceAfterHandoffCatchesBalancePastVotesAndRoles() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov, GameFiDAO dao, DeploymentAddresses memory a) = _deployGovAndDao();
        HandoffGovernanceCaller caller = new HandoffGovernanceCaller();

        caller.callHandoff(_defaultCfg(holder), a);

        // Must run in a later block
        vm.expectRevert("Run verification in a later block");
        caller.callVerify(dep, 100, a);

        // Sending GDAO back to dep in the handoff block is caught by balance check
        vm.prank(holder);
        require(gov.transfer(dep, 1e18));
        vm.prank(dep);
        gov.delegate(dep);

        vm.roll(101);
        vm.expectRevert("Deployer retains GovernanceToken balance");
        caller.callVerify(dep, 100, a);

        // Moving it away in block 101 leaves non-zero past votes at block 100
        vm.prank(dep);
        require(gov.transfer(holder, 1e18));
        assertEq(gov.balanceOf(dep), 0);
        assertEq(gov.getVotes(dep), 0);
        vm.expectRevert("Deployer retains past GovernanceToken votes");
        caller.callVerify(dep, 100, a);

        // In block 102 past votes at block 101 are zero, so verification passes
        vm.roll(102);
        caller.callVerify(dep, 100, a);

        // Re-granting a role is caught
        bytes32 guardianRole = dao.GUARDIAN_ROLE();
        vm.prank(lock);
        dao.grantRole(guardianRole, dep);
        vm.expectRevert("Deployer retains GameFiDAO GUARDIAN_ROLE");
        caller.callVerify(dep, 100, a);
    }

    function test_ExecutionDelayAndGuardianCancelWindow() public {
        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov, GameFiDAO dao,) = _deployGovAndDao();

        uint256 bal = gov.balanceOf(dep);
        vm.prank(dep);
        require(gov.transfer(holder, bal));
        vm.prank(holder);
        gov.delegate(holder);
        vm.roll(101);

        vm.prank(holder);
        uint256 id = dao.propose(
            "t",
            "d",
            GameFiDAO.ProposalType.Parameter,
            address(dao),
            0,
            abi.encodeWithSignature("updateTreasury(address)", thirdParty)
        );
        uint256 startTime = dao.getProposal(id).startTime;
        uint256 endTime = dao.getProposal(id).endTime;

        vm.warp(startTime);
        vm.prank(holder);
        dao.castVote(id, 1, "");

        // Right after voting ends and 1s before delay finishes: Succeeded, not executable
        vm.warp(endTime + 1);
        assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Succeeded));
        vm.expectRevert("Execution delay not met");
        dao.execute(id);

        vm.warp(endTime + dao.EXECUTION_DELAY() - 1);
        assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Succeeded));
        vm.expectRevert("Execution delay not met");
        dao.execute(id);

        // Guardian (after transferring GUARDIAN_ROLE) cancels during the 2-day delay
        vm.startPrank(dep);
        dao.grantRole(dao.GUARDIAN_ROLE(), guard);
        dao.revokeRole(dao.GUARDIAN_ROLE(), dep);
        vm.stopPrank();

        vm.prank(guard);
        dao.cancel(id);
        assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Cancelled));

        vm.warp(endTime + dao.EXECUTION_DELAY());
        vm.expectRevert("Proposal not succeeded");
        dao.execute(id);
        assertEq(dao.treasury(), treasury);
    }

    function test_ExecutionWindowGracePeriodAndEnumOrder() public {
        // ProposalState enum order must remain unchanged
        assertEq(uint256(GameFiDAO.ProposalState.Pending), 0);
        assertEq(uint256(GameFiDAO.ProposalState.Active), 1);
        assertEq(uint256(GameFiDAO.ProposalState.Defeated), 2);
        assertEq(uint256(GameFiDAO.ProposalState.Succeeded), 3);
        assertEq(uint256(GameFiDAO.ProposalState.Executed), 4);
        assertEq(uint256(GameFiDAO.ProposalState.Cancelled), 5);
        assertEq(uint256(GameFiDAO.ProposalState.Expired), 6);

        vm.roll(100);
        vm.warp(1_700_000_000);
        (GovernanceToken gov, GameFiDAO dao,) = _deployGovAndDao();

        uint256 bal = gov.balanceOf(dep);
        vm.prank(dep);
        require(gov.transfer(holder, bal));
        vm.prank(holder);
        gov.delegate(holder);
        vm.roll(101);

        vm.prank(holder);
        uint256 id1 = dao.propose(
            "exec",
            "at exact delay",
            GameFiDAO.ProposalType.Parameter,
            address(dao),
            0,
            abi.encodeWithSignature("updateTreasury(address)", thirdParty)
        );
        vm.prank(holder);
        uint256 id2 = dao.propose("grace", "at grace end", GameFiDAO.ProposalType.Treasury, address(0), 0, "");
        vm.prank(holder);
        uint256 id3 = dao.propose("expire", "past grace end", GameFiDAO.ProposalType.Treasury, address(0), 0, "");

        uint256 startTime = dao.getProposal(id1).startTime;
        uint256 endTime = dao.getProposal(id1).endTime;

        vm.warp(startTime);
        vm.startPrank(holder);
        dao.castVote(id1, 1, "");
        dao.castVote(id2, 1, "");
        dao.castVote(id3, 1, "");
        vm.stopPrank();

        // Execute id1 right at endTime + EXECUTION_DELAY
        vm.warp(endTime + dao.EXECUTION_DELAY());
        dao.execute(id1);
        assertEq(uint256(dao.getProposalState(id1)), uint256(GameFiDAO.ProposalState.Executed));
        assertEq(dao.treasury(), thirdParty);

        // Execute id2 right at endTime + EXECUTION_DELAY + EXECUTION_GRACE_PERIOD
        vm.warp(endTime + dao.EXECUTION_DELAY() + dao.EXECUTION_GRACE_PERIOD());
        assertEq(uint256(dao.getProposalState(id2)), uint256(GameFiDAO.ProposalState.Succeeded));
        dao.execute(id2);
        assertEq(uint256(dao.getProposalState(id2)), uint256(GameFiDAO.ProposalState.Executed));

        // id3 expires 1 second later
        vm.warp(endTime + dao.EXECUTION_DELAY() + dao.EXECUTION_GRACE_PERIOD() + 1);
        assertEq(uint256(dao.getProposalState(id3)), uint256(GameFiDAO.ProposalState.Expired));
        vm.expectRevert("Proposal not succeeded");
        dao.execute(id3);
    }

    function testFuzz_ExecutionDelayAndGraceBoundaries(
        uint256 votingDelay,
        uint256 votingPeriod,
        uint256 delayAfterEnd
    ) public {
        votingDelay = bound(votingDelay, 1, 30 days);
        votingPeriod = bound(votingPeriod, 1, 30 days);
        uint256 maxOffset = 2 days + 14 days + 2 days;
        delayAfterEnd = bound(delayAfterEnd, 1, maxOffset);

        vm.roll(100);
        vm.warp(1_700_000_000);
        vm.startPrank(dep);
        GovernanceToken gov = new GovernanceToken();
        GameFiDAO dao = new GameFiDAO(address(gov), treasury, votingDelay, votingPeriod, 1_000_000e18, 10);
        gov.delegate(dep);
        vm.stopPrank();

        vm.roll(101);
        vm.prank(dep);
        uint256 id = dao.propose("fuzz", "boundary", GameFiDAO.ProposalType.Treasury, address(0), 0, "");

        uint256 startTime = dao.getProposal(id).startTime;
        uint256 endTime = dao.getProposal(id).endTime;

        vm.warp(startTime);
        vm.prank(dep);
        dao.castVote(id, 1, "");

        vm.warp(endTime + delayAfterEnd);
        uint256 execDelay = dao.EXECUTION_DELAY();
        uint256 gracePeriod = dao.EXECUTION_GRACE_PERIOD();

        if (delayAfterEnd < execDelay) {
            assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Succeeded));
            vm.expectRevert("Execution delay not met");
            dao.execute(id);
        } else if (delayAfterEnd <= execDelay + gracePeriod) {
            assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Succeeded));
            dao.execute(id);
            assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Executed));
        } else {
            assertEq(uint256(dao.getProposalState(id)), uint256(GameFiDAO.ProposalState.Expired));
            vm.expectRevert("Proposal not succeeded");
            dao.execute(id);
        }
    }
}
