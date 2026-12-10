// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/AevumSessionEscrow.sol";

interface ITUSD8 {
    function approve(address spender, uint256 amount) external returns (bool);
}

/// Runs one session key escrow on the deployed AevumSessionEscrow on Aevum testnet.
/// The client (the --account or --sender wallet) authorizes a throwaway session key, lists the worker,
/// and gives the key a small gas float. The key opens one escrow for the client. The client then revokes
/// the key and cancels the escrow, so the tUSD8 comes back.
/// The session key is made fresh in this process and is never written to disk.
/// Run with --slow so the key waits for its gas float and the allowance to confirm.
contract OpenSession is Script {
    AevumSessionEscrow constant ESCROW = AevumSessionEscrow(0x88b593323c8e0E4ADad9bBB5D59C96229c151b15);
    ITUSD8 constant TUSD8 = ITUSD8(0x456569838f1d43009A91ebA4263147Afd7233483);

    uint256 constant AMOUNT = 1e6; // 1.0 tUSD8 (6 decimals)
    uint256 constant GAS_FLOAT = 0.001 ether;

    function run() external {
        (, address client,) = vm.readCallers();
        address worker = vm.envOr("SESSION_WORKER", client); // must be a verified payee in the registry
        VmSafe.Wallet memory key = vm.createWallet(uint256(keccak256(abi.encode(client, block.timestamp, vm.randomUint()))));
        bytes32 taskId = keccak256(abi.encodePacked("TASK-AEVUM-SESSION-", vm.toString(block.timestamp)));
        uint256 expiry = block.timestamp + 1 hours;

        vm.startBroadcast(client);
        TUSD8.approve(address(ESCROW), AMOUNT);
        ESCROW.authorizeSession(key.addr, AMOUNT, expiry, 1 hours, 8000);
        ESCROW.allowSessionWorker(key.addr, worker);
        payable(key.addr).transfer(GAS_FLOAT);
        vm.stopBroadcast();

        vm.startBroadcast(key.privateKey);
        ESCROW.createTaskEscrowFor(client, taskId, worker, AMOUNT, block.timestamp + 30 minutes, 8500);
        vm.stopBroadcast();

        require(ESCROW.sessionRemaining(client, key.addr) == 0, "cap not fully used");

        vm.startBroadcast(client);
        ESCROW.revokeSession(key.addr);
        ESCROW.cancelTask(taskId);
        vm.stopBroadcast();

        require(ESCROW.sessionRemaining(client, key.addr) == 0, "session still live");
        console.log("client      ", client);
        console.log("session key ", key.addr);
        console.log("worker      ", worker);
        console.log("taskId");
        console.logBytes32(taskId);
    }
}
