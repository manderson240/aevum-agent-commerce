# Explorer source verification for AevumAgentEscrow

Only the escrow is prepared here. The ERC-8004 registry at `0x4595b33f41723c6f70F60adf05A69c8D2AB978e2` was deployed from the companion repo `erc8004-agent-reputation` at commit `86e2bc1`, so its source belongs there.

Inputs, all from `src/AevumAgentEscrow.sol` at commit `b9bb2f8` (the commit in `docs/aevum_testnet_deployment.json`, unchanged in `src/` since): solc 0.8.24, `evm_version = shanghai`, optimizer on with 200 runs.

## Bytecode comparison

`python3 docs/verify/check_bytecode.py <path to solc 0.8.24>` compiles the standard JSON input and reads the code from `https://rpc-test.qday.info` with `eth_getCode`. Result of my run:

```text
runtime exact match:             False
runtime match, immutable masked: False
runtime match, immutable and metadata tail masked: True
```

So the runtime code is the same except for two spots. One is the immutable `paymentToken` slots, which hold the tUSD8 address on chain and zero in the compiler output, as expected. The other is the 32 byte IPFS metadata hash at the end. That hash covers the source path and bytes the original build saw, and I could not reproduce it from this repo with any of the paths I tried. The full bytecode therefore does NOT match exactly. Blockscout usually reports this case as a partial match.

## Send it

The standard JSON is `docs/verify/aevum_escrow_standard_input.json`. Constructor args are the tUSD8 address and the oracle address, read from the CREATE tx `0x456d4103...461a` input after the creation code. From the repo root:

```bash
bash docs/verify/verify_escrow.sh
```

The script is `docs/verify/verify_escrow.sh`. The endpoint is `POST /api/v2/smart-contracts/{address}/verification/via/standard-input` from [Blockscout](https://github.com/blockscout/blockscout/blob/master/apps/block_scout_web/lib/block_scout_web/controllers/api/v2/verification_controller.ex). Status 200 with a "started" message means it was queued. Then check the address page on the explorer.
