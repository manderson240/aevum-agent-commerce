// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "./AevumAgentEscrow.sol";

/// Only the QDay AgentIdentity functions this adapter calls (ERC-8004 identity registry shape).
interface IAgentIdentity {
    function ownerOf(uint256 agentId) external view returns (address);
    function getAgentWallet(uint256 agentId) external view returns (address);
    function tokenURI(uint256 agentId) external view returns (string memory);
}

/**
 * @title QDayAgentIdentityAdapter
 * @notice Lets the escrows confirm payees through QDay's ERC-8004 AgentIdentity contract.
 * A payee binds itself to an agent id with claim(). Every verifyPayee call re-checks QDay live,
 * so a transferred token or a changed agent wallet makes the payee unverified at once.
 * Reputation fields come from an optional registry that speaks IERC8004PayeeRegistry. No admin, no owner.
 */
contract QDayAgentIdentityAdapter is IERC8004PayeeRegistry {
    IAgentIdentity public immutable agentIdentity;
    IERC8004PayeeRegistry public immutable reputationRegistry;

    /// Stores agent id + 1 so that 0 means unbound and agent id 0 stays usable.
    mapping(address => uint256) private boundPlusOne;

    event AgentClaimed(address indexed payee, uint256 indexed agentId);

    constructor(address _agentIdentity, address _reputationRegistry) {
        require(_agentIdentity != address(0), "Invalid identity address");
        agentIdentity = IAgentIdentity(_agentIdentity);
        reputationRegistry = IERC8004PayeeRegistry(_reputationRegistry);
    }

    /// Bind msg.sender to `agentId`. QDay must name msg.sender as the agent wallet,
    /// or as the token owner when no wallet is set.
    function claim(uint256 agentId) external {
        require(_controls(agentId, msg.sender), "Not the agent wallet");
        boundPlusOne[msg.sender] = agentId + 1;
        emit AgentClaimed(msg.sender, agentId);
    }

    /// Agent id bound to `payee` and whether a binding exists.
    function boundAgent(address payee) external view returns (bool bound, uint256 agentId) {
        uint256 b = boundPlusOne[payee];
        return (b != 0, b == 0 ? 0 : b - 1);
    }

    function verifyPayee(address payee)
        external
        view
        returns (
            bool verified,
            bytes32 agentId,
            string memory endpoint,
            string memory metadataUri,
            uint256 reputationEmaBps,
            uint256 totalEvaluations
        )
    {
        uint256 b = boundPlusOne[payee];
        if (b == 0) return (false, bytes32(0), "", "", 0, 0);
        uint256 id = b - 1;
        if (!_controls(id, payee)) return (false, bytes32(0), "", "", 0, 0);
        string memory uri;
        try agentIdentity.tokenURI(id) returns (string memory u) {
            uri = u;
        } catch {
            return (false, bytes32(0), "", "", 0, 0);
        }
        if (address(reputationRegistry) != address(0)) {
            try reputationRegistry.verifyPayee(payee) returns (bool, bytes32, string memory, string memory, uint256 ema, uint256 n) {
                reputationEmaBps = ema;
                totalEvaluations = n;
            } catch {}
        }
        return (true, bytes32(id), uri, uri, reputationEmaBps, totalEvaluations);
    }

    function _controls(uint256 id, address who) internal view returns (bool) {
        address wallet;
        try agentIdentity.getAgentWallet(id) returns (address w) {
            wallet = w;
        } catch {
            return false;
        }
        if (wallet != address(0)) return wallet == who;
        try agentIdentity.ownerOf(id) returns (address o) {
            return o == who;
        } catch {
            return false;
        }
    }
}
