"""Body, range, and close-location displacement tests."""

from __future__ import annotations

from app.strategy.types import Candle


def measure(candle: Candle, atr: float | None, *, body_multiple: float, close_location: float, bullish: bool) -> dict:
    rng = candle.high - candle.low
    body = abs(candle.close - candle.open)
    directional = candle.close > candle.open if bullish else candle.close < candle.open
    location = None
    if rng > 0:
        location = (candle.close - candle.low) / rng if bullish else (candle.high - candle.close) / rng
    passed = bool(
        directional
        and atr
        and atr > 0
        and body >= body_multiple * atr
        and location is not None
        and location >= close_location
    )
    return {
        "passed": passed,
        "body": body,
        "range": rng,
        "close_location": location,
        "body_atr": None if not atr else body / atr,
        "required_body_atr": body_multiple,
        "required_close_location": close_location,
        "evidence": "calculated",
    }
