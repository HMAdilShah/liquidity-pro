"""Live-order checks. Automated trading cannot be enabled by configuration."""

from __future__ import annotations

from datetime import datetime, timezone


def validate_live_intent(intent: dict, runtime: dict, instrument: dict, risk: dict) -> list[str]:
    reasons: list[str] = []
    if intent.get("automated") and not runtime.get("automated_execution"):
        reasons.append("Automated execution is off.")
    if runtime.get("kill_switch"):
        reasons.append("The kill switch is on. New orders are blocked.")
    if not instrument.get("executable") or instrument.get("availability") != "broker_verified":
        reasons.append("The instrument is not verified as executable at the broker.")
    if instrument.get("specs_status") != "verified":
        reasons.append("Contract specifications are not verified. Live position sizing is blocked.")
    if intent.get("data_status") != "live":
        reasons.append("Live orders require a live price. Simulated or historical data cannot be executed.")
    if intent.get("stale"):
        reasons.append("The price is stale.")
    max_spread = risk.get("max_spread")
    spread = intent.get("spread")
    if spread is None:
        reasons.append("Spread is unavailable.")
    elif max_spread is not None and spread > max_spread:
        reasons.append("Spread protection blocked the order.")
    equity = intent.get("equity") or 0
    daily_pnl = intent.get("daily_pnl") or 0
    limit = equity * float(risk.get("daily_loss_fraction") or 0.02)
    if daily_pnl < 0 and abs(daily_pnl) >= limit:
        reasons.append("The daily loss limit has been reached.")
    risk_fraction = float(intent.get("risk_fraction") or 0)
    maximum = float(risk.get("max_risk_fraction") or 0.02)
    if risk_fraction <= 0 or risk_fraction > maximum + 1e-12:
        reasons.append("Risk per trade is outside the configured maximum.")
    if int(intent.get("open_positions") or 0) >= int(risk.get("max_open_positions") or 1):
        reasons.append("The maximum number of open positions has been reached.")
    volume = intent.get("volume")
    if volume is None:
        reasons.append("Volume is missing.")
    else:
        step = instrument.get("volume_step")
        minimum = instrument.get("volume_min")
        maximum_volume = instrument.get("volume_max")
        if minimum is not None and volume < minimum:
            reasons.append("Volume is below the instrument minimum.")
        if maximum_volume is not None and volume > maximum_volume:
            reasons.append("Volume is above the instrument maximum.")
        if step:
            units = round(volume / step)
            if abs(volume - units * step) > step * 1e-6:
                reasons.append("Volume does not match the instrument step.")
    if intent.get("duplicate"):
        reasons.append("An equivalent order is already working. It was not submitted again.")
    if intent.get("strategy_approved") is False:
        reasons.append("The strategy version is not an approved production version.")
    return reasons


def default_risk() -> dict:
    return {
        "risk_fraction": 0.005,
        "max_risk_fraction": 0.02,
        "daily_loss_fraction": 0.02,
        "max_open_positions": 3,
        "max_correlated_positions": 2,
        "max_spread": None,
        "automated_execution_persisted": False,
        "note": "Automated execution is memory-only and returns to off after every process start. Risk is never increased after a loss.",
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }


def sanitize_risk(update: dict, current: dict) -> dict:
    merged = {**current, **update}
    merged["max_risk_fraction"] = min(float(merged.get("max_risk_fraction") or 0.02), 0.02)
    merged["risk_fraction"] = min(float(merged.get("risk_fraction") or 0.005), merged["max_risk_fraction"])
    if merged["risk_fraction"] <= 0:
        raise ValueError("Risk per trade must be positive.")
    merged["daily_loss_fraction"] = float(merged.get("daily_loss_fraction") or 0.02)
    if merged["daily_loss_fraction"] <= 0 or merged["daily_loss_fraction"] > 0.2:
        raise ValueError("Daily loss limit must be between 0 and 20 percent.")
    merged["max_open_positions"] = max(1, int(merged.get("max_open_positions") or 1))
    merged["max_correlated_positions"] = max(1, int(merged.get("max_correlated_positions") or 1))
    merged["automated_execution_persisted"] = False
    merged.pop("martingale", None)
    merged["updated_at"] = datetime.now(timezone.utc).isoformat()
    return merged
