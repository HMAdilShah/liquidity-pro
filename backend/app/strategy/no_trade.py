"""Final gates. A completed pattern can still be NO TRADE."""

from __future__ import annotations

REASON_TEXT = {
    "NO_SWEEP": "No confirmed liquidity sweep.",
    "NO_RECLAIM": "Price traded through liquidity and did not reclaim it.",
    "NO_DISPLACEMENT": "No displacement candle met the instrument threshold.",
    "NO_MSS": "No market-structure shift or change of character confirmed the sweep.",
    "NO_FVG": "The displacement sequence did not leave a fair value gap.",
    "INVALID_FVG": "Price closed through the fair value gap before a valid retracement.",
    "WAITING_RECLAIM": "Sweep seen. Waiting for a reclaim.",
    "WAITING_DISPLACEMENT": "Reclaim seen. Waiting for displacement and MSS/CHoCH.",
    "WAITING_FVG": "Waiting for a retracement into the fair value gap.",
    "POOR_RR": "Risk/reward against the nearest real liquidity target is below the minimum.",
    "NO_TARGET": "No untouched opposing liquidity target.",
    "HTF_CONFLICT": "Higher-timeframe structure conflicts with this setup.",
    "HTF_UNAVAILABLE": "Higher-timeframe context is unavailable.",
    "SPREAD": "Spread is wider than the configured limit.",
    "STALE": "Market data is stale.",
    "MARKET_CLOSED": "The market is closed.",
    "NEWS": "High-impact news risk is inside the configured no-trade window.",
    "ABNORMAL_VOL": "Volatility is dislocated. No trade.",
    "LOW_SCORE": "The rules checklist is below the configured minimum.",
    "EXPIRED": "The setup expired before every confirmation arrived.",
    "INTERMEDIATE_LIQUIDITY": "A closer untouched pool remains beyond the first sweep, without strong displacement.",
    "INSUFFICIENT_DATA": "Not enough closed candles to confirm a setup.",
    "SESSION": "The current session is outside the configured trading window.",
    "INVALIDATED": "Price closed through the sweep extreme. The setup is invalid.",
}


def reason(code: str, detail: str | None = None) -> dict[str, str]:
    return {"code": code, "message": detail or REASON_TEXT[code]}
