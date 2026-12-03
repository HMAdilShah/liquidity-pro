"""Candle backtest.

Entry fills on the bar where the shared strategy returns BUY or SELL. The limit
price was known at the previous close. Take-profit is not booked on the entry
bar. If a later bar touches both stop and target and no ticks are available,
the stop is filled first.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime

from app.strategy.engine.session import StrategySession
from app.strategy.types import Candle, Decision, InstrumentProfile, MarketContext, StrategyConfig


@dataclass
class BacktestReport:
    decisions: list[Decision]
    trades: list[dict] = field(default_factory=list)
    equity_curve: list[dict] = field(default_factory=list)
    metrics: dict = field(default_factory=dict)
    warnings: list[str] = field(default_factory=list)
    assumptions: list[str] = field(default_factory=list)


def _point_value(profile: InstrumentProfile) -> float | None:
    if profile.contract_size and profile.quote_currency == profile.account_currency:
        return float(profile.contract_size)
    if profile.tick_value_account and profile.tick_size:
        return float(profile.tick_value_account) / float(profile.tick_size)
    return None


def _volume(decision: Decision) -> float:
    sized = (decision.position_size or {}).get("volume")
    return float(sized or 0.01)


def run_backtest(
    candles: list[Candle],
    *,
    config: StrategyConfig,
    profile: InstrumentProfile,
    context: MarketContext,
    htf: list[Candle] | None = None,
    starting_balance: float = 100_000,
    spread: float = 0.0,
    slippage: float = 0.0,
    commission_per_lot: float = 0.0,
    swap_per_lot_per_night: float = 0.0,
) -> BacktestReport:
    session = StrategySession(config, profile, context)
    if htf:
        session.set_htf(htf)
    balance = starting_balance
    equity = starting_balance
    position: dict | None = None
    trades: list[dict] = []
    curve: list[dict] = []
    point = _point_value(profile)
    assumptions = [
        "Signal and protective prices come from the shared strategy session.",
        "A limit entry is filled on the signal bar at the strategy entry. A gap through the stop cancels the fill.",
        "Take-profit is evaluated after the entry bar.",
        "If stop and target are both inside one later candle, the stop is filled and the target is not.",
        "Positive gap improvement is not taken. Adverse stop gaps are taken.",
    ]
    warnings: list[str] = []
    if point is None:
        warnings.append("No verified point value. Cash P/L is unavailable and trades record R only.")
    if profile.specs_status != "verified":
        warnings.append("Instrument specifications are not broker-verified. Results use the supplied research profile.")
    if swap_per_lot_per_night == 0:
        assumptions.append("Swap or financing is zero because no verified financing rate was supplied.")
    if context.data_status == "simulated":
        warnings.append("Candles are simulated. This run is not evidence of live performance.")

    for candle in candles:
        if position is not None:
            _manage(position, candle, config, balance_state := {}, slippage)
            if position["status"] == "closed":
                cash = _cash(position, point, commission_per_lot)
                position["pnl"] = cash
                if cash is not None:
                    balance += cash
                trades.append(position)
                position = None
            elif balance_state.get("partial_cash"):
                if point is not None:
                    balance += balance_state["partial_cash"]
        decision = session.update(candle)
        if position is None and decision.action in {"BUY", "SELL"} and decision.entry is not None and decision.stop is not None:
            if _entry_cancelled(candle, decision):
                warnings.append(f"Signal at {candle.time.isoformat()} was not filled because the bar traded through the stop.")
            else:
                direction = "buy" if decision.action == "BUY" else "sell"
                adverse = spread / 2 + slippage
                entry = decision.entry + adverse if direction == "buy" else decision.entry - adverse
                position = {
                    "instrument_id": profile.instrument_id,
                    "direction": direction,
                    "entry": entry,
                    "strategy_entry": decision.entry,
                    "stop": decision.stop,
                    "tp1": decision.tp1,
                    "tp2": decision.tp2,
                    "tp3": decision.tp3,
                    "volume": _volume(decision),
                    "remaining": _volume(decision),
                    "opened_at": candle.time.isoformat(),
                    "opened_index": decision.bar_index,
                    "status": "open",
                    "exits": [],
                    "strategy_version": config.version,
                    "regime": decision.regime.get("regime"),
                    "session": decision.session.get("active"),
                    "explanation": decision.explanation,
                    "data_status": decision.data_status,
                    "simulated": True,
                    "entry_bar_protected_only": True,
                }
        mark = 0.0
        if position is not None and point is not None:
            mark = _open_pnl(position, candle.close, point)
        equity = balance + mark
        curve.append({"time": candle.time.isoformat(), "balance": balance, "equity": equity})

    if position is not None:
        position["status"] = "open"
        position["pnl"] = None
        trades.append(position)
    report = BacktestReport(
        decisions=session.decisions,
        trades=trades,
        equity_curve=curve,
        warnings=warnings,
        assumptions=assumptions,
    )
    report.metrics = metrics(report, starting_balance)
    return report


def _entry_cancelled(candle: Candle, decision: Decision) -> bool:
    assert decision.stop is not None
    if decision.action == "BUY":
        return candle.open <= decision.stop or candle.low <= decision.stop
    return candle.open >= decision.stop or candle.high >= decision.stop


def _manage(position: dict, candle: Candle, config: StrategyConfig, state: dict, slippage: float) -> None:
    if position["opened_at"] == candle.time.isoformat():
        return
    direction = position["direction"]
    stop = position["stop"]
    targets = [price for price in (position["tp1"], position["tp2"], position["tp3"]) if price is not None]
    if direction == "buy":
        gap_stop = candle.open <= stop
        hit_stop = candle.low <= stop
        hit_targets = [price for price in targets if candle.high >= price]
    else:
        gap_stop = candle.open >= stop
        hit_stop = candle.high >= stop
        hit_targets = [price for price in targets if candle.low <= price]
    if gap_stop or (hit_stop and hit_targets) or hit_stop:
        fill = candle.open if gap_stop and ((direction == "buy" and candle.open < stop) or (direction == "sell" and candle.open > stop)) else stop
        if direction == "buy":
            fill -= slippage
        else:
            fill += slippage
        _close_remaining(position, fill, candle.time, "stop" if not gap_stop else "stop_gap")
        return
    portions = config.partials
    for offset, price in enumerate(hit_targets):
        portion = portions[offset] if offset < len(portions) else 0.0
        _partial(position, price, portion, candle.time, f"tp{offset + 1}")
        if config.move_stop_to_breakeven_after_tp1 and offset == 0:
            position["stop"] = position["strategy_entry"]
    if position["remaining"] <= 1e-9:
        position["status"] = "closed"
        position["closed_at"] = candle.time.isoformat()
        position["exit_reason"] = "targets"
    state["partial_cash"] = 0.0


def _partial(position: dict, price: float, portion: float, moment: datetime, reason: str) -> None:
    volume = min(position["remaining"], position["volume"] * portion)
    if volume <= 0:
        return
    position["remaining"] -= volume
    position["exits"].append({"price": price, "volume": volume, "time": moment.isoformat(), "reason": reason})
    if reason == "tp1":
        position["tp1"] = None
    elif reason == "tp2":
        position["tp2"] = None
    elif reason == "tp3":
        position["tp3"] = None


def _close_remaining(position: dict, price: float, moment: datetime, reason: str) -> None:
    position["exits"].append({"price": price, "volume": position["remaining"], "time": moment.isoformat(), "reason": reason})
    position["remaining"] = 0.0
    position["status"] = "closed"
    position["closed_at"] = moment.isoformat()
    position["exit_reason"] = reason
    position["exit"] = price


def _open_pnl(position: dict, price: float, point: float) -> float:
    realized = 0.0
    for exit_ in position["exits"]:
        realized += _leg_pnl(position["direction"], position["strategy_entry"], exit_["price"], exit_["volume"], point)
    floating_volume = position["remaining"]
    floating = _leg_pnl(position["direction"], position["entry"], price, floating_volume, point)
    return realized + floating


def _leg_pnl(direction: str, entry: float, exit_price: float, volume: float, point: float) -> float:
    sign = 1 if direction == "buy" else -1
    return sign * (exit_price - entry) * volume * point


def _cash(position: dict, point: float | None, commission_per_lot: float) -> float | None:
    if point is None:
        return None
    total = 0.0
    for exit_ in position["exits"]:
        total += _leg_pnl(position["direction"], position["entry"], exit_["price"], exit_["volume"], point)
    total -= commission_per_lot * position["volume"] * 2
    return total


def metrics(report: BacktestReport, starting_balance: float) -> dict:
    closed = [trade for trade in report.trades if trade["status"] == "closed" and trade.get("pnl") is not None]
    pnls = [trade["pnl"] for trade in closed]
    wins = [value for value in pnls if value > 0]
    losses = [value for value in pnls if value < 0]
    equity = [point["equity"] for point in report.equity_curve]
    peak = starting_balance
    max_dd = 0.0
    for value in equity:
        peak = max(peak, value)
        if peak:
            max_dd = max(max_dd, (peak - value) / peak)
    gross_profit = sum(wins)
    gross_loss = abs(sum(losses))
    net = sum(pnls)
    r_values = []
    for trade in closed:
        risk = abs(trade["strategy_entry"] - trade["stop"])
        if risk and trade.get("exit") is not None:
            move = trade["exit"] - trade["strategy_entry"]
            if trade["direction"] == "sell":
                move = -move
            r_values.append(move / risk)
    return {
        "total_trades": len(report.trades),
        "closed_trades": len(closed),
        "open_trades": len(report.trades) - len(closed),
        "winning_trades": len(wins),
        "losing_trades": len(losses),
        "win_rate": None if not closed else len(wins) / len(closed),
        "profit_factor": None if gross_loss == 0 else gross_profit / gross_loss,
        "net_profit": net,
        "gross_profit": gross_profit,
        "gross_loss": gross_loss,
        "average_win": None if not wins else sum(wins) / len(wins),
        "average_loss": None if not losses else sum(losses) / len(losses),
        "expectancy": None if not pnls else net / len(pnls),
        "max_drawdown_fraction": max_dd,
        "average_r": None if not r_values else sum(r_values) / len(r_values),
        "largest_loss": None if not losses else min(losses),
        "sharpe": None,
        "sortino": None,
        "ratio_note": "Sharpe and Sortino are omitted until a longer daily equity sample is available.",
        "starting_balance": starting_balance,
        "ending_balance": report.equity_curve[-1]["balance"] if report.equity_curve else starting_balance,
        "is_proof_of_future_profit": False,
    }
