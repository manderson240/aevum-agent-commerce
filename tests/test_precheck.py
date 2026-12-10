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


def _worker(args: tuple[str, int]) -> bool:
    path, amount = args
    return precheck(GOOD, amount, Policy(per_task_cap=100, total_cap=100), Ledger(path))["allow"]


def test_concurrent_processes_cannot_beat_the_cumulative_cap(tmp_path: Path) -> None:
    import multiprocessing as mp

    path = str(tmp_path / "c.jsonl")
    with mp.get_context("fork").Pool(8) as pool:
        allowed = pool.map(_worker, [(path, 40)] * 8)
    led = Ledger(path)
    assert sum(allowed) == 2
    assert led.spent() == 80
    assert led.verify() == (True, 0)


def test_non_finite_or_nonpositive_caps_rejected() -> None:
    import pytest

    for bad in (float("nan"), float("inf"), 0.0, -1.0):
        with pytest.raises(ValueError):
            Policy(per_task_cap=bad)
        with pytest.raises(ValueError):
            Policy(total_cap=bad)


def test_cli_rejects_nan_cap(tmp_path: Path) -> None:
    import pytest

    with pytest.raises(SystemExit):
        main(["0x0000000000000000000000000000000000000200", "--offline", "--total-cap", "nan", "--ledger", str(tmp_path / "x")])


def test_valid_json_but_not_an_object_fails_closed(tmp_path: Path) -> None:
    led = _ledger(tmp_path)
    led.path.write_text("[1]\n")
    assert led.verify() == (False, 1)
    out = precheck(GOOD, 1, Policy(), led)
    assert out["allow"] is False and "ledger tampered" in out["reasons"]


def test_allowlist_is_lowercased_by_policy_itself(tmp_path: Path) -> None:
    pol = Policy(allowed_payees=frozenset({"0xABC"}))
    assert precheck(GOOD, 1, pol, _ledger(tmp_path))["allow"] is True


def _sym_worker(args: tuple[str, int]) -> bool:
    path, amount = args
    return precheck(GOOD, amount, Policy(per_task_cap=100, total_cap=100), Ledger(path))["allow"]


def test_symlinked_ledger_path_shares_the_same_lock(tmp_path: Path) -> None:
    import multiprocessing as mp

    real = tmp_path / "real.jsonl"
    link = tmp_path / "link.jsonl"
    link.symlink_to(real)
    jobs = [(str(real if i % 2 else link), 60) for i in range(16)]
    with mp.get_context("fork").Pool(8) as pool:
        allowed = pool.map(_sym_worker, jobs)
    led = Ledger(real)
    assert sum(allowed) == 1
    assert led.spent() == 60 and led.verify() == (True, 0)


def test_bool_and_huge_amounts_denied(tmp_path: Path) -> None:
    pol = Policy(per_task_cap=50, total_cap=100)
    assert precheck(GOOD, True, pol, _ledger(tmp_path))["allow"] is False
    out = precheck(GOOD, 10**400, pol, _ledger(tmp_path))
    assert out["allow"] is False and "amount must be a positive number" in out["reasons"]


def test_bool_caps_and_string_allowlist_rejected() -> None:
    import pytest

    with pytest.raises(ValueError):
        Policy(total_cap=True)
    with pytest.raises(ValueError):
        Policy(per_task_cap=10**400)
    with pytest.raises(ValueError):
        Policy(allowed_payees="0xabc")  # type: ignore[arg-type]


def test_revoke_on_a_corrupt_ledger_fails_cleanly(tmp_path: Path) -> None:
    import pytest

    from sdk.precheck import LedgerError

    led = _ledger(tmp_path)
    led.path.write_text("not json\n")
    with pytest.raises(LedgerError):
        led.revoke()
    assert main(["x", "--revoke", "--ledger", str(led.path)]) == 1


def test_live_mode_without_env_reads_the_deployed_escrow(tmp_path: Path, monkeypatch) -> None:
    from sdk.aevum_agent import AEVUM_DEFAULT_ESCROW_ADDRESS, AevumAgentCommerce

    monkeypatch.delenv("ESCROW_ADDRESS", raising=False)
    monkeypatch.delenv("AEVUM_UI_MODE", raising=False)
    seen: list[str] = []

    def fake_rpc(self: AevumAgentCommerce, payee: str) -> PayeeConfirmation:
        seen.append(self.escrow_address)
        return PayeeConfirmation(payee=payee, verified=True, agent_id="0x01", endpoint="https://a/v1", reputation_ema_bps=9200)

    monkeypatch.setattr(AevumAgentCommerce, "confirm_payee_rpc", fake_rpc)
    payee = "0x030e513B96A0B419942f4D6ECB250f172344585e"
    assert main([payee, "--amount", "1", "--ledger", str(tmp_path / "l.jsonl")]) == 0
    assert seen == [AEVUM_DEFAULT_ESCROW_ADDRESS]


def test_escrow_address_env_is_kept_even_in_offline_ui_mode(tmp_path: Path, monkeypatch) -> None:
    from sdk.aevum_agent import AevumAgentCommerce

    mine = "0x00000000000000000000000000000000000000Aa"
    monkeypatch.setenv("ESCROW_ADDRESS", mine)
    monkeypatch.setenv("AEVUM_UI_MODE", "offline")
    seen: list[str] = []

    def fake_rpc(self: AevumAgentCommerce, payee: str) -> PayeeConfirmation:
        seen.append(self.escrow_address)
        return PayeeConfirmation(payee=payee, verified=True, agent_id="0x01", endpoint="https://a/v1", reputation_ema_bps=9200)

    monkeypatch.setattr(AevumAgentCommerce, "confirm_payee_rpc", fake_rpc)
    payee = "0x030e513B96A0B419942f4D6ECB250f172344585e"
    assert main([payee, "--amount", "1", "--ledger", str(tmp_path / "l.jsonl")]) == 0
    assert [a.lower() for a in seen] == [mine.lower()]
