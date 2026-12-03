"""Three-candle fair value gaps. A gap exists only after the third candle closes."""

from __future__ import annotations

from app.strategy.types import Candle


def bullish_gap(candles: list[Candle], index: int) -> tuple[float, float] | None:
    if index < 2:
        return None
    lower = candles[index - 2].high
    upper = candles[index].low
    if upper > lower:
        return lower, upper
    return None


def bearish_gap(candles: list[Candle], index: int) -> tuple[float, float] | None:
    if index < 2:
        return None
    upper = candles[index - 2].low
    lower = candles[index].high
    if upper > lower:
        return lower, upper
    return None


def mitigation(direction: str, lower: float, upper: float, price_extreme: float) -> tuple[float, bool]:
    width = upper - lower
    if width <= 0:
        return 1.0, True
    if direction == "bullish":
        if price_extreme > upper:
            return 0.0, False
        if price_extreme <= lower:
            return 1.0, True
        return (upper - price_extreme) / width, False
    if price_extreme < lower:
        return 0.0, False
    if price_extreme >= upper:
        return 1.0, True
    return (price_extreme - lower) / width, False
