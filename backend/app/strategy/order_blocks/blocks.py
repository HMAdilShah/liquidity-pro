"""The last opposing candle immediately before a confirmed displacement."""

from __future__ import annotations

from app.strategy.types import Candle


def origin_index(candles: list[Candle], displacement_index: int, *, bullish: bool) -> int | None:
    start = max(0, displacement_index - 3)
    for index in range(displacement_index - 1, start - 1, -1):
        candle = candles[index]
        opposing = candle.close < candle.open if bullish else candle.close > candle.open
        if opposing:
            return index
    return None
