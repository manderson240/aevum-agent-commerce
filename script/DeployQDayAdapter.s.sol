// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/QDayAgentIdentityAdapter.sol";

/// Deploys only the adapter. It does not touch the live escrows.
/// Dry run (no broadcast): forge script script/DeployQDayAdapter.s.sol --rpc-url aevum
/// Deploy (user only): forge script script/DeployQDayAdapter.s.sol --rpc-url aevum --legacy --private-key "$PRIVATE_KEY" --broadcast
///
/// Switching a live escrow to the adapter is a separate decision by the escrow owner.
/// It replaces my own registry for that escrow. To keep my registry, do not run these:
///   cast send <ESCROW> "setPayeeRegistry(address,bool)" <ADAPTER> true --rpc-url aevum --legacy --private-key "$PRIVATE_KEY"
///   cast call <ESCROW> "payeeRegistry()(address)" --rpc-url aevum
/// To go back to my registry:
///   cast send <ESCROW> "setPayeeRegistry(address,bool)" 0x4595b33f41723c6f70F60adf05A69c8D2AB978e2 true --rpc-url aevum --legacy --private-key "$PRIVATE_KEY"
/// A payee then binds itself once: cast send <ADAPTER> "claim(uint256)" <AGENT_ID> from the agent wallet.
contract DeployQDayAdapter is Script {
    address constant AGENT_IDENTITY = 0xF45E7f39Caba1d2055f613970575a7e7069636Be;
    address constant AEVUM_REGISTRY = 0x4595b33f41723c6f70F60adf05A69c8D2AB978e2;

    function run() external {
        vm.startBroadcast();
        QDayAgentIdentityAdapter adapter = new QDayAgentIdentityAdapter(AGENT_IDENTITY, AEVUM_REGISTRY);
        vm.stopBroadcast();
        console.log("QDayAgentIdentityAdapter:", address(adapter));
    }
}
