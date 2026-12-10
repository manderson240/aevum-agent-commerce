"""Pay or do not pay: a go or no-go for an agent that is about to fund an escrow.

It combines the ERC-8004 Confirmation of Payee result, the endpoint the sender expected
and a spending policy. Every decision is appended to a hash chained JSONL ledger, and the
cumulative cap is read back from that ledger, so it holds across processes on one machine, under a file lock. It signs and
sends nothing. The agent calls it before its own createTaskEscrow transaction.
"""

from __future__ import annotations

import argparse
import fcntl
import hashlib
import json
import math
import os
import sys
import time
from contextlib import contextmanager
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterator

from sdk.aevum_agent import (
    AEVUM_DEFAULT_ESCROW_ADDRESS,
    AevumAgentCommerce,
    PayeeConfirmation,
    match_expected_endpoint,
)

GENESIS = "0" * 64


class LedgerError(ValueError):
    """The ledger cannot be read or extended safely."""


def _finite_number(x: object) -> bool:
    if isinstance(x, bool) or not isinstance(x, (int, float)):
        return False
    try:
        return math.isfinite(x)
    except OverflowError:
        return False


@dataclass(frozen=True)
class Policy:
    per_task_cap: float = 1000.0
    total_cap: float = 1000.0
    allowed_payees: frozenset[str] = field(default_factory=frozenset)  # empty means any

    def __post_init__(self) -> None:
        for cap in (self.per_task_cap, self.total_cap):
            if not _finite_number(cap) or cap <= 0:
                raise ValueError("caps must be finite and above zero")
        if isinstance(self.allowed_payees, (str, bytes)):
            raise ValueError("allowed_payees must be a collection of addresses, not a string")
        object.__setattr__(self, "allowed_payees", frozenset(p.lower() for p in self.allowed_payees))


class Ledger:
    """Append only decision log. Each row commits to the previous row's hash.

    It detects an edited line, or a removed line that has a later line after it. It cannot
    detect a rewrite that recomputes every hash, or a cut at the tail.
    """

    def __init__(self, path: str | Path) -> None:
        self.path = Path(path)

    @contextmanager
    def lock(self) -> Iterator[None]:
        """Exclusive lock for read, decide and append, so parallel processes cannot overspend."""
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with open(os.path.realpath(self.path) + ".lock", "w") as fh:
            fcntl.flock(fh, fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(fh, fcntl.LOCK_UN)

    def _rows(self) -> list[dict[str, Any]]:
        if not self.path.is_file():
            return []
        rows = [json.loads(x) for x in self.path.read_text(encoding="utf-8").splitlines() if x.strip()]
        if not all(isinstance(r, dict) for r in rows):
            raise ValueError("ledger row is not an object")
        return rows

    @staticmethod
    def _digest(row: dict[str, Any]) -> str:
        body = {k: v for k, v in row.items() if k != "hash"}
        return hashlib.sha256(json.dumps(body, sort_keys=True).encode()).hexdigest()

    def verify(self) -> tuple[bool, int]:
        """Return (True, 0) or (False, first bad line number counted from 1)."""
        prev = GENESIS
        try:
            rows = self._rows()
        except ValueError:
            return False, 1
        for i, row in enumerate(rows, 1):
            if row.get("prev") != prev or row.get("hash") != self._digest(row):
                return False, i
            prev = row["hash"]
        return True, 0

    def _append(self, **fields: Any) -> dict[str, Any]:
        rows = self._rows()
        row = {"seq": len(rows) + 1, "ts": int(time.time()), "prev": rows[-1]["hash"] if rows else GENESIS, **fields}
        row["hash"] = self._digest(row)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.path.open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(row) + "\n")
        return row

    def spent(self) -> float:
        return sum(float(r["amount"]) for r in self._rows() if r.get("kind") == "decision" and r.get("allow"))

    def revoked(self) -> bool:
        return any(r.get("kind") == "revoke" for r in self._rows())

    def revoke(self) -> None:
        with self.lock():
            if not self.verify()[0]:
                raise LedgerError("ledger tampered, cannot revoke")
            self._append(kind="revoke")


def precheck(
    conf: PayeeConfirmation,
    amount: float,
    policy: Policy,
    ledger: Ledger,
    expected_endpoint: str = "",
) -> dict[str, Any]:
    with ledger.lock():
        return _decide(conf, amount, policy, ledger, expected_endpoint)


def _decide(
    conf: PayeeConfirmation,
    amount: float,
    policy: Policy,
    ledger: Ledger,
    expected_endpoint: str,
) -> dict[str, Any]:
    reasons: list[str] = []
    ok, _ = ledger.verify()
    if not ok:
        reasons.append("ledger tampered")
        return {"allow": False, "reasons": reasons, "payee": conf.payee, "amount": amount}
    if ledger.revoked():
        reasons.append("policy revoked")
    if not conf.verified:
        reasons.append("payee not verified")
    if not _finite_number(amount) or amount <= 0:
        reasons.append("amount must be a positive number")
    else:
        if amount > policy.per_task_cap:
            reasons.append("over per task cap")
        if ledger.spent() + amount > policy.total_cap:
            reasons.append("over total cap")
    if policy.allowed_payees and conf.payee.lower() not in policy.allowed_payees:
        reasons.append("payee not on allowlist")
    if expected_endpoint and match_expected_endpoint(conf, expected_endpoint) == "mismatch":
        reasons.append("endpoint mismatch")
    out = {"allow": not reasons, "reasons": reasons, "payee": conf.payee, "amount": amount}
    # NaN is not valid JSON, so the ledger stores the amount as a string when it is not finite.
    logged = amount if _finite_number(amount) and abs(amount) < 1e15 else str(amount)
    ledger._append(kind="decision", payee=conf.payee, amount=logged, allow=out["allow"], reasons=reasons)
    return out


def _cap(text: str) -> float:
    value = float(text)
    if not math.isfinite(value) or value <= 0:
        raise argparse.ArgumentTypeError("must be finite and above zero")
    return value


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Go or no-go before paying an agent. Exit 0 allow, 1 deny.")
    ap.add_argument("payee")
    ap.add_argument("--amount", type=float, default=0.0)
    ap.add_argument("--expected-endpoint", default="")
    ap.add_argument("--per-task-cap", type=_cap, default=1000.0)
    ap.add_argument("--total-cap", type=_cap, default=1000.0)
    ap.add_argument("--allow-payee", action="append", default=[])
    ap.add_argument("--ledger", default="precheck_ledger.jsonl")
    ap.add_argument("--offline", action="store_true", help="use the sample directory, no RPC")
    ap.add_argument("--escrow", default="")
    ap.add_argument("--revoke", action="store_true", help="deny everything from now on")
    ap.add_argument("--verify-ledger", action="store_true")
    a = ap.parse_args(argv)
    ledger = Ledger(a.ledger)
    if a.verify_ledger:
        ok, line = ledger.verify()
        print(json.dumps({"ledger_ok": ok, "bad_line": line}))
        return 0 if ok else 1
    if a.revoke:
        try:
            ledger.revoke()
        except LedgerError as exc:
            print(json.dumps({"revoked": False, "error": str(exc)}))
            return 1
        print(json.dumps({"revoked": True}))
        return 0
    from app.payee_ui import SAMPLE_DIRECTORY, build_client  # lazy, keeps sdk free of app imports

    sdk, live = build_client()
    if a.escrow:
        sdk = AevumAgentCommerce(a.escrow, sdk.rpc_url, sdk.chain_id)
    elif not a.offline and not live and not os.getenv("ESCROW_ADDRESS", "").strip():
        # without --offline, read the deployed escrow, not the console placeholder
        sdk = AevumAgentCommerce(AEVUM_DEFAULT_ESCROW_ADDRESS, sdk.rpc_url, sdk.chain_id)
    conf = sdk.confirm_payee_local(a.payee, SAMPLE_DIRECTORY) if a.offline else sdk.confirm_payee_rpc(a.payee)
    policy = Policy(a.per_task_cap, a.total_cap, frozenset(a.allow_payee))
    out = precheck(conf, a.amount, policy, ledger, a.expected_endpoint)
    print(json.dumps(out, indent=2))
    return 0 if out["allow"] else 1


if __name__ == "__main__":
    sys.exit(main())
