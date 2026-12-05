from __future__ import annotations

import json
from pathlib import Path

from sdk.aevum_agent import PayeeConfirmation
from sdk.precheck import Ledger, Policy, main, precheck

GOOD = PayeeConfirmation("0xAbc", True, "0x" + "11" * 32, "https://payee.example/v1", 9000)
BAD = PayeeConfirmation("0xDef", False, "0x" + "00" * 32, "", 0)


def _ledger(tmp_path: Path) -> Ledger:
    return Ledger(tmp_path / "ledger.jsonl")


def test_allows_a_verified_payee_within_caps(tmp_path: Path) -> None:
    out = precheck(GOOD, 10, Policy(per_task_cap=50, total_cap=100), _ledger(tmp_path))
    assert out["allow"] is True and out["reasons"] == []


def test_unverified_payee_denied(tmp_path: Path) -> None:
    out = precheck(BAD, 1, Policy(per_task_cap=50, total_cap=100), _ledger(tmp_path))
    assert out["allow"] is False and "payee not verified" in out["reasons"]


def test_per_task_cap_denied(tmp_path: Path) -> None:
    out = precheck(GOOD, 51, Policy(per_task_cap=50, total_cap=100), _ledger(tmp_path))
    assert out["allow"] is False and "over per task cap" in out["reasons"]


def test_total_cap_is_cumulative_across_calls_and_processes(tmp_path: Path) -> None:
    pol = Policy(per_task_cap=50, total_cap=100)
    assert precheck(GOOD, 50, pol, _ledger(tmp_path))["allow"]
    assert precheck(GOOD, 50, pol, _ledger(tmp_path))["allow"]  # fresh Ledger object, same file
    out = precheck(GOOD, 1, pol, _ledger(tmp_path))
    assert out["allow"] is False and "over total cap" in out["reasons"]


def test_denied_attempts_do_not_consume_budget(tmp_path: Path) -> None:
    pol = Policy(per_task_cap=50, total_cap=60)
    precheck(GOOD, 90, pol, _ledger(tmp_path))
    assert precheck(GOOD, 50, pol, _ledger(tmp_path))["allow"]


def test_endpoint_mismatch_denied(tmp_path: Path) -> None:
    pol = Policy(per_task_cap=50, total_cap=100)
    out = precheck(GOOD, 1, pol, _ledger(tmp_path), expected_endpoint="https://evil.example/v1")
    assert out["allow"] is False and "endpoint mismatch" in out["reasons"]
    assert precheck(GOOD, 1, pol, _ledger(tmp_path), expected_endpoint="https://payee.example/x")["allow"]


def test_payee_allowlist(tmp_path: Path) -> None:
    pol = Policy(per_task_cap=50, total_cap=100, allowed_payees=frozenset({"0xdef"}))
    out = precheck(GOOD, 1, pol, _ledger(tmp_path))
    assert out["allow"] is False and "payee not on allowlist" in out["reasons"]


def test_nonpositive_or_nan_amount_denied(tmp_path: Path) -> None:
    pol = Policy(per_task_cap=50, total_cap=100)
    for amt in (0, -5, float("nan"), float("inf")):
        assert precheck(GOOD, amt, pol, _ledger(tmp_path))["allow"] is False


def test_revoked_policy_denies_everything(tmp_path: Path) -> None:
    led = _ledger(tmp_path)
    pol = Policy(per_task_cap=50, total_cap=100)
    assert precheck(GOOD, 1, pol, led)["allow"]
    led.revoke()
    out = precheck(GOOD, 1, pol, _ledger(tmp_path))
    assert out["allow"] is False and "policy revoked" in out["reasons"]


def test_every_decision_is_logged_and_chain_verifies(tmp_path: Path) -> None:
    led = _ledger(tmp_path)
    pol = Policy(per_task_cap=50, total_cap=100)
    precheck(GOOD, 10, pol, led)
    precheck(BAD, 10, pol, led)
    rows = [json.loads(x) for x in led.path.read_text().splitlines()]
    assert [r["allow"] for r in rows] == [True, False]
    assert led.verify() == (True, 0)


def test_editing_or_removing_a_line_is_detected(tmp_path: Path) -> None:
    led = _ledger(tmp_path)
    pol = Policy(per_task_cap=50, total_cap=100)
    for _ in range(3):
        precheck(GOOD, 10, pol, led)
    lines = led.path.read_text().splitlines()
    edited = json.loads(lines[1])
    edited["amount"] = 1
    led.path.write_text("\n".join([lines[0], json.dumps(edited), lines[2]]) + "\n")
    assert led.verify() == (False, 2)
    led.path.write_text("\n".join([lines[0], lines[2]]) + "\n")
    assert led.verify()[0] is False


def test_tampered_ledger_fails_closed(tmp_path: Path) -> None:
    led = _ledger(tmp_path)
    pol = Policy(per_task_cap=50, total_cap=100)
    precheck(GOOD, 10, pol, led)
    precheck(GOOD, 10, pol, led)
    lines = led.path.read_text().splitlines()
    led.path.write_text(lines[1] + "\n")  # drop the first line to hide spend
    out = precheck(GOOD, 1, pol, _ledger(tmp_path))
    assert out["allow"] is False and "ledger tampered" in out["reasons"]


def test_cli_exit_code_and_output(tmp_path: Path, capsys) -> None:
    led = str(tmp_path / "l.jsonl")
    args = ["0x0000000000000000000000000000000000000200", "--offline", "--ledger", led, "--total-cap", "100"]
    assert main(args + ["--amount", "10"]) == 0
    assert json.loads(capsys.readouterr().out)["allow"] is True
    assert main(args + ["--amount", "95"]) == 1
    assert "over total cap" in json.loads(capsys.readouterr().out)["reasons"]
