#!/usr/bin/env bash
# Submits AevumSessionEscrow source to QDay Blockscout with forge. Not run by the build. Run from the repo root.
# The deployed runtime equals this repo's build once the two immutable slots are masked, so a full match is expected.
set -euo pipefail
FORGE=$(command -v forge || echo "$HOME/.foundry/bin/forge")
ARGS=$("${FORGE%forge}cast" abi-encode "constructor(address,address)" \
  0x456569838f1d43009A91ebA4263147Afd7233483 0x030e513B96A0B419942f4D6ECB250f172344585e)
"$FORGE" verify-contract 0x88b593323c8e0E4ADad9bBB5D59C96229c151b15 src/AevumSessionEscrow.sol:AevumSessionEscrow \
  --chain-id 44005 --verifier blockscout --verifier-url https://explorer-test.qday.info/api/ \
  --compiler-version 0.8.24 --evm-version shanghai --num-of-optimizations 200 \
  --constructor-args "$ARGS" --watch
