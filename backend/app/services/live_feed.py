"""Refresh public prices and record paper fills against those prices."""

from __future__ import annotations

import logging
import uuid
from datetime import datetime, timezone

import httpx
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.market_data.public_feed import FEEDS, SOURCE, aggregate, floor_bars, parse_yahoo_chart
from app.models import AuditEvent, CandleRow, Instrument, JournalEntry, PaperOrder

log = logging.getLogger("liquiditypro.feed")


class MarketTape:
    def __init__(self) -> None:
        self.quotes: dict[str, dict] = {}
        self.error: str | None = None
        self.updated_at: datetime | None = None

    def summary(self) -> dict:
        statuses = [item.get("status") for item in self.quotes.values()]
        if "live" in statuses:
            status = "live"
        elif "delayed" in statuses:
            status = "delayed"
        elif self.quotes:
            status = "stale"
        else:
            status = "unavailable"
        return {
            "status": status,
            "source": SOURCE if self.quotes else "simulated_fixture",
            "live": status == "live",
            "broker": "not_exness",
            "error": self.error,
            "updated_at": None if self.updated_at is None else self.updated_at.isoformat(),
            "note": "Public prices are for charts and paper trading. They are not Exness quotes and cannot be used for a live order.",
            "quotes": list(self.quotes.values()),
        }


TAPE = MarketTape()


async def refresh_public_feed(factory) -> None:
    try:
        async with httpx.AsyncClient(timeout=20, headers={"User-Agent": "LiquidityPro/0.1"}) as client:
            parsed = []
            for instrument_id, spec in FEEDS.items():
                symbol = spec["vendor_symbol"]
                response = await client.get("https://query1.finance.yahoo.com/v8/finance/chart/" + symbol, params={"interval": "15m", "range": "5d"})
                response.raise_for_status()
                parsed.append(parse_yahoo_chart(response.json(), instrument_id=instrument_id, vendor_symbol=symbol, note=spec["note"]))
    except Exception as exc:  # noqa: BLE001
        TAPE.error = "Public price feed did not respond. Simulated candles remain available."
        log.warning("public feed failed: %s", exc)
        return
    for quote in parsed:
        TAPE.quotes[quote["instrument_id"]] = {key: value for key, value in quote.items() if key != "bars"}
    TAPE.error = None
    TAPE.updated_at = datetime.now(timezone.utc)
    # get_factory returns the sessionmaker; call it, then open a session.
    db = factory()()
    try:
        for quote in parsed:
            _store(db, quote)
        db.commit()
    except Exception:
        db.rollback()
        log.exception("public prices arrived but could not be stored")
        TAPE.error = "Public prices are available for paper trading, but the chart candles could not be stored."
    finally:
        db.close()


def _store(db: Session, quote: dict) -> None:
    instrument = db.get(Instrument, quote["instrument_id"])
    if instrument is not None and quote["status"] != "unavailable":
        instrument.data_source = SOURCE
        instrument.data_status = quote["status"]
        instrument.executable = False
    bars = floor_bars(quote["bars"], 15 * 60)
    _drop_off_grid(db, quote["instrument_id"], "M15", 15 * 60)
    _upsert(db, quote["instrument_id"], "M15", bars, quote["status"])
    _upsert(db, quote["instrument_id"], "H4", aggregate(bars, 4 * 60 * 60), quote["status"])


def _drop_off_grid(db: Session, instrument_id: str, timeframe: str, seconds: int) -> None:
    rows = db.scalars(
        select(CandleRow).where(
            CandleRow.instrument_id == instrument_id,
            CandleRow.timeframe == timeframe,
            CandleRow.source == SOURCE,
        )
    ).all()
    for row in rows:
        stamp = int(_as_utc(row.open_time).timestamp())
        if stamp % seconds != 0:
            db.delete(row)


def _as_utc(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


def _upsert(db: Session, instrument_id: str, timeframe: str, bars: list[dict], status: str) -> None:
    existing = db.scalars(
        select(CandleRow).where(
            CandleRow.instrument_id == instrument_id,
            CandleRow.timeframe == timeframe,
            CandleRow.source == SOURCE,
        )
    ).all()
    by_time = {int(_as_utc(row.open_time).timestamp()): row for row in existing}
    for bar in bars:
        row = by_time.get(int(_as_utc(bar["time"]).timestamp()))
        if row is None:
            created = CandleRow(
                instrument_id=instrument_id,
                timeframe=timeframe,
                open_time=bar["time"],
                open=bar["open"],
                high=bar["high"],
                low=bar["low"],
                close=bar["close"],
                volume=bar["volume"],
                source=SOURCE,
                data_status=status,
            )
            db.add(created)
            by_time[int(_as_utc(bar["time"]).timestamp())] = created
            continue
        row.open = bar["open"]
        row.high = bar["high"]
        row.low = bar["low"]
        row.close = bar["close"]
        row.volume = bar["volume"]
        row.data_status = status


def paper_at_market(db: Session, instrument_id: str, side: str, volume: float) -> dict:
    quote = TAPE.quotes.get(instrument_id)
    if quote is None or quote.get("price") is None or quote.get("status") not in {"live", "delayed"}:
        reason = "No fresh public price is available, so no paper fill was invented."
        return {"status": "REJECTED", "broker_submitted": False, "filled": False, "reason": reason, "instrument_id": instrument_id}
    if volume <= 0:
        return {"status": "REJECTED", "broker_submitted": False, "filled": False, "reason": "Volume must be above zero.", "instrument_id": instrument_id}
    if side not in {"buy", "sell"}:
        return {"status": "REJECTED", "broker_submitted": False, "filled": False, "reason": "Side must be buy or sell.", "instrument_id": instrument_id}
    order = PaperOrder(
        id=str(uuid.uuid4()),
        instrument_id=instrument_id,
        side=side,
        order_type="market",
        volume=volume,
        price=quote["price"],
        status="FILLED",
        payload={
            "broker_submitted": False,
            "execution": "paper",
            "source": quote.get("source"),
            "vendor_symbol": quote.get("vendor_symbol"),
            "data_status": quote.get("status"),
            "note": quote.get("note"),
            "spread": "unavailable",
        },
    )
    db.add(order)
    db.add(
        JournalEntry(
            id=str(uuid.uuid4()),
            source="paper",
            instrument_id=instrument_id,
            direction=side,
            entry=quote["price"],
            volume=volume,
            notes=quote.get("note") or "",
            execution_type="paper",
            payload={"broker_submitted": False, "vendor_symbol": quote.get("vendor_symbol"), "data_status": quote.get("status")},
        )
    )
    db.add(AuditEvent(category="paper", message=f"Paper {side} {instrument_id} at public price", payload={"broker_submitted": False, "source": quote.get("source")}))
    db.commit()
    return {
        "id": order.id,
        "status": "FILLED",
        "filled": True,
        "broker_submitted": False,
        "price": quote["price"],
        "instrument_id": instrument_id,
        "side": side,
        "volume": volume,
        "source": quote.get("source"),
        "vendor_symbol": quote.get("vendor_symbol"),
        "data_status": quote.get("status"),
        "note": quote.get("note"),
    }
