"""Trend labels from confirmed swings only."""

from __future__ import annotations

from app.strategy.types import Swing


def label_structure(swings: list[Swing]) -> dict:
    labels: dict[int, str] = {}
    last_high: float | None = None
    last_low: float | None = None
    for swing in swings:
        if swing.kind == "high":
            if last_high is None:
                labels[swing.index] = "H"
            else:
                labels[swing.index] = "HH" if swing.price > last_high else "LH"
            last_high = swing.price
        else:
            if last_low is None:
                labels[swing.index] = "L"
            else:
                labels[swing.index] = "HL" if swing.price > last_low else "LL"
            last_low = swing.price
    highs = [swing for swing in swings if swing.kind == "high"]
    lows = [swing for swing in swings if swing.kind == "low"]
    trend = "undetermined"
    if len(highs) >= 2 and len(lows) >= 2:
        higher_high = highs[-1].price > highs[-2].price
        higher_low = lows[-1].price > lows[-2].price
        lower_high = highs[-1].price < highs[-2].price
        lower_low = lows[-1].price < lows[-2].price
        if higher_high and higher_low:
            trend = "bullish"
        elif lower_high and lower_low:
            trend = "bearish"
        else:
            trend = "transition"
    return {
        "trend": trend,
        "labels": {str(key): value for key, value in labels.items()},
        "last_high": None if not highs else highs[-1].price,
        "last_low": None if not lows else lows[-1].price,
        "evidence": "calculated",
    }
