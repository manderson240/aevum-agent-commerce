// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/AevumAgentEscrow.sol";
import "../../src/QDayAgentIdentityAdapter.sol";

/**
 * @title QDayAdapterForkTest
 * @notice Runs the adapter against the real QDay AgentIdentity proxy on chain 44005.
 * Run with: forge test --match-path test/fork/QDayAdapterFork.t.sol --fork-url aevum -vv
 */
contract QDayAdapterForkTest is Test {
    address constant AGENT_IDENTITY = 0xF45E7f39Caba1d2055f613970575a7e7069636Be;
    address constant AGENT1_OWNER = 0xd30D72981F2f735fd41e293b37d80F83cbbCC5d9;
    string constant AGENT1_URI = "urn:qday:agent:e8a89dce-4d5e-48cf-bd17-60ed243cfac5";

    QDayAgentIdentityAdapter adapter;

    function setUp() public {
        if (block.chainid != 44005) {
            vm.skip(true);
        }
        adapter = new QDayAgentIdentityAdapter(AGENT_IDENTITY, address(0));
    }

    function test_RealAgentClaimAndVerify() public {
        vm.prank(AGENT1_OWNER);
        adapter.claim(1);
        (bool ok, bytes32 id, string memory ep, string memory md,,) = adapter.verifyPayee(AGENT1_OWNER);
        assertTrue(ok);
        assertEq(id, bytes32(uint256(1)));
        assertEq(ep, AGENT1_URI);
        assertEq(md, AGENT1_URI);
    }

    function test_RealStrangerClaimReverts() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert("Not the agent wallet");
        adapter.claim(1);
    }

    function test_RealNonexistentAgentIsRefused() public {
        vm.prank(AGENT1_OWNER);
        vm.expectRevert("Not the agent wallet");
        adapter.claim(type(uint256).max);
    }

    function test_RealAdapterInFreshEscrow() public {
        AevumAgentEscrow escrow = new AevumAgentEscrow(address(0x1111), address(0x2222));
        escrow.setPayeeRegistry(address(adapter), true);
        vm.prank(AGENT1_OWNER);
        adapter.claim(1);
        (bool ok, bytes32 id, string memory ep,) = escrow.confirmPayee(AGENT1_OWNER);
        assertTrue(ok);
        assertEq(id, bytes32(uint256(1)));
        assertEq(ep, AGENT1_URI);
        (ok,,,) = escrow.confirmPayee(address(0xBEEF));
        assertFalse(ok);
    }
}
