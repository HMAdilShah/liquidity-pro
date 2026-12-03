"""Market regime from ATR, efficiency, and structure. Descriptive, not a new strategy."""

from __future__ import annotations

from app.strategy.types import Candle


def _efficiency(candles: list[Candle], index: int, lookback: int = 20) -> float | None:
    start = index - lookback
    if start < 0:
        return None
    net = abs(candles[index].close - candles[start].close)
    path = 0.0
    for cursor in range(start + 1, index + 1):
        path += abs(candles[cursor].close - candles[cursor - 1].close)
    if path == 0:
        return 0.0
    return net / path


def _percentile(history: list[float], value: float) -> float:
    if not history:
        return 0.5
    below = sum(1 for item in history if item <= value)
    return below / len(history)


def classify(candles: list[Candle], atrs: list[float | None], index: int, trend: str) -> dict:
    atr = atrs[index] if index < len(atrs) else None
    if atr is None or atr <= 0 or index < 5:
        return {"regime": "unavailable", "evidence": "unavailable", "atr": atr, "efficiency": None, "atr_percentile": None}
    efficiency = _efficiency(candles, index)
    window = [value for value in atrs[max(0, index - 100) : index] if value is not None]
    percentile = _percentile(window, atr)
    candle = candles[index]
    bar_range = candle.high - candle.low
    close_location = 0.5 if bar_range <= 0 else (candle.close - candle.low) / bar_range
    prior = atrs[index - 5]
    expanding = prior is not None and prior > 0 and atr > prior * 1.4
    chaotic = bar_range > 4.5 * atr and 0.30 < close_location < 0.70
    extreme = bar_range > 8 * atr
    if extreme or chaotic:
        regime = "dislocated"
    elif percentile >= 0.80:
        regime = "high_volatility"
    elif expanding:
        regime = "volatility_expansion"
    elif efficiency is not None and efficiency >= 0.45 and trend in {"bullish", "bearish"}:
        regime = "trending"
    elif percentile <= 0.25 and (efficiency or 0) < 0.30:
        regime = "compression"
    elif percentile <= 0.30:
        regime = "low_volatility"
    elif efficiency is not None and efficiency < 0.28:
        regime = "ranging"
    else:
        regime = "consolidating"
    return {
        "regime": regime,
        "evidence": "calculated",
        "atr": atr,
        "efficiency": efficiency,
        "atr_percentile": percentile,
        "trend": trend,
        "bar_range_atr": bar_range / atr,
    }
