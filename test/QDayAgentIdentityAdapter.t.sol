// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/MockUSD8.sol";
import "../src/MockERC8004Registry.sol";
import "../src/AevumAgentEscrow.sol";
import "../src/AevumSessionEscrow.sol";
import "../src/QDayAgentIdentityAdapter.sol";

contract MockAgentIdentity {
    mapping(uint256 => address) public owners;
    mapping(uint256 => address) public wallets;
    mapping(uint256 => string) public uris;
    mapping(uint256 => bool) public uriReverts;

    function set(uint256 id, address owner, address wallet, string memory uri) external {
        owners[id] = owner;
        wallets[id] = wallet;
        uris[id] = uri;
    }

    function setUriReverts(uint256 id, bool v) external {
        uriReverts[id] = v;
    }

    function burn(uint256 id) external {
        delete owners[id];
    }

    function ownerOf(uint256 id) external view returns (address) {
        require(owners[id] != address(0), "ERC721NonexistentToken");
        return owners[id];
    }

    function getAgentWallet(uint256 id) external view returns (address) {
        require(owners[id] != address(0), "ERC721NonexistentToken");
        return wallets[id];
    }

    function tokenURI(uint256 id) external view returns (string memory) {
        require(owners[id] != address(0) && !uriReverts[id], "no uri");
        return uris[id];
    }
}

contract QDayAgentIdentityAdapterTest is Test {
    MockAgentIdentity identity;
    MockERC8004Registry rep;
    QDayAgentIdentityAdapter adapter;
    address payee = address(0x200);
    address stranger = address(0x300);
    address client = address(0x100);

    function setUp() public {
        identity = new MockAgentIdentity();
        rep = new MockERC8004Registry();
        adapter = new QDayAgentIdentityAdapter(address(identity), address(rep));
        identity.set(0, address(0xAAA), payee, "urn:agent:0");
        identity.set(1, payee, address(0), "urn:agent:1");
    }

    function test_ClaimAndVerify() public {
        vm.prank(payee);
        adapter.claim(0);
        (bool ok, bytes32 id, string memory ep, string memory md,,) = adapter.verifyPayee(payee);
        assertTrue(ok);
        assertEq(id, bytes32(uint256(0)));
        assertEq(ep, "urn:agent:0");
        assertEq(md, "urn:agent:0");
    }

    function test_ClaimFallsBackToOwnerWhenWalletZero() public {
        vm.prank(payee);
        adapter.claim(1);
        (bool ok, bytes32 id,,,,) = adapter.verifyPayee(payee);
        assertTrue(ok);
        assertEq(id, bytes32(uint256(1)));
    }

    function test_StrangerClaimReverts() public {
        vm.prank(stranger);
        vm.expectRevert("Not the agent wallet");
        adapter.claim(0);
    }

    function test_ClaimOfBurnedTokenReverts() public {
        identity.burn(0);
        vm.prank(payee);
        vm.expectRevert("Not the agent wallet");
        adapter.claim(0);
    }

    function test_UnboundIsFalseAndNotAgentZero() public view {
        (bool ok, bytes32 id, string memory ep,, uint256 ema, uint256 n) = adapter.verifyPayee(payee);
        assertFalse(ok);
        assertEq(id, bytes32(0));
        assertEq(bytes(ep).length, 0);
        assertEq(ema, 0);
        assertEq(n, 0);
        (bool bound,) = adapter.boundAgent(payee);
        assertFalse(bound);
    }

    function test_WalletChangedAfterClaimIsFalse() public {
        vm.prank(payee);
        adapter.claim(0);
        identity.set(0, address(0xAAA), stranger, "urn:agent:0");
        (bool ok,,,,,) = adapter.verifyPayee(payee);
        assertFalse(ok);
        vm.prank(stranger);
        adapter.claim(0);
        (ok,,,,,) = adapter.verifyPayee(stranger);
        assertTrue(ok);
    }

    function test_BurnedAfterClaimIsFalseNotRevert() public {
        vm.prank(payee);
        adapter.claim(0);
        identity.burn(0);
        (bool ok,,,,,) = adapter.verifyPayee(payee);
        assertFalse(ok);
    }

    function test_RevertingTokenUriIsFalse() public {
        vm.prank(payee);
        adapter.claim(0);
        identity.setUriReverts(0, true);
        (bool ok,,,,,) = adapter.verifyPayee(payee);
        assertFalse(ok);
    }

    function test_ReputationPassthrough() public {
        vm.prank(payee);
        rep.registerAgent(keccak256("A"), "https://x", "ipfs://m", 9150);
        vm.prank(payee);
        adapter.claim(0);
        (bool ok, bytes32 id,,, uint256 ema,) = adapter.verifyPayee(payee);
        assertTrue(ok);
        assertEq(id, bytes32(uint256(0)), "identity comes from QDay, not the reputation registry");
        assertEq(ema, 9150);
    }

    function test_NoReputationRegistryGivesZeros() public {
        QDayAgentIdentityAdapter a = new QDayAgentIdentityAdapter(address(identity), address(0));
        vm.prank(payee);
        a.claim(0);
        (bool ok,,,, uint256 ema, uint256 n) = a.verifyPayee(payee);
        assertTrue(ok);
        assertEq(ema, 0);
        assertEq(n, 0);
    }

    function test_EscrowConfirmPayee() public {
        AevumAgentEscrow escrow = new AevumAgentEscrow(address(new MockUSD8()), address(0xB0B));
        escrow.setPayeeRegistry(address(adapter), true);
        vm.prank(payee);
        adapter.claim(0);
        (bool ok, bytes32 id, string memory ep,) = escrow.confirmPayee(payee);
        assertTrue(ok);
        assertEq(id, bytes32(0));
        assertEq(ep, "urn:agent:0");
        (ok,,,) = escrow.confirmPayee(stranger);
        assertFalse(ok);
    }

    function test_SessionEscrowRefusesUnverifiedWorker() public {
        MockUSD8 token = new MockUSD8();
        AevumSessionEscrow session = new AevumSessionEscrow(address(token), address(0xB0B));
        session.setPayeeRegistry(address(adapter), true);
        token.mint(client, 1000e6);
        vm.prank(client);
        token.approve(address(session), type(uint256).max);
        address key = address(0x999);
        vm.startPrank(client);
        session.authorizeSession(key, 500e6, block.timestamp + 1 days, 1 days, 5000);
        session.allowSessionWorker(key, stranger);
        vm.stopPrank();
        vm.prank(key);
        vm.expectRevert("Payee not verified in ERC-8004 registry");
        session.createTaskEscrowFor(client, bytes32("t1"), stranger, 10e6, block.timestamp + 1 hours, 5000);
    }
}
