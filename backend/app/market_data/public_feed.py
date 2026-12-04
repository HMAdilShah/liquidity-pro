"""Public prices for paper trading when Exness is not connected.

Yahoo Finance is a market-data website, not the broker. Each symbol is named
in the quote so a futures contract is never presented as an Exness spot price.
"""

from __future__ import annotations

from datetime import datetime, timezone

FEEDS = {
    "XAUUSD247": {"vendor_symbol": "PAXG-USD", "note": "24/7 gold. Pax Gold on Yahoo Finance, which keeps printing through the weekend. This is not the broker's XAUUSD247 quote."},
    "XAUUSD": {"vendor_symbol": "GC=F", "note": "COMEX gold futures via Yahoo Finance. The session closes over the weekend. Not an Exness spot quote."},
    "XAGUSD": {"vendor_symbol": "SI=F", "note": "COMEX silver futures via Yahoo Finance. Not an Exness spot quote."},
    "XCUUSD": {"vendor_symbol": "HG=F", "note": "COMEX copper futures via Yahoo Finance. Not an Exness spot quote."},
    "EURUSD": {"vendor_symbol": "EURUSD=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "GBPUSD": {"vendor_symbol": "GBPUSD=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "USDJPY": {"vendor_symbol": "USDJPY=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "AUDUSD": {"vendor_symbol": "AUDUSD=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "NZDUSD": {"vendor_symbol": "NZDUSD=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "USDCAD": {"vendor_symbol": "USDCAD=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "USDCHF": {"vendor_symbol": "USDCHF=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "EURGBP": {"vendor_symbol": "EURGBP=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "EURJPY": {"vendor_symbol": "EURJPY=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "GBPJPY": {"vendor_symbol": "GBPJPY=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "AUDJPY": {"vendor_symbol": "AUDJPY=X", "note": "Yahoo Finance currency rate. Not an Exness tradable quote."},
    "BTCUSD": {"vendor_symbol": "BTC-USD", "note": "Yahoo Finance BTC-USD. Not an Exness crypto CFD."},
    "ETHUSD": {"vendor_symbol": "ETH-USD", "note": "Yahoo Finance ETH-USD. Not an Exness crypto CFD."},
    "SOLUSD": {"vendor_symbol": "SOL-USD", "note": "Yahoo Finance SOL-USD. Not an Exness crypto CFD."},
    "XRPUSD": {"vendor_symbol": "XRP-USD", "note": "Yahoo Finance XRP-USD. Not an Exness crypto CFD."},
    "USOIL": {"vendor_symbol": "CL=F", "note": "NYMEX crude futures via Yahoo Finance. Not an Exness USOIL quote."},
    "UKOIL": {"vendor_symbol": "BZ=F", "note": "Brent crude futures via Yahoo Finance. Not an Exness UKOIL quote."},
    "US500": {"vendor_symbol": "^GSPC", "note": "S&P 500 index via Yahoo Finance. Not an Exness US500 CFD."},
    "US100": {"vendor_symbol": "^NDX", "note": "Nasdaq 100 index via Yahoo Finance. Not an Exness US100 CFD."},
    "US30": {"vendor_symbol": "^DJI", "note": "Dow Jones index via Yahoo Finance. Not an Exness US30 CFD."},
    "DE40": {"vendor_symbol": "^GDAXI", "note": "DAX index via Yahoo Finance. Not an Exness DE40 CFD."},
    "UK100": {"vendor_symbol": "^FTSE", "note": "FTSE 100 index via Yahoo Finance. Not an Exness UK100 CFD."},
    "NVDA": {"vendor_symbol": "NVDA", "note": "NVIDIA share price via Yahoo Finance. Not an Exness stock CFD. The cash session is closed on weekends."},
    "TSLA": {"vendor_symbol": "TSLA", "note": "Tesla share price via Yahoo Finance. Not an Exness stock CFD. The cash session is closed on weekends."},
    "INTC": {"vendor_symbol": "INTC", "note": "Intel share price via Yahoo Finance. Not an Exness stock CFD. The cash session is closed on weekends."},
    "META": {"vendor_symbol": "META", "note": "Meta share price via Yahoo Finance. Not an Exness stock CFD. The cash session is closed on weekends."},
    "GOOGL": {"vendor_symbol": "GOOGL", "note": "Alphabet share price via Yahoo Finance. Not an Exness stock CFD. The cash session is closed on weekends."},
    "AMD": {"vendor_symbol": "AMD", "note": "AMD share price via Yahoo Finance. Not an Exness stock CFD. The cash session is closed on weekends."},
    "AMZN": {"vendor_symbol": "AMZN", "note": "Amazon share price via Yahoo Finance. Not an Exness stock CFD. The cash session is closed on weekends."},
}

SOURCE = "yahoo_finance"


def parse_yahoo_chart(payload: dict, *, instrument_id: str, vendor_symbol: str, note: str, now: datetime | None = None) -> dict:
    result = (payload.get("chart") or {}).get("result") or []
    if not result:
        error = ((payload.get("chart") or {}).get("error") or {}).get("description") or "Yahoo Finance returned no candles."
        return {"instrument_id": instrument_id, "status": "unavailable", "error": error, "bars": [], "source": SOURCE}
    meta = result[0].get("meta") or {}
    timestamps = result[0].get("timestamp") or []
    quote = ((result[0].get("indicators") or {}).get("quote") or [{}])[0]
    bars = []
    for index, stamp in enumerate(timestamps):
        try:
            open_, high, low, close = quote["open"][index], quote["high"][index], quote["low"][index], quote["close"][index]
        except (KeyError, IndexError, TypeError):
            continue
        if None in (open_, high, low, close):
            continue
        bars.append(
            {
                "time": datetime.fromtimestamp(int(stamp), tz=timezone.utc),
                "open": float(open_),
                "high": float(high),
                "low": float(low),
                "close": float(close),
                "volume": None if quote.get("volume") is None or quote["volume"][index] is None else float(quote["volume"][index]),
            }
        )
    market_time = meta.get("regularMarketTime")
    observed = None if market_time is None else datetime.fromtimestamp(int(market_time), tz=timezone.utc)
    clock = now or datetime.now(timezone.utc)
    age = None if observed is None else (clock - observed).total_seconds()
    if observed is None or meta.get("regularMarketPrice") is None:
        status = "unavailable"
    elif age is not None and age <= 180:
        status = "live"
    elif age is not None and age <= 1800:
        status = "delayed"
    else:
        status = "stale"
    return {
        "instrument_id": instrument_id,
        "vendor_symbol": meta.get("symbol") or vendor_symbol,
        "source": SOURCE,
        "note": note,
        "price": None if meta.get("regularMarketPrice") is None else float(meta["regularMarketPrice"]),
        "observed_at": None if observed is None else observed.isoformat(),
        "age_seconds": None if age is None else int(age),
        "status": status,
        "currency": meta.get("currency"),
        "exchange": meta.get("exchangeName"),
        "instrument_type": meta.get("instrumentType"),
        "bars": bars,
        "executable": False,
        "broker_submitted": False,
    }


def floor_bars(bars: list[dict], seconds: int) -> list[dict]:
    """Put the in-progress quote into the open candle instead of starting a new one."""
    buckets: dict[int, dict] = {}
    for bar in bars:
        stamp = int(bar["time"].timestamp())
        key = stamp - (stamp % seconds)
        current = buckets.get(key)
        if current is None:
            buckets[key] = {
                "time": datetime.fromtimestamp(key, tz=timezone.utc),
                "open": bar["open"],
                "high": bar["high"],
                "low": bar["low"],
                "close": bar["close"],
                "volume": bar["volume"],
            }
            continue
        current["high"] = max(current["high"], bar["high"])
        current["low"] = min(current["low"], bar["low"])
        current["close"] = bar["close"]
        if bar["volume"] is not None:
            current["volume"] = (current["volume"] or 0) + bar["volume"]
    return [buckets[key] for key in sorted(buckets)]


def aggregate(bars: list[dict], seconds: int) -> list[dict]:
    buckets: dict[int, dict] = {}
    for bar in bars:
        stamp = int(bar["time"].timestamp())
        key = stamp - (stamp % seconds)
        current = buckets.get(key)
        if current is None:
            buckets[key] = {
                "time": datetime.fromtimestamp(key, tz=timezone.utc),
                "open": bar["open"],
                "high": bar["high"],
                "low": bar["low"],
                "close": bar["close"],
                "volume": bar["volume"],
            }
            continue
        current["high"] = max(current["high"], bar["high"])
        current["low"] = min(current["low"], bar["low"])
        current["close"] = bar["close"]
        if bar["volume"] is not None:
            current["volume"] = (current["volume"] or 0) + bar["volume"]
    return [buckets[key] for key in sorted(buckets)]
