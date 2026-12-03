"""Build the same decision the live path would validate. This function does not send an order."""

from __future__ import annotations

from app.strategy.engine.analyze import analyze
from app.strategy.types import Candle, Decision, InstrumentProfile, MarketContext, StrategyConfig


def prepare_execution_decision(
    candles: list[Candle],
    *,
    config: StrategyConfig,
    profile: InstrumentProfile,
    context: MarketContext,
    htf: list[Candle] | None = None,
) -> Decision:
    return analyze(candles, config=config, profile=profile, context=context, htf=htf)
