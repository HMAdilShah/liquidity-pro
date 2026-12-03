"""Capital-protection checks. Paper trading never receives a broker client."""

from app.execution.guard import sanitize_risk, validate_live_intent
from app.execution.machine import apply_operation, transition
from app.main import RuntimeState


def _intent(**overrides):
    base = dict(
        automated=True,
        data_status="live",
        stale=False,
        spread=0.1,
        equity=100000,
        daily_pnl=0,
        risk_fraction=0.005,
        open_positions=0,
        duplicate=False,
        strategy_approved=True,
        volume=0.1,
    )
    base.update(overrides)
    return base


def _instrument():
    return {
        "executable": True,
        "availability": "broker_verified",
        "specs_status": "verified",
        "volume_min": 0.01,
        "volume_max": 10,
        "volume_step": 0.01,
    }


def _risk():
    return {"max_risk_fraction": 0.02, "daily_loss_fraction": 0.02, "max_open_positions": 3, "max_spread": 0.5}


def test_automation_starts_off_and_is_not_a_new_object_flag_from_disk():
    assert RuntimeState().automated_execution is False
    assert RuntimeState().automated_execution is False


def test_simulated_price_and_unverified_instrument_block_live_orders():
    reasons = validate_live_intent(_intent(data_status="simulated"), {"automated_execution": True, "kill_switch": False}, _instrument(), _risk())
    assert any("live price" in item for item in reasons)
    blocked = validate_live_intent(_intent(), {"automated_execution": True, "kill_switch": False}, {"executable": False, "availability": "unverified", "specs_status": "research_assumption"}, _risk())
    assert any("not verified" in item for item in blocked)


def test_kill_switch_daily_loss_spread_and_duplicate_block_entries():
    assert any("kill switch" in item for item in validate_live_intent(_intent(), {"automated_execution": True, "kill_switch": True}, _instrument(), _risk()))
    assert any("daily loss" in item for item in validate_live_intent(_intent(daily_pnl=-2500), {"automated_execution": True, "kill_switch": False}, _instrument(), _risk()))
    assert any("Spread" in item for item in validate_live_intent(_intent(spread=2), {"automated_execution": True, "kill_switch": False}, _instrument(), _risk()))
    assert any("already working" in item for item in validate_live_intent(_intent(duplicate=True), {"automated_execution": True, "kill_switch": False}, _instrument(), _risk()))
    assert validate_live_intent(_intent(automated=False), {"automated_execution": False, "kill_switch": False}, _instrument(), _risk()) == []


def test_automation_off_blocks_an_automated_intent():
    reasons = validate_live_intent(_intent(), {"automated_execution": False, "kill_switch": False}, _instrument(), _risk())
    assert any("Automated execution is off" in item for item in reasons)


def test_risk_cannot_exceed_two_percent_or_enable_martingale():
    cleaned = sanitize_risk({"risk_fraction": 0.05, "max_risk_fraction": 0.05, "martingale": True}, {"risk_fraction": 0.005, "max_risk_fraction": 0.02})
    assert cleaned["risk_fraction"] <= 0.02
    assert cleaned["max_risk_fraction"] <= 0.02
    assert "martingale" not in cleaned
    assert cleaned["automated_execution_persisted"] is False


def test_timeout_reconciliation_does_not_create_a_second_submission():
    state = transition("SUBMITTED", "UNKNOWN")
    assert state == "UNKNOWN"
    resolved = transition("UNKNOWN", "RECONCILED")
    assert resolved == "RECONCILED"
    assert apply_operation("accepted", False, False) != "FILLED"
    assert apply_operation("confirmed", False, False) == "RECONCILED"
    assert apply_operation("confirmed", True, False) == "FILLED"
    try:
        transition("RECONCILED", "SUBMITTED")
    except ValueError:
        return
    raise AssertionError("a reconciled order was submitted again")
