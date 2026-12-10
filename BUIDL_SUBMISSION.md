# DoraHacks BUIDL Submission: Aevum Agent Commerce

**Hackathon**: Aevum Builder Challenge #1 (Nov 16 to Dec 11, 2026)  
**Track**: Confirmation of Payee (Track ID 4748, paired with quality-gated `tUSD8` escrow settlement)  
**Repository**: https://github.com/manderson240/aevum-agent-commerce  

---

## Form fields

### Name
```text
Aevum Agent Commerce
```

### Brief description (117 characters)
```text
ERC-8004 Confirmation of Payee and quality-gated tUSD8 escrow with Solidity-parity Python signing and interactive UI.
```

### Tags
```text
DeFi, AI Agents, ERC-8004, Solidity, Foundry
```

### Team
```text
Mike Anderson
```

### Links
- GitHub: https://github.com/manderson240/aevum-agent-commerce
- Demo video: https://raw.githubusercontent.com/manderson240/aevum-agent-commerce/main/docs/aevum_commerce_demo.mp4
- Companion ERC-8004 Registry: https://github.com/manderson240/erc8004-agent-reputation

### Contact
- Telegram: `manderson240`
- Discord: `miked238725`

---

## Description

# Aevum Agent Commerce

**Send 1.0 tUSD8 to the payee's address with one wrong character: a plain `transfer` goes through, this escrow reverts. Measured live on chain `44005`, where 21 of 21 of my transactions succeeded.**

### Why I built this
Autonomous agent and merchant `tUSD8` payments fail in two directions: sending stablecoins blindly to an unverified address invites typos and impersonation, while paying without delivery or quality checks breaks sender trust. I built Aevum Agent Commerce for the **Confirmation of Payee** track to combine pre-flight **ERC-8004 Confirmation of Payee** verification with quality-gated `tUSD8` escrow settlement on QDay Aevum Testnet (Chain `44005`).

### How it works
1. **Pre-flight ERC-8004 Confirmation of Payee (`confirmPayee` / `requireVerifiedPayee`)**: Before locking `tUSD8`, the sender and the Docker-packaged web console (`app/payee_ui.py` on port `8784`) query `confirmPayee(address)` and `verifyPayee(address)` on Chain `44005` (`0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64` / `0x4595b33f41723c6f70F60adf05A69c8D2AB978e2`) to return verified status, `agentId`, HTTPS endpoint, EMA reputation (`9200` bps / `92.00%`), and evaluation count, reverting transactions to unverified recipients on-chain.
2. **Delivery commitment lock & revocation (`submitDelivery`, `cancelTask`, `refundExpiredEscrow`)**: Either party can revoke an `ACTIVE` task via `cancelTask` before delivery. Once the worker commits `outputHash` via `submitDelivery`, status moves to `DELIVERED`, blocking unilateral client cancellation while preserving client refunds after `deadline` via `refundExpiredEscrow`.
3. **Domain-separated oracle settlement (`completeTaskWithProof`) and EMA reputation (`recordEvaluation`)**: Releases locked `tUSD8` only when `qagScore >= minQualityBps`, `outputHash` matches, and an EIP-191 ECDSA signature over `keccak256(abi.encodePacked(taskId, nonce, qagScore, outputHash, block.chainid, address(this)))` recovers `verifierOracle`, and pays the worker. The EMA reputation update is a separate oracle transaction, `recordEvaluation` on the registry, sent after settlement by `scripts/run_live_aevum_settlement.py`.
4. **Solidity-parity Python SDK, Chunked Event Reader & Docker Console (`sdk/aevum_agent.py`, `app/payee_ui.py`, `Dockerfile`)**: Computes byte-identical `Web3.solidity_keccak` digests, enforces `<=1,000`-block `eth_getLogs` chunking (`fetch_recent_events_rpc`), adds 15s RPC timeouts with 3x retries, emits A2UI 1.0 escrow cards, and runs live against Chain `44005` in a single `docker run` container.

### Session keys (deployed 2026-12-08, used on chain 2026-12-09)
`AevumSessionEscrow` adds scoped session keys. It is tested with Foundry and deployed on Chain `44005` at `0x88b593323c8e0E4ADad9bBB5D59C96229c151b15`. On 2026-12-09 a session key opened one escrow through it, then the client revoked the key and cancelled the escrow (receipts below). A client authorizes a key with a tUSD8 cap, an expiry, a `maxLockup` in seconds and a minimum quality threshold above zero. The key can open escrows funded from the client's allowance until the cap or expiry is hit, and the client can revoke at any time. The client also lists, per session, each worker the key may pay. The list starts empty and is emptied by a revoke or a new authorize. The key cannot name itself as worker, cannot set a deadline past `maxLockup` and cannot set a quality threshold under the floor. It cannot cancel, settle or refund. Confirmation of Payee still runs on every escrow. A key can only pay workers the client listed, so a second address it controls needs the client's help. Off chain, `sdk/precheck.py` gives agents a go or no-go with per task and cumulative caps, a revoke switch and a hash chained decision log. It is advice that the agent must call, not enforcement. This is not ERC-4337.

### Safety, trust and controls
On-chain `requireVerifiedPayee` blocks unverified wallets. `nonReentrant` guards state transitions. `block.chainid` and `address(this)` domain separation blocks cross-chain and cross-contract replay. `taskNonces` blocks duplicate-nonce replay. `deadline` bounds escrow lockup for the deployed escrow, where the client chooses it. Session keys get a client-set `maxLockup` instead. UI inputs enforce EVM checksum checks and configurable per-task budget caps (`MAX_TASK_TUSD8`, default `1000.0 tUSD8`). DOM updates use `textContent` (zero `innerHTML`) to prevent script injection from untrusted on-chain metadata. Revocation is visible on chain: the session key revoked on 2026-12-09 reads back as an empty session (`sessions(client, key)` returns five zeros, command in the README [For judges](https://github.com/manderson240/aevum-agent-commerce#for-judges) block).

### Real-world use and monetization
An agent runs `sdk/precheck.py` before it funds an escrow and gets a go or no-go as exit code 0 or 1. It reads the live escrow and needs no key. The README [Pre-payment check](https://github.com/manderson240/aevum-agent-commerce#pre-payment-check) shows a live run on chain `44005`: allow, then deny over the total cap, deny on an endpoint mismatch, deny an unverified payee, and a ledger that verifies. Nothing charges a fee today. The README [Monetization path](https://github.com/manderson240/aevum-agent-commerce#monetization-path) says where a fee would sit: a basis point fee taken only at `completeTaskWithProof`, so cancelled and refunded escrows pay nothing.

### Measured on chain `44005`
- Worst case across the live runs: 21 of 21 transactions succeeded (3 contract creations and 18 calls). The costliest call used 278,383 gas. The slowest flow, settle, took 16 blocks from `approve` to payout. Both escrows hold 0 tUSD8 today, so no run stranded funds. Client, worker and oracle are one address I control in these runs.
- Guards removed, run live: without the total cap, 1.25 tUSD8 is committed against a 1.0 budget. Without the endpoint check, a wrong host is allowed. Without the payee check, a plain `transfer` to the typo address returns true.
- Seven escrow guards removed one at a time (`bash scripts/ablate_guards.sh`, local Foundry, nothing sent to the chain): each one stops a 1.0 tUSD8 bad payment, and deleting any one lets that payment through.
- Trade-off: my settle flow used 471,512 gas in 4 transactions against 62,874 for one plain transfer, about 7.5 times, and the payee waits for delivery and the oracle (the settle flow took 16 blocks from approve to payout in my run).
- Integrity checklist (chain id, addresses, deployed commit `b9bb2f8`, 21 of 21 tx hashes, test counts) with a command per row: README [Measured on chain 44005](https://github.com/manderson240/aevum-agent-commerce#measured-on-chain-44005-2026-12-10).

### Visual architecture and live console screenshot
![Aevum Agent Commerce Architecture](https://raw.githubusercontent.com/manderson240/aevum-agent-commerce/main/docs/architecture_diagram.png)

![Confirmation of Payee Web Console Screenshot](https://raw.githubusercontent.com/manderson240/aevum-agent-commerce/main/docs/payee_ui_screenshot.png)

### Live QDay Aevum Chain `44005` deployment and receipts
Live proof page, no wallet: [https://manderson240.github.io/aevum-agent-commerce/](https://manderson240.github.io/aevum-agent-commerce/) reads the payee check, the contracts and every receipt below from the chain in your browser.

Both escrows have their source verified on the QDay explorer: [`AevumSessionEscrow`](https://explorer-test.qday.info/address/0x88b593323c8e0E4ADad9bBB5D59C96229c151b15#code) is a full match and [`AevumAgentEscrow`](https://explorer-test.qday.info/address/0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64#code) is a partial match (metadata hash differs). Exact deployed contract commits are linked below (full JSON receipts in `docs/aevum_testnet_deployment.json`):
- **Participant / Oracle / Registered Worker**: `0x030e513B96A0B419942f4D6ECB250f172344585e`
- **Live `ERC8004AgentRegistry`**: [`0x4595b33f41723c6f70F60adf05A69c8D2AB978e2`](https://explorer-test.qday.info/address/0x4595b33f41723c6f70F60adf05A69c8D2AB978e2) ([Source commit `b6cf1a2`](https://github.com/manderson240/erc8004-agent-reputation/blob/b6cf1a28173d55d6282b1cb227b3c40f934e6650/src/ERC8004AgentRegistry.sol), CREATE Tx: [`0xfbf843e0...`](https://explorer-test.qday.info/tx/0xfbf843e0c4b3cb807872fabca096f8883bd3413d81dc193675af703163f2670d))
- **Live `AevumAgentEscrow`**: [`0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64`](https://explorer-test.qday.info/address/0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64) ([Source commit `b9bb2f8`](https://github.com/manderson240/aevum-agent-commerce/blob/b9bb2f8b45aef229fb688278f5bbe0a53f8faf6e/src/AevumAgentEscrow.sol), CREATE Tx: [`0x456d4103...`](https://explorer-test.qday.info/tx/0x456d4103e6c983dbcb3519dbd363428345fc0d8da48b3ca93fb135284eee461a), `setPayeeRegistry` Tx: [`0xe5c10a87...`](https://explorer-test.qday.info/tx/0xe5c10a87ddda1a661ab4f0df5899cfdd0c4224177ec9558cccce78c9993e5d51))
- **Live `TASK-AEVUM-LIVE-1795639978` (`1.0 tUSD8`) Settlement + Reputation EMA**: [registerAgent (`0x0de99e26...`)](https://explorer-test.qday.info/tx/0x0de99e26e50d436f849b026b6ba5555b9a2a7b0ab46cded74f986c5efeec2c1d), [approve tUSD8 (`0x1740913a...`)](https://explorer-test.qday.info/tx/0x1740913a49c3d394a0d0f527c364141c97fc18b8aba3f728b8731d19c6f91a28), [createTaskEscrow (`0xf32947b9...`)](https://explorer-test.qday.info/tx/0xf32947b9bb276efa42032c7b82a504975d34986c288823292acde0044440b280), [submitDelivery (`0xa3f0da5d...`)](https://explorer-test.qday.info/tx/0xa3f0da5dbbc39f1eb74c85085fc96601a9a7547b3d592a2c98937577056b4018), [completeTaskWithProof (`0xb4f5369b...`)](https://explorer-test.qday.info/tx/0xb4f5369b09372b263a2ef73475621ceb0b2479f6ef4c2771be6c113c9194e108), and [recordEvaluation `9200` bps (`0x5226bbb5...`, block `4119030`)](https://explorer-test.qday.info/tx/0x5226bbb51ed1a408021195f07b7070a795632a67b8b87a5418e75d786e7a9d31).
- **Live Revocation Control (`0.50 tUSD8` `cancelTask`)**: [approve (`0x2589d7cc...`)](https://explorer-test.qday.info/tx/0x2589d7cc40cd3add1fcf50996c1a5e635fddd27c687c658117a3018d303d785f), [createTaskEscrow (`0xa8223c63...`)](https://explorer-test.qday.info/tx/0xa8223c6312e46ac92fc864020a27c46d4ff58ec803b89bc6d40a079a1ff76423), [cancelTask (`0x3038cc3b...`)](https://explorer-test.qday.info/tx/0x3038cc3b31e9a238673b62ca60a8198d674086a4d542a04efe587ccbb4e7c447).
- **Live Unverified Payee Guardrail**: Calling `createTaskEscrow` targeting `0x000000000000000000000000000000000000dEaD` reverts on-chain with `"Payee not verified in ERC-8004 registry"`. The read-only `cast call` for it is in the README [For judges](https://github.com/manderson240/aevum-agent-commerce#for-judges) block.
- **Live session key run on `AevumSessionEscrow`** (`1.0 tUSD8`, session key `0x3B3782E2E81E5EE80354B489c0a54f4E3e0a5c67`): [approve (`0xe918db3b...`)](https://explorer-test.qday.info/tx/0xe918db3b485ee8018f5dbb447249fcd8f055e29c16a9f89c4254c4167688c5d2), [authorizeSession (`0x48306d1b...`)](https://explorer-test.qday.info/tx/0x48306d1b3ebfb7e12010810734911d8f5a9761bbf2abe3b0bbdcf3fc403af887), [allowSessionWorker (`0x0f5ca766...`)](https://explorer-test.qday.info/tx/0x0f5ca766dea01dc1aac03f09c246db03779fb49c3ead3c25397ae02d8fb5fdd4), [transfer gas float to session key (`0xc58608f8...`)](https://explorer-test.qday.info/tx/0xc58608f8083cfebc9e1e565129d9b25844bd1f9beecde5357f35db24c9237c88), [createTaskEscrowFor (`0x33140638...`)](https://explorer-test.qday.info/tx/0x331406386f839da3edf0feb009f754d67b46d9869656d700b3b395b334306b18), [revokeSession (`0x50f66ad3...`)](https://explorer-test.qday.info/tx/0x50f66ad326684bb417ca688a647a058685637af9927eb7c3226572ee64d2c194), [cancelTask (`0x4d0d1707...`)](https://explorer-test.qday.info/tx/0x4d0d170713bef4cbd8e55353a15ffcb5b61ce4c57c542b277a9729e22cc15373). All 7 succeeded, and the escrow opened by the key passed Confirmation of Payee. Full hashes in `docs/aevum_session_receipt.json`.

### Verification
- `forge build --force && python3 scripts/check_shanghai.py`: all `10` compiled runtime and creation bytecode blobs verified Shanghai-safe (`evm_version = "shanghai"`, zero Cancun opcodes).
- `forge test --no-match-path 'test/fork/*' -vv`: 52 of 52 Foundry tests pass (8 escrow, 25 session key, 12 QDay adapter, 7 guard ablation, including 256 fuzz runs).
- `forge test --match-path 'test/fork/*' --fork-url aevum -vv`: 6 of 6 live QDay Aevum fork tests pass, 2 against real `tUSD8` (`0x456569838f1d43009A91ebA4263147Afd7233483`) and 4 against the real `AgentIdentity`.
- `uv run pytest -q`: 34 of 34 tests pass (precheck caps, revoke and ledger tamper detection, digest parity, ECDSA recovery, `<=1,000`-block chunking, XSS guard, budget cap, UI HTTP routes and expected endpoint matching).
- `uv run python scripts/e2e_anvil_demo.py`: Compiles and deploys contracts to a live local Shanghai Anvil EVM, runs `confirm_payee_rpc`, and settles `250.00 tUSD8` on-chain.
- `docker build -t aevum-agent-commerce . && docker run -p 8784:8784 aevum-agent-commerce`: Verified `/health`, live Chain `44005` `confirmPayee` (`reputation_ema_bps: 9200`, `total_evaluations: 1`), unverified address rejection (`0x...dEaD`), and `/api/activity` event decoding.
- Companion ERC-8004 Registry ([`manderson240/erc8004-agent-reputation`](https://github.com/manderson240/erc8004-agent-reputation)): Shanghai-safe bytecode verified (`2` blobs), and 9 of 9 Foundry tests pass there. Its own pytest suite also passes (4 passed).
- Walkthrough demo video (`179 s`, `2560x1440` H.264+AAC): [docs/aevum_commerce_demo.mp4](https://raw.githubusercontent.com/manderson240/aevum-agent-commerce/main/docs/aevum_commerce_demo.mp4).

### Limits
- Expected endpoint matching compares host names only. It does not prove who operates the host.
- Uses a self-deployed ERC-8004 registry. QDay's `AgentIdentity` contract at `0xF45E7f39Caba1d2055f613970575a7e7069636Be` is on chain but not in QDay's docs. I wrote and tested an adapter for it (`src/QDayAgentIdentityAdapter.sol`, unit and fork tests against the live `AgentIdentity`). It is NOT deployed, and the live escrows still use my own registry (`setPayeeRegistry` swaps registries in one call).
- Uses a single `verifierOracle` key today, and multi-oracle quorum contracts slot directly into `setVerifierOracle`.

### Future roadmap
- EIP-3009 `receiveWithAuthorization` (`tUSD8` v2) gasless escrow funding, deploying the written and tested `AgentIdentity` adapter, and Q1 2027 QDay mainnet rollout.

```bash
git clone https://github.com/manderson240/aevum-agent-commerce.git
cd aevum-agent-commerce
docker build -t aevum-agent-commerce . && docker run --rm -p 8784:8784 aevum-agent-commerce
```
