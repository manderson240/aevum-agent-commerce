# Aevum Agent Commerce

A `tUSD8` escrow that checks who you pay before it locks funds and releases them only for work an oracle scores above a floor. It runs on the Aevum testnet (chain `44005`) with an ERC-8004 registry, a Python SDK and a small web console. I built it solo for Aevum Builder Challenge #1, Confirmation of Payee track. For agent builders who pay other agents.

![Aevum Agent Commerce Architecture](https://raw.githubusercontent.com/manderson240/aevum-agent-commerce/main/docs/architecture_diagram.png)

Demo video (179 s, 2560x1440): https://raw.githubusercontent.com/manderson240/aevum-agent-commerce/main/docs/aevum_commerce_demo.mp4

Live proof page, no wallet: https://manderson240.github.io/aevum-agent-commerce/ reads the payee check, the contracts and every receipt straight from chain `44005` in your browser ([`docs/index.html`](docs/index.html)).

---

## For judges

| Organizer criterion | Evidence |
|---|---|
| UX and presentation | [Live proof page](https://manderson240.github.io/aevum-agent-commerce/) with no wallet, web console `app/payee_ui.py` ([screenshot](docs/payee_ui_screenshot.png)), one command `docker run`, [architecture diagram](docs/architecture_diagram.png), 179 s demo video |
| Demo with visible tx hashes, explorer links and state changes | Video scene 6 lists each hash with its explorer link and the state after the run (payee verified, reputation 9200 bps, 1 evaluation, cancel flow refunded the client). Task states are `ACTIVE`, `DELIVERED`, `COMPLETED` and `REFUNDED`. Every hash is in [Executed transactions](#executed-transactions-on-chain-44005) with a link and in [`docs/aevum_testnet_deployment.json`](docs/aevum_testnet_deployment.json) |
| README with flowcharts, env vars, testnet addresses, reproduction steps, integration detail with API examples, constraints, roadmap | [Sequence diagram](#1-smart-contracts), [Configuration](#configuration), [addresses](#live-qday-aevum-chain-44005-deployment-and-receipts), [Quickstart](#quickstart), [curl example](#2-python-sdk-chunked-event-reader-and-console-api), [Limits](#limits), [Future roadmap](#future-roadmap) |
| Innovation | Payee check and oracle signed quality gate in one escrow ([payee check](src/AevumAgentEscrow.sol#L168-L171), [signed gate](src/AevumAgentEscrow.sol#L209-L237), settled on chain in [`0xb4f5369b...`](https://explorer-test.qday.info/tx/0xb4f5369b09372b263a2ef73475621ceb0b2479f6ef4c2771be6c113c9194e108)). Delivery hash commitment blocks a unilateral cancel ([`cancelTask`](src/AevumAgentEscrow.sol#L271-L274), pinned by `test_SubmitDeliveryBlocksCancelAndSettles`). Proofs are bound to chain id and contract ([digest](src/AevumAgentEscrow.sol#L229-L231), pinned by `test_RevertOnInvalidSignatureAndWrongChainId`) |
| Platform integration (smart accounts, scoped session keys, spending limits, identity) and tested resilient code | Identity: ERC-8004 registry read on every escrow. Scoped session keys with cap, expiry, revocation and a per session worker allowlist: `src/AevumSessionEscrow.sol`, tested, deployed at `0x88b593323c8e0E4ADad9bBB5D59C96229c151b15` on 2026-12-08, and used on chain on 2026-12-09: a session key opened an escrow inside its cap, then the client revoked it ([receipts](#session-key-run-on-aevumsessionescrow-0x88b593323c8e0e4adad9bbb5d59c96229c151b15)). Spending limits: per key cap on chain, and per task and cumulative caps in [`sdk/precheck.py`](#pre-payment-check), which works against the live escrow. `MAX_TASK_TUSD8` in the console. Smart accounts (ERC-4337): not built. Tests: 52 Foundry, 34 pytest, 6 fork tests. RPC calls have timeouts and retries |
| Real-world utility and monetization path | [Pre-payment check](#pre-payment-check): a go or no-go command an agent runs before it funds an escrow, exit code 0 or 1, usable in front of invoice payouts. [Monetization path](#monetization-path): fee options, who pays, and where it would be used |
| Safety (least privilege, session expiry, spend caps, revocation, audit trail) | Session key can only open escrows, never cancel, refund or settle. Expiry, cap, `maxLockup`, a quality floor and a worker allowlist the client sets per session are checked on chain, and the allowlist is dead after a revoke or a new authorize. Off chain, `sdk/precheck.py` adds caps, a revoke switch and a hash chained decision log (edited lines, and removed lines that have a later line after them, are detected). `revokeSession` and `cancelTask` revoke. Both were used on chain ([`revokeSession`](https://explorer-test.qday.info/tx/0x50f66ad326684bb417ca688a647a058685637af9927eb7c3226572ee64d2c194), [`cancelTask`](https://explorer-test.qday.info/tx/0x3038cc3b31e9a238673b62ca60a8198d674086a4d542a04efe587ccbb4e7c447)), and the revoked key reads back as an empty session (command below). Audit trail is the on chain events (`TaskCreated`, `TaskDelivered`, `TaskCompleted`, `TaskRefunded`, `SessionAuthorized`, `SessionRevoked`, `SessionWorkerSet`, `SessionSpend`) plus the precheck ledger |

Both escrows have their source verified on the QDay explorer since 2026-12-10. The session key contract [`AevumSessionEscrow`](https://explorer-test.qday.info/address/0x88b593323c8e0E4ADad9bBB5D59C96229c151b15#code) is a full match. The first escrow [`AevumAgentEscrow`](https://explorer-test.qday.info/address/0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64#code) is a partial match: the code matches, but the metadata hash differs. Steps are in [`docs/verify/`](docs/verify/README.md).

Read-only commands, values read on 2026-12-10 at block 5354740 (they change as the chain grows). They need [Foundry](https://book.getfoundry.sh/) for `cast` and sign nothing:

```bash
R=https://rpc-test.qday.info
E=0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64
cast call $E "requireVerifiedPayee()(bool)" --rpc-url $R          # true
cast call $E "payeeRegistry()(address)" --rpc-url $R              # 0x4595b33f41723c6f70F60adf05A69c8D2AB978e2
cast call $E "verifierOracle()(address)" --rpc-url $R             # 0x030e513B96A0B419942f4D6ECB250f172344585e
cast call $E "confirmPayee(address)(bool,bytes32,string,uint256)" \
  0x030e513B96A0B419942f4D6ECB250f172344585e --rpc-url $R         # true, agent id 0x2c7fb9c0..., endpoint, 9200
cast call $E "confirmPayee(address)(bool,bytes32,string,uint256)" \
  0x000000000000000000000000000000000000dEaD --rpc-url $R         # false, zero id, "", 0
cast receipt 0xb4f5369b09372b263a2ef73475621ceb0b2479f6ef4c2771be6c113c9194e108 --rpc-url $R   # completeTaskWithProof, block 4118238
cast call $E "createTaskEscrow(bytes32,address,uint256,uint256,uint256)" $(cast keccak judge) \
  0x000000000000000000000000000000000000dEaD 1 9999999999 8000 --rpc-url $R # reverts "Payee not verified in ERC-8004 registry"
S=0x88b593323c8e0E4ADad9bBB5D59C96229c151b15
cast call $S "sessions(address,address)(uint256,uint256,uint256,uint256,uint256)" \
  0x030e513B96A0B419942f4D6ECB250f172344585e 0x3B3782E2E81E5EE80354B489c0a54f4E3e0a5c67 --rpc-url $R  # 0 0 0 0 0
```

The last call reads the session key from the 2026-12-09 run. All five fields are zero because `revokeSession` deletes the session. A key that only expired would still show its cap and spend (1000000 and 1000000).

### Measured on chain `44005` (2026-12-10)

**Claim against the baseline.** Paying a payee whose address has one wrong character: a plain `tUSD8` `transfer` of 1.0 tUSD8 goes through, and this escrow refuses it. Both are read-only calls from the same funded address (balance 5.0 tUSD8) to `0x030e513B96A0B419942f4D6ECB250f172344585f`, the registered payee with its last character changed. `R` and `E` are set in the block above:

```bash
T=0x456569838f1d43009A91ebA4263147Afd7233483
P=0x030e513B96A0B419942f4D6ECB250f172344585e
TYPO=0x030e513B96A0B419942f4D6ECB250f172344585f
cast call $T "transfer(address,uint256)(bool)" $TYPO 1000000 --from $P --rpc-url $R      # true: the funds would leave
cast call $E "createTaskEscrow(bytes32,address,uint256,uint256,uint256)" $(cast keccak judge) $TYPO 1000000 9999999999 8000 \
  --from $P --rpc-url $R                                                                  # reverts "Payee not verified in ERC-8004 registry"
```

**Worst case across the live runs.** The README lists 21 transactions: 3 contract creations and 18 state changing calls (registration, approvals, registry links and the 3 flows). 21 of 21 have status 1. The costliest call was the session key `createTaskEscrowFor` at 278,383 gas, not counting the creations. Counted from the first transaction of a flow to its last, the slowest flow was settle at 16 blocks (`approve` 4118222 to payout 4118238), then the session key run at 15 and cancel at 4. Both escrows hold 0 tUSD8 today, so no run stranded funds. Settle paid 1.0 tUSD8 out and the two cancels refunded 0.5 and 1.0. In these runs the client, worker and oracle are one address I control, `0x030e513B96A0B419942f4D6ECB250f172344585e`, so the receipts show where the escrow sent money, not that two parties traded.

**What breaks when a guard is removed.** Each row was run live against chain `44005` with `sdk/precheck.py` or `cast`, on a fresh ledger:

| Guard removed | Request | With the guard | Without it |
|---|---|---|---|
| Total cap (`--total-cap 1`) | 0.5 then 0.75 tUSD8 to the registered payee | second request denied, "over total cap" | flag left out, so the default cap of 1000 applies: both allowed, 1.25 tUSD8 committed against a 1.0 budget |
| Endpoint check (`--expected-endpoint`) | 0.25 tUSD8, caller expects `https://other.example/v1` | denied, "endpoint mismatch" | allowed, the payee's real endpoint is never compared |
| Payee check (ERC-8004 lookup) | 1.0 tUSD8 to the one character typo address | escrow reverts, precheck denies "payee not verified" | a plain `transfer` (no escrow) returns true, the funds go to an unregistered address |

**Seven escrow guards, removed one at a time.** `bash scripts/ablate_guards.sh` copies the repo to a temporary folder, deletes one `require` from `src/AevumAgentEscrow.sol`, and reruns the matching attack in [`test/GuardAblation.t.sol`](test/GuardAblation.t.sol) on a local Foundry chain. Nothing is sent to chain `44005`. Each attack is a 1.0 tUSD8 payment that should not happen. With the guard in place, each test also checks that the revert came from that guard and not from another check:

| Guard removed (its revert message) | Bad payment the test tries | tUSD8 moved with the guard | Without it |
|---|---|---|---|
| "Payee not verified in ERC-8004 registry" | client locks funds in an escrow for an address that is not in the registry | 0 | 1.0 |
| "Quality score below requirement" | oracle signs 7400 for a task that asked for 8500, the worker is paid | 0 | 1.0 |
| "Invalid verifier signature" | a proof signed by a key that is not the oracle pays the worker | 0 | 1.0 |
| "Deliverable hash mismatch" | the worker committed output A, a proof for output B pays | 0 | 1.0 |
| "Task cannot be cancelled after delivery or settlement" | the client cancels after the worker delivered and takes the money back | 0 | 1.0 |
| "Deadline not yet reached" | the client refunds an hour before the deadline | 0 | 1.0 |
| "Deadline must be in future" | the client opens a task with a past deadline and refunds it in the same block, so the worker never had time to work | 0 | 1.0 (back to the client) |

The script printed `0` with the guard and `1000000` (1.0 tUSD8, `6` decimals) without it for all 7 rows on 2026-12-10. The escrow has 26 `require` checks in all. The other 19 are not ablated: the input checks (zero worker, zero amount, quality above 100 percent, duplicate task id, zero output hash), the constructor and setter zero address checks (token, oracle, oracle again in the setter), the task state checks ("Task is not active", "Task is not active or delivered", "Task is not refundable"), the caller checks (only the worker submits, only the client or worker cancels), the 4 token transfer success checks, and the owner and reentrancy checks. The chain id and contract address inside the signed digest are not a `require` and are not ablated either. Removing them also changes what the oracle signs, so this kind of test cannot isolate them. `test_RevertOnInvalidSignatureAndWrongChainId` covers them instead.

**Trade-off.** The checks cost gas and a wait. My settle flow used 471,512 gas in 4 transactions (`approve` 55,580, `createTaskEscrow` 239,244, `submitDelivery` 60,993, `completeTaskWithProof` 115,695, read with `cast receipt <hash> gasUsed`). One plain `tUSD8` `transfer` of 1.0 to a new address is 62,874 gas (`cast estimate $T "transfer(address,uint256)" $TYPO 1000000 --from $P --rpc-url $R`). That is about 7.5 times the gas (the transfer figure is an estimate, the escrow figures are receipts). The payee is also paid only after delivery and the oracle signature, so in my run the whole settle flow took 16 blocks from `approve` to payout, where a transfer lands in one.

**Integrity checklist.**

| Check | Value | How to confirm |
|---|---|---|
| Chain id | `44005` | `cast chain-id --rpc-url $R` |
| Escrow | `0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64`, source verified (partial match) | explorer `#code` tab |
| Session escrow | `0x88b593323c8e0E4ADad9bBB5D59C96229c151b15`, source verified (full match) | explorer `#code` tab |
| Registry | `0x4595b33f41723c6f70F60adf05A69c8D2AB978e2` | `cast call $E "payeeRegistry()(address)" --rpc-url $R` |
| Deployed escrow source | commit `b9bb2f8`, same `src/AevumAgentEscrow.sol` as `main` | `git diff b9bb2f8 HEAD -- src/AevumAgentEscrow.sol` is empty |
| Transactions | 21 of 21 hashes in this README have status 1 | `cast receipt <hash> status --rpc-url $R` |
| Tests | 52 Foundry, 6 fork, 34 pytest, 10 Shanghai safe bytecode blobs | commands under [Tests](#tests) and Quickstart |

---

## Quickstart

### Option A: Packaged Docker Image (Live QDay Aevum Chain 44005 Mode)

```bash
git clone https://github.com/manderson240/aevum-agent-commerce.git
cd aevum-agent-commerce

docker build -t aevum-agent-commerce .
docker run --rm -p 8784:8784 aevum-agent-commerce
# Open http://127.0.0.1:8784 to verify payees live against Chain 44005 (no private key required)
```

### Option B: Local Foundry and Python verification

```bash
# Solidity unit tests (52/52 including 256 run fuzz tests)
# Needs forge-std: forge install foundry-rs/forge-std --no-git
forge test --no-match-path 'test/fork/*' -vv

# Shanghai EVM bytecode safety check (required for QDay Aevum)
python3 scripts/check_shanghai.py

# Live QDay Aevum fork tests against real tUSD8 and the real AgentIdentity (Chain 44005, no faucet funds needed)
forge test --match-path 'test/fork/*' --fork-url aevum -vv

# Python SDK, Confirmation of Payee UI and guardrail and precheck tests (34/34)
uv sync --all-extras
uv run pytest -q

# Local Anvil end-to-end verification (Shanghai hardfork, real ERC-8004 lookup + ECDSA payout)
uv run python scripts/e2e_anvil_demo.py

# Interactive UI in Live Chain 44005 mode (or pass --offline for sample directory)
uv run python app/payee_ui.py
```

Output from a run of the test commands above:

```text
$ forge test --no-match-path 'test/fork/*'
Suite result: ok. 12 passed; 0 failed; 0 skipped
Suite result: ok. 25 passed; 0 failed; 0 skipped
Suite result: ok. 7 passed; 0 failed; 0 skipped
Suite result: ok. 8 passed; 0 failed; 0 skipped
$ python3 scripts/check_shanghai.py
OK: 10 bytecode blobs verified Shanghai-safe.
$ forge test --match-path 'test/fork/*' --fork-url aevum
[PASS] test_RealAdapterInFreshEscrow() (gas: 1727893)
[PASS] test_RealAgentClaimAndVerify() (gas: 97072)
[PASS] test_RealNonexistentAgentIsRefused() (gas: 44568)
[PASS] test_RealStrangerClaimReverts() (gas: 40832)
Suite result: ok. 4 passed; 0 failed; 0 skipped
[PASS] test_ForkConfirmPayeeAndRealTusd8Settlement() (gas: 3487710)
[PASS] test_RealTusd8MetadataAndDomain() (gas: 43795)
Suite result: ok. 2 passed; 0 failed; 0 skipped
$ uv run pytest -q
34 passed in 2.31s
```

![Confirmation of Payee Web Console Screenshot](docs/payee_ui_screenshot.png)

---

## How it works

### 1. Smart Contracts

- [`src/AevumAgentEscrow.sol`](src/AevumAgentEscrow.sol) (deployed commit: [`b9bb2f8b`](https://github.com/manderson240/aevum-agent-commerce/blob/b9bb2f8b45aef229fb688278f5bbe0a53f8faf6e/src/AevumAgentEscrow.sol))
  - Commit `b9bb2f8` is on no branch. It is the commit I deployed from. `main` holds the same `src/AevumAgentEscrow.sol`, and `git diff b9bb2f8 HEAD -- src/AevumAgentEscrow.sol` is empty. The only change under `src/` since then is the added `src/AevumSessionEscrow.sol`, which I deployed separately on 2026-12-08 (see Deployed contracts).
- [`src/MockERC8004Registry.sol`](src/MockERC8004Registry.sol) / companion [`ERC8004AgentRegistry.sol`](https://github.com/manderson240/erc8004-agent-reputation/blob/b6cf1a28173d55d6282b1cb227b3c40f934e6650/src/ERC8004AgentRegistry.sol)

### QDay `AgentIdentity` adapter (written and tested, not deployed)

[`src/QDayAgentIdentityAdapter.sol`](src/QDayAgentIdentityAdapter.sol) lets an escrow confirm payees through QDay's own `AgentIdentity` contract instead of my registry. It implements the same `verifyPayee` interface. A payee calls `claim(agentId)` once from its own address. The adapter accepts the claim only if QDay says that address is the agent wallet, or the token owner when no wallet is set. It has no admin and no owner. Every `verifyPayee` call asks QDay again, so a transferred token, a changed wallet or a burned token makes the payee unverified. The unit tests show this on a mock of the contract. The fork tests against the live contract cover agent 1 and the claim path only. An unclaimed address returns false, and agent id 0 is not confused with unclaimed. The endpoint and metadata fields are the agent's `tokenURI`. If I pass my registry as the reputation source, only the score and evaluation count come from it.

I read the `AgentIdentity` interface from the selectors in its implementation contract, which is not source verified, so the adapter assumes the ERC-8004 reference shape. [`script/DeployQDayAdapter.s.sol`](script/DeployQDayAdapter.s.sol) deploys it and lists the `cast` commands to switch an escrow. I have not run either. Tests:

```bash
forge test --match-path test/QDayAgentIdentityAdapter.t.sol                              # 12 passed
forge test --match-path test/fork/QDayAdapterFork.t.sol --fork-url aevum -vv             # 4 passed, real AgentIdentity
```

Task states follow `NONE -> ACTIVE -> DELIVERED -> COMPLETED` (or `REFUNDED`):

1. **Confirmation of Payee (`confirmPayee(address)` / `requireVerifiedPayee`)**: Queries `IERC8004PayeeRegistry.verifyPayee(worker)` before locking `tUSD8` escrow in `createTaskEscrow`, returning verified status, `agentId`, HTTPS endpoint, and EMA reputation score, or reverting on unverified recipients (`"Payee not verified in ERC-8004 registry"`).
2. **Delivery Commitment Lock (`submitDelivery(bytes32,bytes32)`)**: Moves the task to `DELIVERED` once the worker commits `outputHash`, blocking unilateral client `cancelTask` while keeping post-deadline `refundExpiredEscrow` available.
3. **Domain-Separated Oracle Settlement (`completeTaskWithProof`)**: Verifies EIP-191 `ecrecover` over `keccak256(abi.encodePacked(taskId, nonce, qagScore, outputHash, block.chainid, address(this)))` against `verifierOracle`, increments `taskNonces[taskId]`, checks `outputHash` equality if `DELIVERED`, enforces `qagScore >= minQualityBps`, and transfers locked `tUSD8`.
4. **Revocation & Timeout Refunds (`cancelTask`, `refundExpiredEscrow`)**: Lets either party revoke an `ACTIVE` escrow before delivery, or refunds expired unclaimed escrows to the client after `deadline`.

```mermaid
sequenceDiagram
    autonumber
    actor Client as Client agent
    participant Registry as ERC-8004 Registry
    participant Token as tUSD8 / MockUSD8
    participant Escrow as AevumAgentEscrow
    actor Worker as Worker agent
    actor Oracle as Verifier oracle

    Client->>Escrow: confirmPayee(Worker) -> Registry.verifyPayee(Worker)
    Registry-->>Client: verified=true, endpoint, reputationEmaBps
    Client->>Token: approve(Escrow, amount)
    Client->>Escrow: createTaskEscrow(taskId, Worker, amount, deadline, minQualityBps)
    alt Pre-delivery cancellation
        Client->>Escrow: cancelTask(taskId)
        Escrow->>Token: transfer(Client, amount)
    else Delivery and verified settlement
        Worker->>Escrow: submitDelivery(taskId, outputHash)
        Worker->>Escrow: completeTaskWithProof(taskId, qagScore, outputHash, v, r, s)
        Escrow->>Token: transfer(Worker, amount)
    end
    opt Separate oracle transaction after settlement
        Oracle->>Registry: recordEvaluation(agentId, qagScore, rubricHash, v, r, s)
    end
```

### Scoped session keys (`AevumSessionEscrow`, deployed 2026-12-08, used on chain 2026-12-09)

`src/AevumSessionEscrow.sol` extends the escrow. A client calls `authorizeSession(key, cap, expiry, maxLockup, minQualityBps)` with a tUSD8 cap, a unix expiry, the longest escrow deadline the key may set (seconds from now) and the lowest quality threshold it may set, which must be above zero. That key can then call `createTaskEscrowFor(client, ...)` to open escrows funded from the client's tUSD8 allowance, until the cumulative cap is used or the expiry passes. The client calls `revokeSession(key)` to stop it at once. Escrows already opened stay as they are. The client must also name each worker the key may pay with `allowSessionWorker(key, worker)`. The list is empty at the start of every session, and a revoke or a new `authorizeSession` empties it again, so an old worker cannot come back. `disallowSessionWorker` removes one. The key may not name itself as worker, may not pay a worker outside that list, may not set a deadline past `maxLockup` and may not set `minQualityBps` below the floor, so it cannot lock funds for good or make any oracle score pay out. The key can only open escrows. It cannot cancel, refund, settle or change settings, and a refund always goes to the client. Confirmation of Payee runs on every escrow the key opens, with the same revert message. Re-authorizing a key replaces its session and resets the spent amount. The cap counts what the key committed and does not go back up when an escrow is later refunded.

`test/AevumSessionEscrow.t.sol` covers the cap (fuzzed), expiry (fuzzed and a warp past expiry), revocation, an unauthorized key, another client's funds, Confirmation of Payee, and the lockup attack an independent review found (a registered key naming itself worker with a maximum deadline and zero quality threshold). I removed each of the six checks (cap, expiry, no self worker, max lockup, quality floor, worker allowlist) one at a time and tests failed each time, then restored them.

### 2. Python SDK, chunked event reader and console API

- [`sdk/aevum_agent.py`](sdk/aevum_agent.py):
  - `AevumAgentCommerce.confirm_payee_rpc(worker_address)` and `check_registry_details_rpc(payee_address)` query Chain `44005` contracts with explicit 15s HTTP timeouts and 3x backoff retries.
  - `fetch_recent_events_rpc(from_block, to_block)` splits `eth_getLogs` queries into `<=1,000`-block chunks (`AEVUM_MAX_LOG_RANGE = 1000`) to obey QDay Aevum RPC limits.
  - `compute_completion_digest(...)`, `sign_completion_proof(...)`, and `recover_completion_signer(...)` compute byte-identical EIP-191 proofs matching Solidity.
  - `generate_a2ui_escrow_card(task)` emits declarative A2UI 1.0 UI cards.
- [`app/payee_ui.py`](app/payee_ui.py): Interactive browser console and HTTP API on port `8784`:
  - `GET /`: Injection-safe Web console (zero `innerHTML`, uses DOM `textContent` and validated `https://explorer-test.qday.info/` links) with verified live Chain `44005` default lookup and unverified `0x...dEaD` guardrail preset.
  - `GET /health`: Returns active mode (`live` / `offline`), `chain_id`, contract addresses, and per-task budget cap (`MAX_TASK_TUSD8`, default `1000.0`).
  - `GET /api/activity`: Returns recorded Chain `44005` receipts plus live `fetch_recent_events_rpc` escrow events.
  - `POST /api/confirm-payee`: Validates EVM address format (`Web3.is_address`) and runs pre-flight Confirmation of Payee lookup.

Example, run locally in offline mode with no keys. `uv run python app/payee_ui.py --offline --port 8791`, then:

```bash
curl -s -X POST localhost:8791/api/confirm-payee \
  -H 'Content-Type: application/json' \
  -d '{"payee":"0x0000000000000000000000000000000000000200","expected_endpoint":"https://agent.example.com"}'
```

```json
{
  "payee": "0x0000000000000000000000000000000000000200",
  "verified": true,
  "agent_id": "0x1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a",
  "endpoint": "https://payee.example/v1",
  "reputation_ema_bps": 9150,
  "source": "local-directory",
  "escrow_address": "0x1234567890123456789012345678901234567890",
  "registry_address": "0x4595b33f41723c6f70F60adf05A69c8D2AB978e2",
  "chain_id": 44005,
  "endpoint_match": "mismatch"
}
```

This reply comes from the built in sample directory (`source` is `local-directory`), so `reputation_ema_bps` is sample data and not a chain read. Without `--offline` the app reads Chain `44005`. An address that is not registered returns `"verified": false` with an empty `endpoint`. A malformed address returns `{"error": "Invalid EVM payee address"}`. The body key is `payee`.
  - `POST /api/prepare-escrow`: Enforces budget cap (`0 < amount_usd8 <= MAX_TASK_TUSD8`), score bounds (`0..10000`), and verified-payee gate before signing a completion proof.

---

## Live QDay Aevum Chain `44005` deployment and receipts

Aligned with [qday-io/aevum-starter-kit](https://github.com/qday-io/aevum-starter-kit) (`https://rpc-test.qday.info`, Chain ID `44005`, legacy Type-0 txs, `evm_version = "shanghai"`). Both escrows have their source verified on the explorer (session escrow full match, first escrow partial match). The exact deployed source commits are linked below and recorded in [`docs/aevum_testnet_deployment.json`](docs/aevum_testnet_deployment.json):

- **Participant / Oracle / Registered Worker**: `0x030e513B96A0B419942f4D6ECB250f172344585e`
- **Live `tUSD8` Token**: [`0x456569838f1d43009A91ebA4263147Afd7233483`](https://explorer-test.qday.info/address/0x456569838f1d43009A91ebA4263147Afd7233483) (`6` decimals, EIP-2612 + EIP-3009)
- **Live `ERC8004AgentRegistry`**: [`0x4595b33f41723c6f70F60adf05A69c8D2AB978e2`](https://explorer-test.qday.info/address/0x4595b33f41723c6f70F60adf05A69c8D2AB978e2)
  - Source commit: [`src/ERC8004AgentRegistry.sol` @ `b6cf1a2`](https://github.com/manderson240/erc8004-agent-reputation/blob/b6cf1a28173d55d6282b1cb227b3c40f934e6650/src/ERC8004AgentRegistry.sol)
  - CREATE Tx: [`0xfbf843e0c4b3cb807872fabca096f8883bd3413d81dc193675af703163f2670d`](https://explorer-test.qday.info/tx/0xfbf843e0c4b3cb807872fabca096f8883bd3413d81dc193675af703163f2670d)
- **Live `AevumAgentEscrow`**: [`0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64`](https://explorer-test.qday.info/address/0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64)
  - Source commit: [`src/AevumAgentEscrow.sol` @ `b9bb2f8`](https://github.com/manderson240/aevum-agent-commerce/blob/b9bb2f8b45aef229fb688278f5bbe0a53f8faf6e/src/AevumAgentEscrow.sol)
  - Commit `b9bb2f8` is on no branch. It is the commit I deployed from. `main` holds the same `src/AevumAgentEscrow.sol`, and `git diff b9bb2f8 HEAD -- src/AevumAgentEscrow.sol` is empty. The only change under `src/` since then is the added `src/AevumSessionEscrow.sol`, which I deployed separately on 2026-12-08 (see Deployed contracts).
  - CREATE Tx: [`0x456d4103e6c983dbcb3519dbd363428345fc0d8da48b3ca93fb135284eee461a`](https://explorer-test.qday.info/tx/0x456d4103e6c983dbcb3519dbd363428345fc0d8da48b3ca93fb135284eee461a)
  - `setPayeeRegistry` Config Tx: [`0xe5c10a87ddda1a661ab4f0df5899cfdd0c4224177ec9558cccce78c9993e5d51`](https://explorer-test.qday.info/tx/0xe5c10a87ddda1a661ab4f0df5899cfdd0c4224177ec9558cccce78c9993e5d51)

### Executed transactions on Chain `44005`

1. **`registerAgent`** (block `4118216`): [`0x0de99e26e50d436f849b026b6ba5555b9a2a7b0ab46cded74f986c5efeec2c1d`](https://explorer-test.qday.info/tx/0x0de99e26e50d436f849b026b6ba5555b9a2a7b0ab46cded74f986c5efeec2c1d)
2. **`approve_tUSD8` (`1.0 tUSD8`)** (block `4118222`): [`0x1740913a49c3d394a0d0f527c364141c97fc18b8aba3f728b8731d19c6f91a28`](https://explorer-test.qday.info/tx/0x1740913a49c3d394a0d0f527c364141c97fc18b8aba3f728b8731d19c6f91a28)
3. **`createTaskEscrow` (`TASK-AEVUM-LIVE-1795639978`, `1.0 tUSD8`)** (block `4118226`): [`0xf32947b9bb276efa42032c7b82a504975d34986c288823292acde0044440b280`](https://explorer-test.qday.info/tx/0xf32947b9bb276efa42032c7b82a504975d34986c288823292acde0044440b280)
4. **`submitDelivery`** (block `4118234`): [`0xa3f0da5dbbc39f1eb74c85085fc96601a9a7547b3d592a2c98937577056b4018`](https://explorer-test.qday.info/tx/0xa3f0da5dbbc39f1eb74c85085fc96601a9a7547b3d592a2c98937577056b4018)
5. **`completeTaskWithProof` (`9200` bps QAG)** (block `4118238`): [`0xb4f5369b09372b263a2ef73475621ceb0b2479f6ef4c2771be6c113c9194e108`](https://explorer-test.qday.info/tx/0xb4f5369b09372b263a2ef73475621ceb0b2479f6ef4c2771be6c113c9194e108)
6. **`recordEvaluation` (separate oracle transaction, `9200` bps EMA -> `totalEvaluations = 1`)** (block `4119030`): [`0x5226bbb51ed1a408021195f07b7070a795632a67b8b87a5418e75d786e7a9d31`](https://explorer-test.qday.info/tx/0x5226bbb51ed1a408021195f07b7070a795632a67b8b87a5418e75d786e7a9d31)
7. **Revocation Demo (`TASK-AEVUM-CANCEL-LIVE-1795640916`, `0.50 tUSD8` `approve -> createTaskEscrow -> cancelTask`)**: [`0x2589d7cc...`](https://explorer-test.qday.info/tx/0x2589d7cc40cd3add1fcf50996c1a5e635fddd27c687c658117a3018d303d785f) (block `4119145`), [`0xa8223c63...`](https://explorer-test.qday.info/tx/0xa8223c6312e46ac92fc864020a27c46d4ff58ec803b89bc6d40a079a1ff76423) (block `4119147`), [`0x3038cc3b...`](https://explorer-test.qday.info/tx/0x3038cc3b31e9a238673b62ca60a8198d674086a4d542a04efe587ccbb4e7c447) (block `4119149`)
8. **Unverified Payee Guardrail Proof**: Live `eth_call` `createTaskEscrow` targeting `0x000000000000000000000000000000000000dEaD` reverts with `"Payee not verified in ERC-8004 registry"`.

#### Session key run on `AevumSessionEscrow` (`0x88b593323c8e0E4ADad9bBB5D59C96229c151b15`)

`script/OpenSession.s.sol` ran once on 2026-12-09. The client `0x030e513B96A0B419942f4D6ECB250f172344585e` authorized a fresh session key `0x3B3782E2E81E5EE80354B489c0a54f4E3e0a5c67`, the key opened one escrow for the client (task id `0x7f3c43a2da0af5a21b1ed91d29ff11cc624c7ef775b37fa3a79dc7fe05c65366`), then the client revoked the key and cancelled the escrow. All 7 transactions succeeded. Receipt file: [`docs/aevum_session_receipt.json`](docs/aevum_session_receipt.json).

1. client `approve` 1.0 tUSD8 to the session escrow (block `5333723`): [`0xe918db3b485ee8018f5dbb447249fcd8f055e29c16a9f89c4254c4167688c5d2`](https://explorer-test.qday.info/tx/0xe918db3b485ee8018f5dbb447249fcd8f055e29c16a9f89c4254c4167688c5d2)
2. client `authorizeSession` (cap 1.0 tUSD8, 1 hour expiry, 1 hour `maxLockup`, floor 8000 bps) (block `5333725`): [`0x48306d1b3ebfb7e12010810734911d8f5a9761bbf2abe3b0bbdcf3fc403af887`](https://explorer-test.qday.info/tx/0x48306d1b3ebfb7e12010810734911d8f5a9761bbf2abe3b0bbdcf3fc403af887)
3. client `allowSessionWorker` (my registered payee) (block `5333728`): [`0x0f5ca766dea01dc1aac03f09c246db03779fb49c3ead3c25397ae02d8fb5fdd4`](https://explorer-test.qday.info/tx/0x0f5ca766dea01dc1aac03f09c246db03779fb49c3ead3c25397ae02d8fb5fdd4)
4. client sends the session key a 0.001 gas float (block `5333730`): [`0xc58608f8083cfebc9e1e565129d9b25844bd1f9beecde5357f35db24c9237c88`](https://explorer-test.qday.info/tx/0xc58608f8083cfebc9e1e565129d9b25844bd1f9beecde5357f35db24c9237c88)
5. **session key** `createTaskEscrowFor` (1.0 tUSD8, quality 8500 bps, Confirmation of Payee passed) (block `5333732`): [`0x331406386f839da3edf0feb009f754d67b46d9869656d700b3b395b334306b18`](https://explorer-test.qday.info/tx/0x331406386f839da3edf0feb009f754d67b46d9869656d700b3b395b334306b18)
6. client `revokeSession` (block `5333735`): [`0x50f66ad326684bb417ca688a647a058685637af9927eb7c3226572ee64d2c194`](https://explorer-test.qday.info/tx/0x50f66ad326684bb417ca688a647a058685637af9927eb7c3226572ee64d2c194)
7. client `cancelTask`, 1.0 tUSD8 refunded to the client (block `5333738`): [`0x4d0d170713bef4cbd8e55353a15ffcb5b61ce4c57c542b277a9729e22cc15373`](https://explorer-test.qday.info/tx/0x4d0d170713bef4cbd8e55353a15ffcb5b61ce4c57c542b277a9729e22cc15373)

## Pre-payment check

`sdk/precheck.py` is the go or no-go an agent runs before it funds an escrow. It needs no key and sends nothing. It runs the Confirmation of Payee lookup, compares the endpoint you expected with the one in the registry, and applies a policy: a per task cap, a cumulative cap, an optional payee allowlist and a revoke switch. Exit code `0` means allow and `1` means deny, so a payout script can gate on it. Every decision, allowed or denied, is appended to a JSONL ledger where each row holds the hash of the row before. The cumulative cap is read back from that ledger, and it is read under an exclusive file lock (`fcntl.flock` on a sidecar `.lock` file), so parallel processes on one machine cannot overspend it. The lock follows symlinks, but every caller must use the same real file: hardlinks and bind mounts of the ledger take a different lock, and deleting the `.lock` file mid-run defeats it. It does not work across machines or on a network file system. A ledger that fails its own check denies everything.

```bash
uv run python -m sdk.precheck 0x0000000000000000000000000000000000000200 --offline \
  --amount 10 --total-cap 15 --ledger precheck_ledger.jsonl    # exit 0
# the same command again: "over total cap", exit 1
uv run python -m sdk.precheck x --revoke --ledger precheck_ledger.jsonl   # deny everything from now on
uv run python -m sdk.precheck x --verify-ledger --ledger precheck_ledger.jsonl
```

Drop `--offline` to read the live escrow on chain `44005` (`0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64` unless `--escrow` or `ESCROW_ADDRESS` says otherwise). `--expected-endpoint https://host/...` adds the host comparison.

A live run on 2026-12-10 against chain `44005`, with a fresh ledger and a 1.0 tUSD8 total cap. It needs no key and sends nothing. Each JSON result is shown on one line, followed by the exit code:

```text
$ uv run python -m sdk.precheck 0x030e513B96A0B419942f4D6ECB250f172344585e --amount 0.5 --total-cap 1 --ledger precheck_ledger.jsonl
{"allow": true, "reasons": [], "payee": "0x030e513B96A0B419942f4D6ECB250f172344585e", "amount": 0.5}
exit 0
$ uv run python -m sdk.precheck 0x030e513B96A0B419942f4D6ECB250f172344585e --amount 0.75 --total-cap 1 --ledger precheck_ledger.jsonl
{"allow": false, "reasons": ["over total cap"], "payee": "0x030e513B96A0B419942f4D6ECB250f172344585e", "amount": 0.75}
exit 1
$ uv run python -m sdk.precheck 0x030e513B96A0B419942f4D6ECB250f172344585e --amount 0.25 --total-cap 1 --expected-endpoint https://other.example/v1 --ledger precheck_ledger.jsonl
{"allow": false, "reasons": ["endpoint mismatch"], "payee": "0x030e513B96A0B419942f4D6ECB250f172344585e", "amount": 0.25}
exit 1
$ uv run python -m sdk.precheck 0x000000000000000000000000000000000000dEaD --amount 0.1 --total-cap 1 --ledger precheck_ledger.jsonl
{"allow": false, "reasons": ["payee not verified"], "payee": "0x000000000000000000000000000000000000dEaD", "amount": 0.1}
exit 1
$ uv run python -m sdk.precheck x --verify-ledger --ledger precheck_ledger.jsonl
{"ledger_ok": true, "bad_line": 0}
exit 0
```

`tests/test_precheck.py` pins each reason, the cumulative cap across fresh processes, the revoke switch and the tamper cases.

---

## Monetization path

Nothing charges a fee today. The deployed escrow pays the full locked amount to the worker. The natural place for revenue is a small basis point fee taken from the amount at `completeTaskWithProof`, paid by the worker out of the escrow, or by the client on top of it. The other option is a flat fee for the Confirmation of Payee lookup and the quality oracle, paid to whoever runs the verifier. I have not picked a rate and have no usage data to base one on. The contract change is small: a `feeBps` and a `feeRecipient` fixed at deploy, and `completeTaskWithProof` pays `amount * feeBps / 10000` to the recipient and the rest to the worker. `cancelTask` and `refundExpiredEscrow` take no fee, so a client pays only for work that passed the quality gate. The precheck ledger above records every decision, allowed or denied, with its amount, which is the usage data a rate would be set from. Teams would use the SDK (`sdk/aevum_agent.py`) or the Docker image (`app/payee_ui.py`) in front of invoice payouts, contractor payments and agent tasks. The read path needs no key. A fee would be a new contract version and a new deploy, and would need the verifier oracle to be run by a party other than the buyer.

---

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `AEVUM_UI_MODE` | `live` (in CLI `main()` and Docker, `offline` via `--offline`) | Switches between live Chain `44005` RPC lookups and local sample directory |
| `AEVUM_RPC_URL` | `https://rpc-test.qday.info` | QDay Aevum Testnet JSON-RPC endpoint (`44005`, legacy Type-0 txs) |
| `ESCROW_ADDRESS` | `0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64` | Deployed `AevumAgentEscrow` address |
| `ERC8004_REGISTRY_ADDRESS` | `0x4595b33f41723c6f70F60adf05A69c8D2AB978e2` | Deployed `ERC8004AgentRegistry` address |
| `TUSD8_ADDRESS` | `0x456569838f1d43009A91ebA4263147Afd7233483` | `tUSD8` stablecoin (`6` decimals) |
| `MAX_TASK_TUSD8` | `1000.0` | Per-task escrow preparation budget cap in the console UI |
| `AEVUM_CHAIN_ID` | `44005` | Chain id the console signs for |
| `PRIVATE_KEY` | unset | Fallback signer for `forge script` and `run_live_aevum_settlement.py` when no `--keystore` is given |
| `VERIFIER_ORACLE` | the deployer address | Oracle allowed to post quality proofs, read by the deploy scripts |
| `REQUIRE_VERIFIED_PAYEE` | `true` | Deploy time switch for the ERC-8004 payee gate |
| `DEMO_ORACLE_PRIVATE_KEY` | a fixed throwaway key (`0x11...11`) | Signs quality proofs in the console demo only |
| `HOST` / `PORT` | `127.0.0.1` / `8784` | Console bind address |
| `--keystore <name>` | none | Optional encrypted Foundry keystore for `forge script` and `run_live_aevum_settlement.py`. I signed the deploys with `PRIVATE_KEY` from `.env` instead |

---

## Tests

```bash
forge test --no-match-path 'test/fork/*'   # 52 passed (8 escrow, 25 session key, 12 QDay adapter, 7 guard ablation)
uv run pytest -q                           # 34 passed
```

## Limits

- **Session keys are not smart accounts**: I did not build ERC-4337, a bundler or a paymaster. A session key here is an ordinary address that the client authorizes inside the escrow contract. It covers a per key spend cap, an expiry and revocation. It does not cover gas sponsorship, batched calls, account recovery or signature validation for contract wallets. The client still needs a normal tUSD8 `approve` to the escrow, and the cap only limits what the key can pull through that allowance.
- **Session keys are a second contract**: the first escrow has no session support. The session contract at `0x88b593323c8e0E4ADad9bBB5D59C96229c151b15` has one on chain run (authorize, allow worker, key opens an escrow, revoke, cancel). The worker in that run is my own registered address, because it is the only verified payee in my registry. The demo video and screenshots show the first escrow only.
- **A colluding worker needs the client's help**: the key can only pay workers on the client's allowlist, so it cannot invent a second address. If the client lists a worker the key controls, the loss is bounded by the cap, the funds stay locked for at most `maxLockup`, and payout needs an oracle signed score at or above the quality floor. The allowlist is empty until the client fills it, so a session that has no worker listed pays nobody.
- **The precheck is advice, not enforcement**: `sdk/precheck.py` signs and sends nothing, so an agent that skips it is not stopped. Only the session contract enforces on chain. The cumulative cap counts approved checks, not transfers, and a denied check uses no budget. The ledger detects an edited line and a removed line that has a later line after it. It cannot detect a rewrite that recomputes every hash, or a cut at the tail. Cutting a revoke row from the tail, or deleting the ledger file, re-enables payment. Reputation in the registry is set by the payee that registers, so the precheck does not use it as a floor.
- **Endpoint match is a host comparison**: `POST /api/confirm-payee` accepts an optional `expected_endpoint` and returns `endpoint_match` as `match`, `mismatch` or `unverified` by comparing host names with the registry record. It does not prove who runs that host. `tests/test_sdk.py` pins all three outcomes.
- **Self-deployed ERC-8004 Registry**: The Aevum Starter Kit listed QDay's ERC-8004 registry as in internal testing when I started. A contract named `AgentIdentity` now sits on chain at `0xF45E7f39Caba1d2055f613970575a7e7069636Be`, but it is not in QDay's docs. I wrote and tested an adapter for it, [`src/QDayAgentIdentityAdapter.sol`](src/QDayAgentIdentityAdapter.sol), with unit tests and fork tests against the live `AgentIdentity`. The adapter is NOT deployed. The live escrows still use my own `ERC8004AgentRegistry` on Chain `44005`, and `setPayeeRegistry(address, bool)` can swap registries in one call once the adapter is deployed.
- **Single Verifier Oracle**: `completeTaskWithProof` checks one `verifierOracle` address. A production setup can point `setVerifierOracle` to a multi-sig or quorum verifier contract without changing escrow storage.

---

## Deployed contracts

| Contract | Address on chain `44005` | State |
|---|---|---|
| `AevumAgentEscrow` | `0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64` | live, source verified on the explorer (partial match) |
| `ERC8004AgentRegistry` | `0x4595b33f41723c6f70F60adf05A69c8D2AB978e2` | live, from the companion repo |
| `AevumSessionEscrow` | `0x88b593323c8e0E4ADad9bBB5D59C96229c151b15` | live since block 5211318, source verified on the explorer (full match) |

I deployed the session version with `forge script script/DeploySession.s.sol --rpc-url aevum --legacy --private-key "$PRIVATE_KEY" --broadcast`, with `PRIVATE_KEY` loaded from `.env`. Create tx [`0xd556d87e`](https://explorer-test.qday.info/tx/0xd556d87e207eed3b4d75c84a0719a6b78c78fc05f44a6a6fe3136f12645af939), registry link tx [`0xb20b41a3`](https://explorer-test.qday.info/tx/0xb20b41a3d4fc9c39ced9109047e7b090db97083bc0b9bd82922cd8273ff95f8f). It uses the live tUSD8 token and the registry above, with `requireVerifiedPayee` on. Its one session key run is under [Executed transactions](#executed-transactions-on-chain-44005).

I sent both verification requests on 2026-12-10 with the scripts in [`docs/verify/`](docs/verify/README.md). The explorer API now reports [`AevumSessionEscrow`](https://explorer-test.qday.info/address/0x88b593323c8e0E4ADad9bBB5D59C96229c151b15#code) as fully verified and [`AevumAgentEscrow`](https://explorer-test.qday.info/address/0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64#code) as partially verified, since its runtime code matches except for the immutable slot and the metadata hash.

---

## Future roadmap

- Add EIP-3009 `receiveWithAuthorization` funding (`name: "tUSD8"`, `version: "2"`) for gasless escrow deposits, deploy the written and tested `AgentIdentity` adapter and point an escrow at it if I choose to, and prepare Q1 2027 mainnet adapters.

---

## Hackathon deliverables

- Submission copy: [`BUIDL_SUBMISSION.md`](BUIDL_SUBMISSION.md)
- Logo: [`docs/aevum_agent_commerce_logo.png`](docs/aevum_agent_commerce_logo.png)
- Architecture diagram: [`docs/architecture_diagram.png`](docs/architecture_diagram.png)
- Live Console Screenshot: [`docs/payee_ui_screenshot.png`](docs/payee_ui_screenshot.png)
- Demo video (`179 s`): [`docs/aevum_commerce_demo.mp4`](docs/aevum_commerce_demo.mp4)
- Companion ERC-8004 Registry: [manderson240/erc8004-agent-reputation](https://github.com/manderson240/erc8004-agent-reputation)
- Third-party dependency licenses: [`NOTICE.md`](NOTICE.md)

## License

MIT (see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md))
