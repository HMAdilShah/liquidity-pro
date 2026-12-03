"""Deterministic strategy tests. The fixture is price structure, not a hardcoded signal."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

from app.market_data.fixtures import structural_bullish_candles
from app.strategy.engine.analyze import analyze, trace
from app.strategy.structure.swings import is_swing_high, is_swing_low
from app.strategy.types import Candle, InstrumentProfile, MarketContext, StrategyConfig

UTC = timezone.utc
START = datetime(2026, 1, 5, 8, 0, tzinfo=UTC)


def bar(index: int, open_: float, high: float, low: float, close: float, *, minutes: int = 15) -> Candle:
    high = max(high, open_, close, low)
    low = min(low, open_, close, high)
    return Candle(START + timedelta(minutes=minutes * index), open_, high, low, close, volume=100)


def profile() -> InstrumentProfile:
    return InstrumentProfile(
        instrument_id="TEST",
        symbol="TEST",
        asset_class="metal",
        tick_size=0.01,
        price_decimals=2,
        contract_size=100,
        volume_min=0.01,
        volume_max=100,
        volume_step=0.01,
        specs_status="research_assumption",
        quote_currency="USD",
        account_currency="USD",
    )


def context(**overrides) -> MarketContext:
    base = dict(
        data_status="historical",
        source="unit-fixture",
        spread=0.05,
        news_risk="none",
        timeframe="M15",
        htf_timeframe="H4",
        htf_seconds=4 * 60 * 60,
        setup_seconds=15 * 60,
        equity=100000,
        allow_research_assumptions=True,
    )
    base.update(overrides)
    return MarketContext(**base)


def config(**overrides) -> StrategyConfig:
    base = StrategyConfig(require_htf_alignment=True)
    if overrides:
        return StrategyConfig.from_dict({**base.to_dict(), **overrides})
    return base


def _zigzag(pairs: list[tuple[float, float]]) -> list[Candle]:
    moment = datetime(2025, 12, 1, tzinfo=UTC)
    candles = []
    for index, (low, high) in enumerate(pairs):
        open_ = (low + high) / 2
        close = low + (high - low) * 0.6
        candles.append(Candle(moment + timedelta(hours=4 * index), open_, high, low, close))
    return candles


def rising_htf() -> list[Candle]:
    return _zigzag(
        [
            (102, 104),
            (101, 104),
            (100, 103),
            (101, 104),
            (102, 105),
            (103, 106),
            (104, 108),
            (105, 110),
            (104, 108),
            (103, 107),
            (103, 106),
            (102, 105),
            (101.5, 104),
            (102, 105),
            (103, 106),
            (104, 108),
            (105, 111),
            (106, 114),
            (105, 110),
            (104, 109),
            (104, 108),
            (103, 107),
            (102.5, 106),
            (103, 107),
            (104, 108),
            (105, 110),
            (106, 112),
            (107, 116),
            (106, 112),
            (105, 110),
        ]
    )


def falling_htf() -> list[Candle]:
    return _zigzag([(200 - high, 200 - low) for low, high in ((candle.low, candle.high) for candle in rising_htf())])


def bullish_series() -> list[Candle]:
    return structural_bullish_candles(0)


def test_swing_waits_for_right_bars():
    candles = [
        bar(0, 10, 11, 9, 10),
        bar(1, 10, 12, 9.5, 11),
        bar(2, 11, 14, 10.5, 13),
        bar(3, 13, 13.2, 11, 11.4),
        bar(4, 11.4, 12, 10.8, 11.2),
    ]
    assert is_swing_high(candles[:4], 2, 2, 2) is False
    assert is_swing_high(candles, 2, 2, 2) is True
    assert is_swing_low(candles, 0, 2, 2) is False


def test_bullish_model_buys_only_after_retrace():
    candles = bullish_series()
    decisions = trace(candles, config=config(), profile=profile(), context=context(), htf=rising_htf())
    buys = [item for item in decisions if item.action == "BUY"]
    assert buys, _debug(decisions)
    buy = buys[-1]
    assert buy.stop is not None and buy.entry is not None and buy.tp1 is not None
    assert buy.stop < buy.entry < buy.tp1
    assert buy.rr1 is not None and buy.rr1 >= 1.5
    assert buy.score_is_probability is False
    assert "probability of profit" in " ".join(buy.explanation)
    assert buy.position_size is not None
    assert buy.position_size["live_allowed"] is False
    before = decisions[buy.bar_index - 1]
    assert before.action != "BUY"


def test_same_prefix_does_not_change_when_future_is_appended():
    candles = bullish_series()
    htf = rising_htf()
    early = analyze(candles[:48], config=config(), profile=profile(), context=context(), htf=htf)
    later = trace(candles, config=config(), profile=profile(), context=context(), htf=htf)[47]
    assert early.action == later.action
    assert early.entry == later.entry
    assert early.rejection_reasons == later.rejection_reasons


def test_future_htf_candle_is_ignored():
    candles = bullish_series()
    htf = rising_htf()
    base = analyze(candles, config=config(), profile=profile(), context=context(), htf=htf)
    leaked = htf + [
        Candle(datetime(2026, 2, 1, tzinfo=UTC), 10, 11, 1, 2),
    ]
    leaked_decision = analyze(candles, config=config(), profile=profile(), context=context(), htf=leaked)
    assert base.action == leaked_decision.action
    assert base.entry == leaked_decision.entry
    assert base.htf["closed_candles"] == leaked_decision.htf["closed_candles"]


def test_wick_without_reclaim_is_not_a_buy():
    candles = bullish_series()
    # Replace the reclaim and everything after with a close that stays below the pool.
    cut = candles[:50]
    last = cut[-1]
    cut[-1] = Candle(last.time, last.open, last.high, last.low, last.low + 0.05)
    decision = analyze(cut, config=config(), profile=profile(), context=context(), htf=rising_htf())
    assert decision.action != "BUY"


def test_poor_reward_rejects_without_moving_the_target():
    candles = bullish_series()
    decision = analyze(
        candles,
        config=config(min_rr=50),
        profile=profile(),
        context=context(),
        htf=rising_htf(),
    )
    assert decision.action == "NO_TRADE"
    assert decision.rejection_reasons
    assert decision.rejection_reasons[0]["code"] in {"POOR_RR", "NO_TARGET", "NO_SWEEP", "LOW_SCORE"}


def test_htf_conflict_blocks_the_long():
    candles = bullish_series()
    decision = analyze(candles, config=config(), profile=profile(), context=context(), htf=falling_htf())
    assert decision.action == "NO_TRADE", _debug([decision])
    assert any(item["code"] == "HTF_CONFLICT" for item in decision.rejection_reasons)


def test_stale_and_closed_market_block_entries():
    candles = bullish_series()
    stale = analyze(candles, config=config(), profile=profile(), context=context(stale=True), htf=rising_htf())
    closed = analyze(candles, config=config(), profile=profile(), context=context(market_open=False), htf=rising_htf())
    assert stale.action != "BUY"
    assert closed.action == "NO_TRADE"
    assert any(item["code"] == "MARKET_CLOSED" for item in closed.rejection_reasons)


def test_live_analysis_backtest_and_execution_share_the_decision():
    from app.backtesting.engine import run_backtest
    from app.execution.prepare import prepare_execution_decision
    from app.paper.engine import PaperBook

    candles = bullish_series()
    htf = rising_htf()
    cfg = config()
    prof = profile()
    ctx = context()
    live = analyze(candles, config=cfg, profile=prof, context=ctx, htf=htf)
    prepared = prepare_execution_decision(candles, config=cfg, profile=prof, context=ctx, htf=htf)
    report = run_backtest(candles, config=cfg, profile=prof, context=ctx, htf=htf, starting_balance=100000, spread=0.0, slippage=0.0, commission_per_lot=0.0)
    paper = PaperBook(balance=100000, profile=prof, config=cfg, context=ctx)
    paper.replay(candles, htf=htf)
    assert live.action == prepared.action == "BUY"
    assert live.entry == prepared.entry
    assert live.stop == prepared.stop
    assert live.tp1 == prepared.tp1
    assert report.decisions[-1].action == live.action
    assert paper.decisions[-1].action == live.action
    assert report.trades, "backtest should fill the shared BUY"
    assert paper.trades, "paper should fill the shared BUY without a broker"
    assert report.trades[0]["entry"] == live.entry
    assert paper.trades[0]["strategy_entry"] == live.entry
    assert paper.trades[0]["broker_submitted"] is False
    assert paper.trades[0]["entry"] != live.entry


def _debug(decisions) -> str:
    tail = decisions[-12:]
    lines = []
    for item in tail:
        codes = [reason["code"] for reason in item.rejection_reasons]
        lines.append(
            f"{item.bar_index} {item.action} missing={item.missing_confirmations} reasons={codes} "
            f"entry={item.entry} stop={item.stop} tp={item.tp1} score={item.score} htf={item.htf.get('bias')} "
            f"regime={item.regime.get('regime')} setups={item.sweeps[-2:]}"
        )
    return "\n".join(lines)
