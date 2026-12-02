#!/usr/bin/env bash
# Submits AevumAgentEscrow source to QDay Blockscout. Not run by the build. Run from the repo root.
# Params follow Blockscout's verification_via_standard_input handler (files, compiler_version,
# contract_name, constructor_args, autodetect_constructor_args, license_type).
set -euo pipefail
curl -sS -X POST \
  'https://explorer-test.qday.info/api/v2/smart-contracts/0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64/verification/via/standard-input' \
  -F 'compiler_version=v0.8.24+commit.e11b9ed9' \
  -F 'contract_name=AevumAgentEscrow' \
  -F 'license_type=mit' \
  -F 'autodetect_constructor_args=false' \
  -F 'constructor_args=000000000000000000000000456569838f1d43009a91eba4263147afd7233483000000000000000000000000030e513b96a0b419942f4d6ecb250f172344585e' \
  -F 'files[0]=@docs/verify/aevum_escrow_standard_input.json;type=application/json'
