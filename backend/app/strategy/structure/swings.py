"""Fractal swings that become available only after the right-hand bars have closed."""

from __future__ import annotations

from app.strategy.types import Candle


def is_swing_high(candles: list[Candle], index: int, left: int, right: int) -> bool:
    if index - left < 0 or index + right >= len(candles):
        return False
    price = candles[index].high
    for offset in range(1, left + 1):
        if price < candles[index - offset].high:
            return False
    for offset in range(1, right + 1):
        if price <= candles[index + offset].high:
            return False
    return True


def is_swing_low(candles: list[Candle], index: int, left: int, right: int) -> bool:
    if index - left < 0 or index + right >= len(candles):
        return False
    price = candles[index].low
    for offset in range(1, left + 1):
        if price > candles[index - offset].low:
            return False
    for offset in range(1, right + 1):
        if price >= candles[index + offset].low:
            return False
    return True
