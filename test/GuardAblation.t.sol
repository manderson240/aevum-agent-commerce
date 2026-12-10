// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/MockUSD8.sol";
import "../src/MockERC8004Registry.sol";
import "../src/AevumAgentEscrow.sol";

/// One bad payment per guard. Each test logs how much tUSD8 the bad payment moved and expects 0.
/// scripts/ablate_guards.sh deletes one guard at a time in a copy of the escrow and reruns the matching test.
contract GuardAblationTest is Test {
    MockUSD8 internal token;
    MockERC8004Registry internal registry;
    AevumAgentEscrow internal escrow;

    uint256 internal oracleKey = 0xA11CE;
    address internal client = address(0x100);
    address internal worker = address(0x200);
    address internal typoWorker = address(0x201);
    uint256 internal constant AMOUNT = 1_000_000; // 1.0 tUSD8

    function setUp() public {
        token = new MockUSD8();
        registry = new MockERC8004Registry();
        escrow = new AevumAgentEscrow(address(token), vm.addr(oracleKey));
        escrow.setPayeeRegistry(address(registry), true);
        vm.prank(worker);
        registry.registerAgent(keccak256("WORKER"), "https://payee.example/v1", "ipfs://meta", 9200);
        token.mint(client, 100 * AMOUNT);
        vm.prank(client);
        token.approve(address(escrow), type(uint256).max);
    }

    function _sign(uint256 key, bytes32 taskId, uint256 score, bytes32 out)
        internal
        view
        returns (uint8 v, bytes32 r, bytes32 s)
    {
        bytes32 raw = keccak256(abi.encodePacked(taskId, taskNonce(taskId), score, out, block.chainid, address(escrow)));
        (v, r, s) = vm.sign(key, keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", raw)));
    }

    function taskNonce(bytes32 taskId) internal view returns (uint256) {
        return escrow.taskNonces(taskId);
    }

    function _open(bytes32 taskId, uint256 minQuality) internal {
        vm.prank(client);
        escrow.createTaskEscrow(taskId, worker, AMOUNT, block.timestamp + 3600, minQuality);
    }

    string internal reverted; // revert reason caught by the attack, checked so a 0 is proven to come from the named guard

    function _report(string memory row, uint256 moved, string memory guard) internal {
        console.log(row, "moved", moved);
        assertEq(moved, 0, row);
        assertEq(reverted, guard, "blocked by a different check than the one named");
    }

    /// Payee check: the client funds an escrow for an address that is not in the ERC-8004 registry.
    function test_Ablate_PayeeCheck() public {
        uint256 before = token.balanceOf(client);
        vm.prank(client);
        try escrow.createTaskEscrow(keccak256("T1"), typoWorker, AMOUNT, block.timestamp + 3600, 8000) {} catch Error(string memory why) { reverted = why; }
        _report("payee_check", before - token.balanceOf(client), "Payee not verified in ERC-8004 registry");
    }

    /// Quality floor: the oracle signs a score of 7400 for a task that asked for 8500, and the worker is paid.
    function test_Ablate_QualityFloor() public {
        bytes32 id = keccak256("T2");
        _open(id, 8500);
        bytes32 out = keccak256("LOW");
        (uint8 v, bytes32 r, bytes32 s) = _sign(oracleKey, id, 7400, out);
        try escrow.completeTaskWithProof(id, 7400, out, v, r, s) {} catch Error(string memory why) { reverted = why; }
        _report("quality_floor", token.balanceOf(worker), "Quality score below requirement");
    }

    /// Oracle signature: a proof signed by a key that is not the oracle pays the worker.
    function test_Ablate_OracleSignature() public {
        bytes32 id = keccak256("T3");
        _open(id, 8000);
        bytes32 out = keccak256("OUT");
        (uint8 v, bytes32 r, bytes32 s) = _sign(0xBAD, id, 9000, out);
        try escrow.completeTaskWithProof(id, 9000, out, v, r, s) {} catch Error(string memory why) { reverted = why; }
        _report("oracle_signature", token.balanceOf(worker), "Invalid verifier signature");
    }

    /// Delivery hash: the worker committed output A, and a proof for a different output B settles the task.
    function test_Ablate_DeliveryHash() public {
        bytes32 id = keccak256("T4");
        _open(id, 8000);
        vm.prank(worker);
        escrow.submitDelivery(id, keccak256("A"));
        bytes32 other = keccak256("B");
        (uint8 v, bytes32 r, bytes32 s) = _sign(oracleKey, id, 9000, other);
        try escrow.completeTaskWithProof(id, 9000, other, v, r, s) {} catch Error(string memory why) { reverted = why; }
        _report("delivery_hash", token.balanceOf(worker), "Deliverable hash mismatch");
    }

    /// Cancel lock: after the worker delivered, the client cancels and takes the money back.
    function test_Ablate_CancelAfterDelivery() public {
        bytes32 id = keccak256("T5");
        _open(id, 8000);
        vm.prank(worker);
        escrow.submitDelivery(id, keccak256("A"));
        uint256 before = token.balanceOf(client);
        vm.prank(client);
        try escrow.cancelTask(id) {} catch Error(string memory why) { reverted = why; }
        _report("cancel_after_delivery", token.balanceOf(client) - before, "Task cannot be cancelled after delivery or settlement");
    }

    /// Refund deadline: the client pulls the escrow back an hour before the deadline.
    function test_Ablate_RefundBeforeDeadline() public {
        bytes32 id = keccak256("T6");
        _open(id, 8000);
        uint256 before = token.balanceOf(client);
        try escrow.refundExpiredEscrow(id) {} catch Error(string memory why) { reverted = why; }
        _report("refund_before_deadline", token.balanceOf(client) - before, "Deadline not yet reached");
    }

    /// Creation deadline: the client opens a task whose deadline already passed, then refunds it in the same block.
    function test_Ablate_PastDeadlineAtCreate() public {
        vm.warp(10_000);
        bytes32 id = keccak256("T7");
        vm.startPrank(client);
        try escrow.createTaskEscrow(id, worker, AMOUNT, block.timestamp - 1, 8000) {
            escrow.refundExpiredEscrow(id);
        } catch Error(string memory why) {
            reverted = why;
        }
        vm.stopPrank();
        // the row reports the amount the client could pull back before the worker had any time to work
        (, , uint256 amount, , , AevumAgentEscrow.TaskStatus status, , ) = escrow.tasks(id);
        _report("past_deadline_at_create", status == AevumAgentEscrow.TaskStatus.REFUNDED ? amount : 0, "Deadline must be in future");
    }
}
