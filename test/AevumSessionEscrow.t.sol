// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/MockUSD8.sol";
import "../src/MockERC8004Registry.sol";
import "../src/AevumSessionEscrow.sol";

contract AevumSessionEscrowTest is Test {
    MockUSD8 token;
    MockERC8004Registry registry;
    AevumSessionEscrow escrow;

    address client = address(0x100);
    address worker = address(0x200);
    address unverified = address(0x300);
    address key = address(0x400);
    uint256 constant CAP = 100 * 10 ** 6;
    uint256 expiry;

    function setUp() public {
        token = new MockUSD8();
        registry = new MockERC8004Registry();
        escrow = new AevumSessionEscrow(address(token), address(0xBEEF));
        escrow.setPayeeRegistry(address(registry), true);
        vm.prank(worker);
        registry.registerAgent(keccak256("W"), "https://payee.example/v1", "ipfs://m", 9000);
        token.mint(client, 1_000_000 * 10 ** 6);
        vm.prank(client);
        token.approve(address(escrow), type(uint256).max);
        expiry = block.timestamp + 1 days;
        vm.prank(client);
        escrow.authorizeSession(key, CAP, expiry, 1 days, 5000);
        vm.prank(client);
        escrow.allowSessionWorker(key, worker);
    }

    function _open(bytes32 id, address w, uint256 amount) internal {
        vm.prank(key);
        escrow.createTaskEscrowFor(client, id, w, amount, block.timestamp + 1 hours, 8000);
    }

    function test_KeyOpensEscrowForClient() public {
        _open("A", worker, 40 * 10 ** 6);
        (address c, address w, uint256 amt,,, AevumAgentEscrow.TaskStatus st,,) = escrow.tasks("A");
        assertEq(c, client);
        assertEq(w, worker);
        assertEq(amt, 40 * 10 ** 6);
        assertEq(uint8(st), uint8(AevumAgentEscrow.TaskStatus.ACTIVE));
        assertEq(escrow.sessionRemaining(client, key), 60 * 10 ** 6);
        assertEq(token.balanceOf(address(escrow)), 40 * 10 ** 6);
    }

    function test_CapIsCumulative() public {
        _open("A", worker, 60 * 10 ** 6);
        vm.prank(key);
        vm.expectRevert("Session cap exceeded");
        escrow.createTaskEscrowFor(client, "B", worker, 41 * 10 ** 6, block.timestamp + 1 hours, 8000);
        _open("B", worker, 40 * 10 ** 6);
        assertEq(escrow.sessionRemaining(client, key), 0);
    }

    function testFuzz_CapNeverExceeded(uint256 a1, uint256 a2) public {
        a1 = bound(a1, 1, CAP);
        a2 = bound(a2, 1, 2 * CAP);
        _open("A", worker, a1);
        vm.prank(key);
        if (a2 > CAP - a1) vm.expectRevert("Session cap exceeded");
        escrow.createTaskEscrowFor(client, "B", worker, a2, block.timestamp + 1 hours, 8000);
        (, uint256 spent,,,) = escrow.sessions(client, key);
        assertLe(spent, CAP);
        assertLe(token.balanceOf(address(escrow)), CAP);
    }

    function testFuzz_ExpiryEndsSession(uint256 dt) public {
        dt = bound(dt, 0, 3 days);
        vm.warp(block.timestamp + dt);
        vm.prank(key);
        if (block.timestamp >= expiry) vm.expectRevert("Session expired or not authorized");
        escrow.createTaskEscrowFor(client, "A", worker, 1, block.timestamp + 1 hours, 8000);
    }

    function test_WarpPastExpiryBlocksKey() public {
        vm.warp(expiry);
        assertEq(escrow.sessionRemaining(client, key), 0);
        vm.prank(key);
        vm.expectRevert("Session expired or not authorized");
        escrow.createTaskEscrowFor(client, "A", worker, 1, block.timestamp + 1 hours, 8000);
    }

    function test_RevokeStopsKeyButKeepsOpenEscrow() public {
        _open("A", worker, 10 * 10 ** 6);
        vm.prank(client);
        escrow.revokeSession(key);
        vm.prank(key);
        vm.expectRevert("Session expired or not authorized");
        escrow.createTaskEscrowFor(client, "B", worker, 1, block.timestamp + 1 hours, 8000);
        (, , uint256 amt,,, AevumAgentEscrow.TaskStatus st,,) = escrow.tasks("A");
        assertEq(amt, 10 * 10 ** 6);
        assertEq(uint8(st), uint8(AevumAgentEscrow.TaskStatus.ACTIVE));
    }

    function test_UnauthorizedKeyAndOtherClientsSessionRejected() public {
        vm.prank(address(0x999));
        vm.expectRevert("Session expired or not authorized");
        escrow.createTaskEscrowFor(client, "A", worker, 1, block.timestamp + 1 hours, 8000);
        // key authorized by client cannot spend another client's funds
        address other = address(0x500);
        token.mint(other, 1000);
        vm.prank(other);
        token.approve(address(escrow), type(uint256).max);
        vm.prank(key);
        vm.expectRevert("Session expired or not authorized");
        escrow.createTaskEscrowFor(other, "A", worker, 1, block.timestamp + 1 hours, 8000);
    }

    function test_ConfirmationOfPayeeStillEnforced() public {
        vm.prank(client);
        escrow.allowSessionWorker(key, unverified);
        vm.prank(key);
        vm.expectRevert("Payee not verified in ERC-8004 registry");
        escrow.createTaskEscrowFor(client, "A", unverified, 1, block.timestamp + 1 hours, 8000);
    }

    function test_KeyCannotCancelAndClientRefundGoesToClient() public {
        _open("A", worker, 10 * 10 ** 6);
        vm.prank(key);
        vm.expectRevert("Unauthorized cancellation");
        escrow.cancelTask("A");
        uint256 before = token.balanceOf(client);
        vm.prank(client);
        escrow.cancelTask("A");
        assertEq(token.balanceOf(client), before + 10 * 10 ** 6);
    }

    function test_AuthorizeRejectsBadInput() public {
        vm.startPrank(client);
        vm.expectRevert("Cap must be greater than zero");
        escrow.authorizeSession(key, 0, expiry, 1 days, 0);
        vm.expectRevert("Expiry must be in future");
        escrow.authorizeSession(key, 1, block.timestamp, 1 days, 0);
        vm.expectRevert("Invalid session key");
        escrow.authorizeSession(client, 1, expiry, 1 days, 0);
        vm.expectRevert("Max lockup must be greater than zero");
        escrow.authorizeSession(key, 1, expiry, 0, 0);
        vm.expectRevert("Quality floor > 100%");
        escrow.authorizeSession(key, 1, expiry, 1 days, 10001);
        vm.expectRevert("Quality floor must be greater than zero");
        escrow.authorizeSession(key, 1, expiry, 1 days, 0);
        vm.stopPrank();
    }

    function test_ReauthorizeResetsSpent() public {
        _open("A", worker, CAP);
        vm.prank(client);
        escrow.authorizeSession(key, CAP, expiry, 1 days, 5000);
        assertEq(escrow.sessionRemaining(client, key), CAP);
    }

    function _registerKeyAsAgent() internal {
        vm.prank(key);
        registry.registerAgent(keccak256("K"), "https://key.example/v1", "ipfs://k", 9000);
    }

    function test_SelfWorkerRejected() public {
        _registerKeyAsAgent();
        vm.prank(key);
        vm.expectRevert("Session key cannot be the worker");
        escrow.createTaskEscrowFor(client, "A", key, CAP, block.timestamp + 1 hours, 8000);
    }

    function test_ExploitSelfWorkerLockupBlocked() public {
        _registerKeyAsAgent();
        vm.prank(key);
        vm.expectRevert("Session key cannot be the worker");
        escrow.createTaskEscrowFor(client, "A", key, CAP, type(uint256).max, 0);
    }

    function test_ExploitPayAtAnyScoreBlocked() public {
        // a floor of 5000 stops a key from setting minQualityBps 0 so that any oracle score pays
        vm.prank(key);
        vm.expectRevert("Quality below session floor");
        escrow.createTaskEscrowFor(client, "A", worker, CAP, block.timestamp + 1 hours, 0);
    }

    function test_MaxDeadlineRejected() public {
        vm.prank(key);
        vm.expectRevert("Deadline exceeds session max lockup");
        escrow.createTaskEscrowFor(client, "A", worker, CAP, type(uint256).max, 8000);
    }

    function test_DeadlineBeyondMaxLockupRejected() public {
        vm.prank(key);
        vm.expectRevert("Deadline exceeds session max lockup");
        escrow.createTaskEscrowFor(client, "A", worker, 1, block.timestamp + 1 days + 1, 8000);
        vm.prank(key);
        escrow.createTaskEscrowFor(client, "B", worker, 1, block.timestamp + 1 days, 8000);
    }

    function test_QualityBelowFloorRejected() public {
        vm.prank(key);
        vm.expectRevert("Quality below session floor");
        escrow.createTaskEscrowFor(client, "A", worker, 1, block.timestamp + 1 hours, 4999);
        vm.prank(key);
        escrow.createTaskEscrowFor(client, "B", worker, 1, block.timestamp + 1 hours, 5000);
    }

    function test_LockupIsBoundedByRefund() public {
        _open("A", worker, CAP);
        vm.warp(block.timestamp + 1 days);
        escrow.refundExpiredEscrow("A");
        assertEq(token.balanceOf(address(escrow)), 0);
    }

    // Per session worker allowlist. A key may only pay workers the client named for the current session.

    address other = address(0x500);

    function _registerOther() internal {
        vm.prank(other);
        registry.registerAgent(keccak256("O"), "https://other.example/v1", "ipfs://o", 9000);
    }

    function test_UnlistedVerifiedWorkerRejected() public {
        _registerOther();
        vm.prank(key);
        vm.expectRevert("Worker not allowed for session");
        escrow.createTaskEscrowFor(client, "A", other, 1, block.timestamp + 1 hours, 8000);
    }

    function test_ClientCanAddAndRemoveWorker() public {
        _registerOther();
        vm.prank(client);
        escrow.allowSessionWorker(key, other);
        _open("A", other, 1);
        vm.prank(client);
        escrow.disallowSessionWorker(key, other);
        vm.prank(key);
        vm.expectRevert("Worker not allowed for session");
        escrow.createTaskEscrowFor(client, "B", other, 1, block.timestamp + 1 hours, 8000);
    }

    function test_AllowlistDoesNotSurviveRevokeAndReauthorize() public {
        vm.prank(client);
        escrow.revokeSession(key);
        vm.prank(client);
        escrow.authorizeSession(key, CAP, expiry, 1 days, 5000);
        vm.prank(key);
        vm.expectRevert("Worker not allowed for session");
        escrow.createTaskEscrowFor(client, "A", worker, 1, block.timestamp + 1 hours, 8000);
    }

    function test_AllowlistDoesNotSurviveReauthorizeInPlace() public {
        vm.prank(client);
        escrow.authorizeSession(key, CAP, expiry, 1 days, 5000);
        vm.prank(key);
        vm.expectRevert("Worker not allowed for session");
        escrow.createTaskEscrowFor(client, "A", worker, 1, block.timestamp + 1 hours, 8000);
    }

    function test_AllowRequiresLiveSession() public {
        vm.prank(client);
        vm.expectRevert("No such session");
        escrow.allowSessionWorker(address(0x999), worker);
        vm.prank(client);
        escrow.revokeSession(key);
        vm.prank(client);
        vm.expectRevert("No such session");
        escrow.allowSessionWorker(key, worker);
    }

    function test_OtherClientsAllowlistDoesNotApply() public {
        address client2 = address(0x600);
        token.mint(client2, CAP);
        vm.startPrank(client2);
        token.approve(address(escrow), type(uint256).max);
        escrow.authorizeSession(key, CAP, expiry, 1 days, 5000);
        vm.stopPrank();
        vm.prank(key);
        vm.expectRevert("Worker not allowed for session");
        escrow.createTaskEscrowFor(client2, "A", worker, 1, block.timestamp + 1 hours, 8000);
    }

    function test_RevokeClearsTheWorkerListView() public {
        assertTrue(escrow.isSessionWorker(client, key, worker));
        vm.prank(client);
        escrow.revokeSession(key);
        assertFalse(escrow.isSessionWorker(client, key, worker));
    }
}
