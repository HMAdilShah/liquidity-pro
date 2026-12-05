"""Public prices for paper trading when Exness is not connected.

Yahoo Finance is a market-data website, not the broker. Each symbol is named
in the quote so a futures contract is never presented as an Exness spot price.
"""

from __future__ import annotations

from datetime import datetime, timezone

def _listed(vendor: str, name: str) -> dict:
    return {"vendor_symbol": vendor, "note": f"Exness lists {name}. This figure is a Yahoo Finance price, not the Exness quote."}


FEEDS = {
    "XAUUSD": _listed("GC=F", "XAUUSD gold"),
    "XAUUSD247": {
        "vendor_symbol": "GC=F+PAXG",
        "note": "Exness lists XAUUSD247 for 24/7 gold with its own Special Price Offset. Public series: live Pax Gold weekend movement shifted onto the COMEX gold (GC=F) level so the price sits near Exness gold, not raw PAXG. Still not the Exness quote.",
    },
    "XAGUSD": _listed("SI=F", "XAGUSD silver"),
    "XPTUSD": _listed("PL=F", "XPTUSD platinum"),
    "EURUSD": _listed("EURUSD=X", "EURUSD"),
    "GBPUSD": _listed("GBPUSD=X", "GBPUSD"),
    "USDJPY": _listed("USDJPY=X", "USDJPY"),
    "USDCHF": _listed("USDCHF=X", "USDCHF"),
    "USDCAD": _listed("USDCAD=X", "USDCAD"),
    "AUDUSD": _listed("AUDUSD=X", "AUDUSD"),
    "NZDUSD": _listed("NZDUSD=X", "NZDUSD"),
    "EURGBP": _listed("EURGBP=X", "EURGBP"),
    "EURJPY": _listed("EURJPY=X", "EURJPY"),
    "EURCHF": _listed("EURCHF=X", "EURCHF"),
    "EURAUD": _listed("EURAUD=X", "EURAUD"),
    "EURCAD": _listed("EURCAD=X", "EURCAD"),
    "EURNZD": _listed("EURNZD=X", "EURNZD"),
    "GBPJPY": _listed("GBPJPY=X", "GBPJPY"),
    "GBPCHF": _listed("GBPCHF=X", "GBPCHF"),
    "GBPAUD": _listed("GBPAUD=X", "GBPAUD"),
    "GBPCAD": _listed("GBPCAD=X", "GBPCAD"),
    "AUDJPY": _listed("AUDJPY=X", "AUDJPY"),
    "AUDNZD": _listed("AUDNZD=X", "AUDNZD"),
    "AUDCAD": _listed("AUDCAD=X", "AUDCAD"),
    "NZDJPY": _listed("NZDJPY=X", "NZDJPY"),
    "CADJPY": _listed("CADJPY=X", "CADJPY"),
    "CHFJPY": _listed("CHFJPY=X", "CHFJPY"),
    "BTCUSD": _listed("BTC-USD", "BTCUSD"),
    "ETHUSD": _listed("ETH-USD", "ETHUSD"),
    "LTCUSD": _listed("LTC-USD", "LTCUSD"),
    "XRPUSD": _listed("XRP-USD", "XRPUSD"),
    "BCHUSD": _listed("BCH-USD", "BCHUSD"),
    "ADAUSD": _listed("ADA-USD", "ADAUSD"),
    "USOIL": _listed("CL=F", "USOIL"),
    "UKOIL": _listed("BZ=F", "UKOIL"),
    "XNGUSD": _listed("NG=F", "XNGUSD"),
    "US30": _listed("^DJI", "US30"),
    "US500": _listed("^GSPC", "US500"),
    "USTEC": _listed("^NDX", "USTEC, the Nasdaq-100"),
    "UK100": _listed("^FTSE", "UK100"),
    "DE40": _listed("^GDAXI", "DE40"),
    "JP225": _listed("^N225", "JP225"),
    "FR40": _listed("^FCHI", "FR40"),
    "AU200": _listed("^AXJO", "AU200"),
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
