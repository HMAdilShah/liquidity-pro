"""Research checks. They never write the production strategy."""

from __future__ import annotations

from app.backtesting.engine import run_backtest
from app.strategy.types import Candle, InstrumentProfile, MarketContext, StrategyConfig


def _run(candles, config, profile, context, htf, spread: float):
    report = run_backtest(candles, config=config, profile=profile, context=context, htf=htf, spread=spread, slippage=0.0)
    return {
        "trades": report.metrics["total_trades"],
        "expectancy": report.metrics["expectancy"],
        "net_profit": report.metrics["net_profit"],
        "max_drawdown_fraction": report.metrics["max_drawdown_fraction"],
        "win_rate": report.metrics["win_rate"],
    }


def split_sample(candles: list[Candle], *, config: StrategyConfig, profile: InstrumentProfile, context: MarketContext, htf: list[Candle] | None, in_sample_bars: int, spread: float = 0.0) -> dict:
    if in_sample_bars <= 0 or in_sample_bars >= len(candles):
        return {"status": "unavailable", "reason": "The sample is too short to separate in-sample and out-of-sample windows."}
    train = _run(candles[:in_sample_bars], config, profile, context, htf, spread)
    test = _run(candles[in_sample_bars:], config, profile, context, htf, spread)
    warning = None
    if (train["expectancy"] or 0) > 0 and (test["expectancy"] or 0) < 0:
        warning = "In-sample expectancy is positive and out-of-sample expectancy is negative. Do not promote this result."
    return {
        "status": "calculated",
        "in_sample": train,
        "out_of_sample": test,
        "warning": warning,
        "is_proof_of_future_profit": False,
    }


def sensitivity(candles: list[Candle], *, config: StrategyConfig, profile: InstrumentProfile, context: MarketContext, htf: list[Candle] | None, parameter: str, values: list[float], spread: float = 0.0) -> dict:
    rows = []
    for value in values:
        varied = StrategyConfig.from_dict({**config.to_dict(), parameter: value})
        rows.append({"parameter": parameter, "value": value, **_run(candles, varied, profile, context, htf, spread)})
    expectancies = [row["expectancy"] for row in rows if row["expectancy"] is not None]
    fragile = False
    if len(expectancies) >= 2 and max(expectancies) > 0 and min(expectancies) < 0:
        fragile = True
    return {
        "status": "calculated",
        "rows": rows,
        "fragile": fragile,
        "warning": "Parameter results on a short sample are research evidence only. Production was not changed.",
        "is_proof_of_future_profit": False,
    }
