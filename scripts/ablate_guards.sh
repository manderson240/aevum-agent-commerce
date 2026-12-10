#!/usr/bin/env bash
# Guard ablation: for each guard in src/AevumAgentEscrow.sol, delete that one guard in a temporary copy
# of the repo, rerun the matching attack in test/GuardAblation.t.sol, and print how much tUSD8 the bad
# payment moved. Nothing is sent to any chain. Needs Foundry (forge).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# test name | guard text removed from the escrow (must occur exactly once)
GUARDS=(
  'test_Ablate_PayeeCheck|require(verified, "Payee not verified in ERC-8004 registry");'
  'test_Ablate_QualityFloor|require(qagScore >= task.minQualityBps, "Quality score below requirement");'
  'test_Ablate_OracleSignature|require(recovered != address(0) && recovered == verifierOracle, "Invalid verifier signature");'
  'test_Ablate_DeliveryHash|require(task.outputHash == outputHash, "Deliverable hash mismatch");'
  'test_Ablate_CancelAfterDelivery|require(task.status == TaskStatus.ACTIVE, "Task cannot be cancelled after delivery or settlement");'
  'test_Ablate_RefundBeforeDeadline|require(block.timestamp >= task.deadline, "Deadline not yet reached");'
  'test_Ablate_PastDeadlineAtCreate|require(deadline > block.timestamp, "Deadline must be in future");'
)

moved() { # $1 = repo dir, $2 = test name -> prints the moved amount from the test log
  (cd "$1" && forge test --match-path test/GuardAblation.t.sol --match-test "$2" -vv 2>&1 || true) \
    | grep -oE ' moved [0-9]+' | head -1 | awk '{print $2}'
}

printf '| Guard removed | Test | tUSD8 moved with the guard | tUSD8 moved without it |\n|---|---|---|---|\n'
for row in "${GUARDS[@]}"; do
  name="${row%%|*}"; guard="${row#*|}"
  rm -rf "$WORK/r"; mkdir "$WORK/r"
  cp -r "$ROOT/src" "$ROOT/test" "$ROOT/foundry.toml" "$WORK/r/"
  rm -rf "$WORK/r/test/fork"
  ln -s "$ROOT/lib" "$WORK/r/lib"
  with="$(moved "$WORK/r" "$name")"
  GUARD="$guard" python3 - "$WORK/r/src/AevumAgentEscrow.sol" <<'PY'
import os, sys
p = sys.argv[1]; g = os.environ["GUARD"]; s = open(p).read()
assert s.count(g) == 1, f"guard not found exactly once: {g}"
open(p, "w").write(s.replace(g, ""))
PY
  without="$(moved "$WORK/r" "$name")"
  msg="$(grep -oE '"[^"]+"' <<<"$guard" | head -1)"
  printf '| %s | `%s` | %s | %s |\n' "$msg" "$name" "${with:-ERROR}" "${without:-ERROR}"
done
