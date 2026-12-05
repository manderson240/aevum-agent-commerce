// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "./AevumAgentEscrow.sol";

/**
 * @title AevumSessionEscrow
 * @notice The same escrow, plus scoped session keys. A client authorizes a key with a tUSD8 spend cap
 * and an expiry. That key may open escrows on the client's behalf until the cap or expiry is hit.
 * The key may only pay workers the client allowlisted for the current session. The client can revoke at any time. A session key can only open escrows. It cannot cancel, refund,
 * settle or change any setting. Confirmation of Payee runs unchanged on every escrow it opens.
 */
contract AevumSessionEscrow is AevumAgentEscrow {
    struct Session {
        uint256 cap; // total tUSD8 the key may commit across all escrows it opens
        uint256 spent; // tUSD8 committed so far
        uint256 expiry; // unix seconds, the key is dead at and after this time
        uint256 maxLockup; // longest escrow deadline the key may set, in seconds from now
        uint256 minQualityBps; // lowest quality threshold the key may set
    }

    mapping(address => mapping(address => Session)) public sessions; // client => key => session
    // Bumped on every authorize and revoke, so a worker list written for one session is dead in the next.
    mapping(address => mapping(address => uint256)) public sessionEpoch;
    mapping(bytes32 => bool) private _workerAllowed; // keccak(client, key, epoch, worker)

    event SessionAuthorized(address indexed client, address indexed key, uint256 cap, uint256 expiry, uint256 maxLockup, uint256 minQualityBps);
    event SessionRevoked(address indexed client, address indexed key);
    event SessionWorkerSet(address indexed client, address indexed key, address indexed worker, bool allowed);
    event SessionSpend(address indexed client, address indexed key, bytes32 indexed taskId, uint256 amount, uint256 spent);

    constructor(address _paymentToken, address _verifierOracle) AevumAgentEscrow(_paymentToken, _verifierOracle) {}

    /// @notice Authorize `key` to open escrows for msg.sender. Calling again replaces the session and resets spent to zero.
    function authorizeSession(address key, uint256 cap, uint256 expiry, uint256 maxLockup, uint256 minQualityBps)
        external
    {
        require(key != address(0) && key != msg.sender, "Invalid session key");
        require(cap > 0, "Cap must be greater than zero");
        require(expiry > block.timestamp, "Expiry must be in future");
        require(maxLockup > 0, "Max lockup must be greater than zero");
        require(minQualityBps > 0, "Quality floor must be greater than zero");
        require(minQualityBps <= 10000, "Quality floor > 100%");
        sessionEpoch[msg.sender][key]++;
        sessions[msg.sender][key] =
            Session({cap: cap, spent: 0, expiry: expiry, maxLockup: maxLockup, minQualityBps: minQualityBps});
        emit SessionAuthorized(msg.sender, key, cap, expiry, maxLockup, minQualityBps);
    }

    /// @notice Client revokes a session key. Escrows it already opened stay as they are.
    function revokeSession(address key) external {
        require(sessions[msg.sender][key].expiry != 0, "No such session");
        delete sessions[msg.sender][key];
        sessionEpoch[msg.sender][key]++;
        emit SessionRevoked(msg.sender, key);
    }

    function _workerSlot(address client, address key, address worker) internal view returns (bytes32) {
        return keccak256(abi.encode(client, key, sessionEpoch[client][key], worker));
    }

    /// @notice Name a worker the key may pay in its current session. A new session starts with an empty list.
    function allowSessionWorker(address key, address worker) external {
        require(sessions[msg.sender][key].expiry != 0, "No such session");
        _workerAllowed[_workerSlot(msg.sender, key, worker)] = true;
        emit SessionWorkerSet(msg.sender, key, worker, true);
    }

    /// @notice Remove a worker from the key's current session list.
    function disallowSessionWorker(address key, address worker) external {
        require(sessions[msg.sender][key].expiry != 0, "No such session");
        _workerAllowed[_workerSlot(msg.sender, key, worker)] = false;
        emit SessionWorkerSet(msg.sender, key, worker, false);
    }

    function isSessionWorker(address client, address key, address worker) public view returns (bool) {
        return _workerAllowed[_workerSlot(client, key, worker)];
    }

    /// @notice tUSD8 the key can still commit for `client`, zero when expired or revoked.
    function sessionRemaining(address client, address key) public view returns (uint256) {
        Session storage s = sessions[client][key];
        if (block.timestamp >= s.expiry) return 0;
        return s.cap - s.spent;
    }

    /// @notice Open an escrow for `client`. The caller must hold a live session with enough cap left.
    /// The client's tUSD8 allowance to this contract funds it, and the client stays the refund recipient.
    function createTaskEscrowFor(
        address client,
        bytes32 taskId,
        address worker,
        uint256 amount,
        uint256 deadline,
        uint256 minQualityBps
    ) external nonReentrant {
        Session storage s = sessions[client][msg.sender];
        require(block.timestamp < s.expiry, "Session expired or not authorized");
        require(amount <= s.cap - s.spent, "Session cap exceeded");
        s.spent += amount;
        require(worker != msg.sender, "Session key cannot be the worker");
        require(isSessionWorker(client, msg.sender, worker), "Worker not allowed for session");
        require(deadline <= block.timestamp + s.maxLockup, "Deadline exceeds session max lockup");
        require(minQualityBps >= s.minQualityBps, "Quality below session floor");

        require(tasks[taskId].status == TaskStatus.NONE, "Task ID already exists");
        require(worker != address(0), "Invalid worker address");
        require(amount > 0, "Amount must be greater than zero");
        require(deadline > block.timestamp, "Deadline must be in future");
        require(minQualityBps <= 10000, "Quality threshold > 100%");

        if (requireVerifiedPayee && payeeRegistry != address(0)) {
            (bool verified,,,,,) = IERC8004PayeeRegistry(payeeRegistry).verifyPayee(worker);
            require(verified, "Payee not verified in ERC-8004 registry");
        }

        tasks[taskId] = TaskEscrow({
            client: client,
            worker: worker,
            amount: amount,
            deadline: deadline,
            minQualityBps: minQualityBps,
            status: TaskStatus.ACTIVE,
            outputHash: bytes32(0),
            finalScore: 0
        });

        require(paymentToken.transferFrom(client, address(this), amount), "Token transfer failed");

        emit TaskCreated(taskId, client, worker, amount, deadline, minQualityBps);
        emit SessionSpend(client, msg.sender, taskId, amount, s.spent);
    }
}
