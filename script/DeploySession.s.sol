// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/AevumSessionEscrow.sol";

/// Deploys AevumSessionEscrow against the live tUSD8 and the live ERC-8004 registry on Aevum testnet.
/// Key handling stays with forge: pass --account <keystore> or --private-key on the command line.
contract DeploySession is Script {
    address constant TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;
    address constant REGISTRY = 0x4595b33f41723c6f70F60adf05A69c8D2AB978e2;

    function run() external {
        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        AevumSessionEscrow escrow = new AevumSessionEscrow(TUSD8, vm.envOr("VERIFIER_ORACLE", deployer));
        escrow.setPayeeRegistry(REGISTRY, true);
        vm.stopBroadcast();
        console.log("AevumSessionEscrow:", address(escrow));
    }
}
