"""Deterministic candles for development. These are not broker prices."""

from __future__ import annotations

import random
from datetime import datetime, timedelta, timezone

from app.strategy.types import Candle

UTC = timezone.utc
START = datetime(2026, 1, 5, 8, 0, tzinfo=UTC)


def candle(index: int, open_: float, high: float, low: float, close: float, *, minutes: int = 15, start: datetime = START) -> Candle:
    high = max(high, open_, close, low)
    low = min(low, open_, close, high)
    return Candle(start + timedelta(minutes=minutes * index), open_, high, low, close, volume=100)


def structural_bullish_candles(price_shift: float = 0.0) -> list[Candle]:
    """The structure covered by the strategy tests, shifted by a constant if requested."""
    candles: list[Candle] = []
    price = 120.0
    for index in range(36):
        wave = 1.2 if index % 6 < 3 else -1.0
        open_ = price
        close = price + wave * 0.15
        candles.append(candle(index, open_, max(open_, close) + 0.45, min(open_, close) - 0.45, close))
        price = close - 0.05
    # The scripted path begins at 110. Slide the quiet base down so it meets that open.
    # Relative waves stay the same; only the unused gap above the setup is removed.
    base_shift = candles[-1].close - 110.0
    candles = [
        Candle(item.time, item.open - base_shift, item.high - base_shift, item.low - base_shift, item.close - base_shift, item.volume)
        for item in candles
    ]
    explicit = [
        (110.0, 110.6, 108.4, 108.8),
        (108.8, 109.2, 106.6, 107.0),
        (107.0, 107.4, 105.2, 105.6),
        (105.6, 108.4, 105.2, 108.0),
        (108.0, 108.3, 104.8, 105.2),
        (105.2, 105.6, 102.4, 102.8),
        (102.8, 103.2, 100.2, 100.8),
        (100.8, 103.6, 100.0, 103.2),
        (103.2, 106.2, 102.8, 105.8),
        (105.8, 106.0, 103.4, 103.8),
        (103.8, 104.0, 100.4, 100.9),
        (100.9, 101.4, 99.8, 101.0),
        (101.0, 101.6, 100.2, 101.2),
        (101.2, 101.5, 98.4, 100.7),
        (100.7, 101.2, 99.6, 100.9),
        (100.9, 101.3, 100.4, 100.8),
        (100.8, 101.6, 100.5, 101.4),
        (101.4, 107.8, 101.5, 107.4),
        (107.4, 107.6, 104.8, 105.2),
        (105.2, 105.4, 101.4, 104.0),
    ]
    start_index = len(candles)
    for offset, (open_, high, low, close) in enumerate(explicit):
        candles.append(candle(start_index + offset, open_, high, low, close))
    if not price_shift:
        return candles
    return [
        Candle(item.time, item.open + price_shift, item.high + price_shift, item.low + price_shift, item.close + price_shift, item.volume)
        for item in candles
    ]


def random_walk(symbol: str, start_price: float, count: int, seed: int, volatility: float) -> list[Candle]:
    rng = random.Random(seed)
    price = start_price
    candles = []
    for index in range(count):
        drift = rng.uniform(-volatility, volatility)
        open_ = price
        close = max(0.0001, price + drift)
        high = max(open_, close) + abs(rng.uniform(0, volatility * 0.4))
        low = min(open_, close) - abs(rng.uniform(0, volatility * 0.4))
        candles.append(candle(index, open_, high, low, close))
        price = close
    return candles


def bullish_htf() -> list[Candle]:
    moment = datetime(2025, 12, 1, tzinfo=UTC)
    pairs = [
        (102, 104), (101, 104), (100, 103), (101, 104), (102, 105),
        (103, 106), (104, 108), (105, 110), (104, 108), (103, 107),
        (103, 106), (102, 105), (101.5, 104), (102, 105), (103, 106),
        (104, 108), (105, 111), (106, 114), (105, 110), (104, 109),
        (104, 108), (103, 107), (102.5, 106), (103, 107), (104, 108),
        (105, 110), (106, 112), (107, 116), (106, 112), (105, 110),
    ]
    candles = []
    for index, (low, high) in enumerate(pairs):
        open_ = (low + high) / 2
        close = low + (high - low) * 0.6
        candles.append(Candle(moment + timedelta(hours=4 * index), open_, high, low, close))
    return candles


def find_gaps(candles: list[Candle], seconds: int) -> list[dict]:
    gaps = []
    for previous, current in zip(candles, candles[1:]):
        delta = (current.time - previous.time).total_seconds()
        if delta <= seconds * 1.5:
            continue
        weekend = previous.time.weekday() >= 4 and delta < 3 * 24 * 3600
        if weekend:
            continue
        gaps.append(
            {
                "from": previous.time.isoformat(),
                "to": current.time.isoformat(),
                "missing_seconds": delta,
                "evidence": "calculated",
            }
        )
    return gaps
