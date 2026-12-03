"""Position size from equity, stop distance, and contract specifications."""

from __future__ import annotations

from decimal import Decimal, ROUND_DOWN

from app.strategy.types import InstrumentProfile


def _floor_to_step(raw: Decimal, minimum: Decimal, step: Decimal, maximum: Decimal) -> Decimal | None:
    if raw < minimum:
        return None
    steps = ((raw - minimum) / step).to_integral_value(rounding=ROUND_DOWN)
    sized = minimum + steps * step
    if sized > maximum:
        sized = maximum
        overflow = ((sized - minimum) / step).to_integral_value(rounding=ROUND_DOWN)
        sized = minimum + overflow * step
    if sized < minimum:
        return None
    return sized


def tick_value_for(profile: InstrumentProfile) -> tuple[Decimal | None, str]:
    if profile.tick_value_account is not None and profile.specs_status == "verified":
        return Decimal(str(profile.tick_value_account)), "verified"
    if (
        profile.specs_status == "research_assumption"
        and profile.contract_size
        and profile.tick_size > 0
        and profile.quote_currency == profile.account_currency
    ):
        return Decimal(str(profile.contract_size)) * Decimal(str(profile.tick_size)), "research_assumption"
    return None, profile.specs_status


def calculate_size(
    *,
    profile: InstrumentProfile,
    equity: float | None,
    risk_fraction: float,
    max_risk_fraction: float,
    entry: float,
    stop: float,
    allow_research_assumptions: bool,
) -> dict:
    if risk_fraction <= 0 or risk_fraction > max_risk_fraction + 1e-12:
        return {"status": "blocked", "reason": "Risk percentage is outside the configured maximum.", "live_allowed": False}
    if equity is None or equity <= 0:
        return {"status": "unavailable", "reason": "Account equity is unavailable.", "live_allowed": False}
    if profile.specs_status == "verified":
        pass
    elif profile.specs_status == "research_assumption" and allow_research_assumptions:
        pass
    else:
        return {
            "status": "blocked",
            "reason": "Contract specifications are missing or unverified. Live position sizing is blocked.",
            "live_allowed": False,
            "specs_status": profile.specs_status,
        }
    tick_value, value_status = tick_value_for(profile)
    if tick_value is None or tick_value <= 0 or profile.volume_min is None or profile.volume_step is None or profile.volume_max is None:
        return {
            "status": "blocked",
            "reason": "Tick value or volume constraints are unavailable.",
            "live_allowed": False,
            "specs_status": profile.specs_status,
        }
    risk_price = abs(entry - stop)
    ticks = Decimal(str(risk_price)) / Decimal(str(profile.tick_size))
    loss_per_lot = ticks * tick_value
    if loss_per_lot <= 0:
        return {"status": "blocked", "reason": "Stop loss has no monetary value.", "live_allowed": False}
    risk_amount = Decimal(str(equity)) * Decimal(str(risk_fraction))
    raw = risk_amount / loss_per_lot
    sized = _floor_to_step(raw, Decimal(str(profile.volume_min)), Decimal(str(profile.volume_step)), Decimal(str(profile.volume_max)))
    if sized is None:
        return {
            "status": "blocked",
            "reason": "Calculated volume is below the minimum volume. Size was not rounded up.",
            "live_allowed": False,
            "risk_amount": float(risk_amount),
        }
    actual_risk = sized * loss_per_lot
    return {
        "status": "calculated",
        "volume": float(sized),
        "risk_amount": float(risk_amount),
        "actual_risk_amount": float(actual_risk),
        "risk_fraction": risk_fraction,
        "loss_per_lot": float(loss_per_lot),
        "tick_value": float(tick_value),
        "tick_value_status": value_status,
        "specs_status": profile.specs_status,
        "live_allowed": profile.specs_status == "verified",
        "evidence": "calculated",
        "reason": "Volume is rounded down to the instrument step.",
    }
