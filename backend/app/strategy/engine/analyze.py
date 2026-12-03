"""Public entry points. Every environment calls these functions."""

from __future__ import annotations

from app.strategy.engine.session import StrategySession
from app.strategy.no_trade import reason
from app.strategy.types import Candle, Decision, InstrumentProfile, MarketContext, StrategyConfig


def _session(candles: list[Candle], htf: list[Candle] | None, config: StrategyConfig, profile: InstrumentProfile, context: MarketContext) -> StrategySession:
    session = StrategySession(config, profile, context)
    if htf:
        session.set_htf(htf)
    for candle in candles:
        session.update(candle)
    return session


def trace(
    candles: list[Candle],
    *,
    config: StrategyConfig,
    profile: InstrumentProfile,
    context: MarketContext,
    htf: list[Candle] | None = None,
) -> list[Decision]:
    return _session(candles, htf, config, profile, context).decisions


def analyze(
    candles: list[Candle],
    *,
    config: StrategyConfig,
    profile: InstrumentProfile,
    context: MarketContext,
    htf: list[Candle] | None = None,
) -> Decision:
    if not candles:
        return Decision(
            action="NO_TRADE",
            instrument_id=profile.instrument_id,
            strategy_version=config.version,
            timeframe=context.timeframe,
            data_timestamp=None,
            data_status=context.data_status,
            source=context.source,
            rejection_reasons=[reason("INSUFFICIENT_DATA")],
            explanation=["No closed candles were supplied.", "The score is a weighted rules checklist, not a probability of profit."],
        )
    return trace(candles, config=config, profile=profile, context=context, htf=htf)[-1]
