"""Initial registry, production strategy version, and labeled simulated candles."""

from __future__ import annotations

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.execution.guard import default_risk
from app.market_data.fixtures import bullish_htf, random_walk, structural_bullish_candles
from app.models import AppSetting, CandleRow, Instrument, StrategyVersion
from app.strategy.types import StrategyConfig

CANDIDATES = [
    ("XAUUSD", "Gold", "metal", "Metals do not use equity-session hours. Weekend closure follows the configured market calendar until broker sessions are verified."),
    ("XAGUSD", "Silver", "metal", "Candidate only. Not verified against the connected account."),
    ("XCUUSD", "Copper", "metal", "Candidate symbol only. Availability is unverified and it is not executable."),
    ("BTCUSD", "Bitcoin", "crypto", "Crypto is treated as a continuous market. This row is not broker-verified."),
    ("EURUSD", "Euro / US Dollar", "forex", "Major FX candidate. Executable only after the account instrument list returns it."),
    ("GBPUSD", "Pound / US Dollar", "forex", "Candidate only."),
    ("USDJPY", "US Dollar / Yen", "forex", "Candidate only. Tick value is not assumed to match EURUSD."),
    ("US500", "US 500", "index", "Index candidate. Not assumed to be offered by the Exness account."),
    ("USOIL", "US Oil", "energy", "Energy candidate. Not executable until verified."),
    ("XNGUSD", "Natural gas", "energy", "Candidate symbol only. Not executable."),
    ("NVDA", "NVIDIA", "stock", "Stock candidate. Not marked executable. The standard Exness trading API often does not list cash equities."),
    ("TSLA", "Tesla", "stock", "Stock candidate. Data-only until a verified source exists. Not executable."),
    ("INTC", "Intel", "stock", "Stock candidate. Not executable."),
    ("META", "Meta", "stock", "Stock candidate. Not executable."),
    ("GOOGL", "Alphabet", "stock", "Stock candidate. Not executable."),
    ("AMD", "AMD", "stock", "Stock candidate. Not executable."),
    ("AMZN", "Amazon", "stock", "Stock candidate. Not executable."),
]

ASSUMPTIONS = {
    "XAUUSD": dict(tick_size=0.01, contract_size=100, volume_min=0.01, volume_max=50, volume_step=0.01, point_digits=2, quote_currency="USD", base_currency="XAU"),
    "EURUSD": dict(tick_size=0.00001, contract_size=100000, volume_min=0.01, volume_max=100, volume_step=0.01, point_digits=5, quote_currency="USD", base_currency="EUR"),
    "BTCUSD": dict(tick_size=0.01, contract_size=1, volume_min=0.01, volume_max=10, volume_step=0.01, point_digits=2, quote_currency="USD", base_currency="BTC"),
}


def seed(db: Session, demo: bool = True) -> None:
    if db.get(StrategyVersion, "liquidity-sweep-1.0.0") is None:
        db.add(
            StrategyVersion(
                version="liquidity-sweep-1.0.0",
                environment="production",
                config=StrategyConfig().to_dict(),
                approved=True,
                notes="Initial production rules. Research edits do not change this row until an explicit promotion.",
            )
        )
    if db.get(AppSetting, "risk") is None:
        db.add(AppSetting(key="risk", value=default_risk()))
    if db.get(AppSetting, "kill_switch") is None:
        db.add(AppSetting(key="kill_switch", value={"enabled": False}))
    if db.get(Instrument, "XAUUSD") is None:
        for symbol, name, asset, note in CANDIDATES:
            assumption = ASSUMPTIONS.get(symbol, {})
            simulated = symbol in ASSUMPTIONS
            db.add(
                Instrument(
                    id=symbol,
                    display_name=name,
                    asset_class=asset,
                    broker_symbol=None,
                    data_source="simulated_fixture" if simulated else "unavailable",
                    data_status="simulated" if simulated else "unavailable",
                    execution_provider=None,
                    executable=False,
                    availability="unverified",
                    specs_status="research_assumption" if assumption else "unverified",
                    trading_hours_note=note,
                    spread_note="No live spread. A research spread can be entered for a backtest.",
                    notes=note + " Research contract numbers are assumptions, not account specifications.",
                    **assumption,
                )
            )
    if demo:
        db.execute(delete(CandleRow).where(CandleRow.source == "simulated_fixture"))
        _insert(db, "XAUUSD", "M15", structural_bullish_candles(2550))
        _insert(db, "XAUUSD", "H4", [_shift(item, 2550) for item in bullish_htf()])
        _insert(db, "EURUSD", "M15", random_walk("EURUSD", 1.0850, 180, 7, 0.0004))
        _insert(db, "BTCUSD", "M15", random_walk("BTCUSD", 95000, 180, 11, 180))
    db.commit()


def _shift(item, amount: float):
    from app.strategy.types import Candle

    return Candle(item.time, item.open + amount, item.high + amount, item.low + amount, item.close + amount, item.volume)


def _insert(db: Session, instrument_id: str, timeframe: str, candles) -> None:
    for candle in candles:
        db.add(
            CandleRow(
                instrument_id=instrument_id,
                timeframe=timeframe,
                open_time=candle.time,
                open=candle.open,
                high=candle.high,
                low=candle.low,
                close=candle.close,
                volume=candle.volume,
                source="simulated_fixture",
                data_status="simulated",
            )
        )
