"""Simulated account driven by the shared strategy and the same fill rules as the backtest."""

from __future__ import annotations

from app.backtesting.engine import run_backtest
from app.strategy.types import Candle, InstrumentProfile, MarketContext, StrategyConfig


class PaperBook:
    """A paper book is a backtest that is not allowed to hold a broker client."""

    def __init__(self, *, balance: float, profile: InstrumentProfile, config: StrategyConfig, context: MarketContext):
        self.balance = balance
        self.profile = profile
        self.config = config
        self.context = context
        self.trades: list[dict] = []
        self.decisions = []
        self.report = None

    def replay(self, candles: list[Candle], htf: list[Candle] | None = None) -> None:
        context = self.context
        context.data_status = "simulated" if context.data_status == "simulated" else context.data_status
        self.report = run_backtest(
            candles,
            config=self.config,
            profile=self.profile,
            context=context,
            htf=htf,
            starting_balance=self.balance,
            spread=context.spread or 0.0,
            slippage=0.0,
            commission_per_lot=0.0,
        )
        self.trades = self.report.trades
        self.decisions = self.report.decisions
        for trade in self.trades:
            trade["execution"] = "paper"
            trade["broker_submitted"] = False
