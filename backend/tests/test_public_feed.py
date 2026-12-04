"""Public prices stay labeled and paper fills never reach a broker."""

from datetime import datetime, timedelta, timezone

from sqlalchemy import select

from app.market_data.public_feed import aggregate, floor_bars, parse_yahoo_chart


def _payload(price: float, stamp: int) -> dict:
    return {
        "chart": {
            "result": [
                {
                    "meta": {"symbol": "EURUSD=X", "regularMarketPrice": price, "regularMarketTime": stamp, "currency": "USD", "exchangeName": "CCY", "instrumentType": "CURRENCY"},
                    "timestamp": [stamp - 900, stamp],
                    "indicators": {"quote": [{"open": [1.1, 1.2], "high": [1.15, 1.25], "low": [1.05, 1.16], "close": [1.12, price], "volume": [None, None]}]},
                }
            ]
        }
    }


def test_yahoo_quote_is_labeled_and_not_executable():
    now = datetime(2026, 12, 4, tzinfo=timezone.utc)
    stamp = int(now.timestamp()) - 30
    quote = parse_yahoo_chart(_payload(1.08, stamp), instrument_id="EURUSD", vendor_symbol="EURUSD=X", note="Yahoo currency rate.", now=now)
    assert quote["status"] == "live"
    assert quote["source"] == "yahoo_finance"
    assert quote["executable"] is False
    assert quote["broker_submitted"] is False
    assert len(quote["bars"]) == 2


def test_old_yahoo_quote_is_not_called_live():
    now = datetime(2026, 12, 4, tzinfo=timezone.utc)
    stamp = int((now - timedelta(hours=3)).timestamp())
    quote = parse_yahoo_chart(_payload(1.08, stamp), instrument_id="EURUSD", vendor_symbol="EURUSD=X", note="Yahoo currency rate.", now=now)
    assert quote["status"] == "stale"


def test_public_prices_are_stored_and_refreshed(tmp_path, monkeypatch):
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{tmp_path / 'feed.db'}")
    from app.core.config import get_settings
    from app.database.base import Base
    from app.database.session import get_engine, get_factory, reset_engine
    from app.models import CandleRow, Instrument
    from app.services.live_feed import _store

    get_settings.cache_clear()
    reset_engine()
    Base.metadata.create_all(get_engine())
    db = get_factory()()
    when = datetime(2026, 12, 4, 12, 0, tzinfo=timezone.utc)
    db.add(Instrument(id="EURUSD", display_name="EURUSD", asset_class="fx", executable=False))
    db.commit()
    quote = {
        "instrument_id": "EURUSD",
        "status": "delayed",
        "bars": [{"time": when, "open": 1.1, "high": 1.2, "low": 1.0, "close": 1.11, "volume": None}],
    }
    _store(db, quote)
    db.commit()
    quote["bars"][0]["close"] = 1.12
    _store(db, quote)
    db.commit()
    rows = list(db.scalars(select(CandleRow).where(CandleRow.source == "yahoo_finance")).all())
    assert len(rows) == 2
    m15 = next(row for row in rows if row.timeframe == "M15")
    assert m15.close == 1.12
    assert db.get(Instrument, "EURUSD").executable is False
    assert db.get(Instrument, "EURUSD").data_source == "yahoo_finance"
    db.close()
    get_settings.cache_clear()
    reset_engine()


def test_live_quote_updates_the_open_fifteen_minute_bar():
    start = datetime(2026, 12, 4, 12, 0, tzinfo=timezone.utc)
    bars = [
        {"time": start, "open": 1, "high": 2, "low": 0.5, "close": 1.5, "volume": 1},
        {"time": start + timedelta(seconds=20), "open": 1.5, "high": 3, "low": 1.4, "close": 2.5, "volume": 1},
    ]
    merged = floor_bars(bars, 900)
    assert len(merged) == 1
    assert merged[0]["time"] == start
    assert merged[0]["open"] == 1
    assert merged[0]["high"] == 3
    assert merged[0]["close"] == 2.5


def test_four_hour_buckets_keep_the_last_close():
    start = datetime(2026, 12, 4, tzinfo=timezone.utc)
    bars = [{"time": start + timedelta(minutes=15 * index), "open": 1, "high": 2 + index, "low": 0.5, "close": 1 + index, "volume": 1} for index in range(8)]
    grouped = aggregate(bars, 4 * 60 * 60)
    assert len(grouped) == 1
    assert grouped[0]["close"] == 8
    assert grouped[0]["high"] == 9

