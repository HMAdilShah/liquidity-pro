"""Load stored candles and run the shared strategy. No second strategy implementation."""

from __future__ import annotations

import uuid
from datetime import datetime, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.backtesting.engine import run_backtest
from app.backtesting.validation import sensitivity as sensitivity_check
from app.backtesting.validation import split_sample
from app.execution.guard import default_risk, sanitize_risk, validate_live_intent
from app.execution.machine import apply_operation, transition
from app.market_data.fixtures import find_gaps
from app.models import (
    Alert,
    AppSetting,
    AuditEvent,
    BacktestRun,
    CandleRow,
    Experiment,
    Instrument,
    JournalEntry,
    LiveOrder,
    PaperOrder,
    Promotion,
    SignalLog,
    StrategyVersion,
)
from app.paper.engine import PaperBook
from app.market_data.public_feed import FEEDS
from app.services.live_feed import TAPE
from app.strategy.engine.analyze import analyze
from app.strategy.liquidity.sessions import KARACHI, to_pkt
from app.strategy.types import Candle, InstrumentProfile, MarketContext, StrategyConfig

TIMEFRAME_SECONDS = {
    "M1": 60,
    "M5": 300,
    "M15": 900,
    "H1": 3600,
    "H4": 14400,
    "D1": 86400,
    "W1": 604800,
    "MN1": 2592000,
}


def instruments(db: Session) -> list[dict]:
    rows = db.scalars(select(Instrument).order_by(Instrument.asset_class, Instrument.id)).all()
    return [_instrument(row) for row in rows]


def _instrument(row: Instrument) -> dict:
    return {
        "id": row.id,
        "display_name": row.display_name,
        "asset_class": row.asset_class,
        "broker_symbol": row.broker_symbol,
        "data_source": row.data_source,
        "data_status": row.data_status,
        "execution_provider": row.execution_provider,
        "executable": row.executable,
        "availability": row.availability,
        "tick_size": row.tick_size,
        "contract_size": row.contract_size,
        "volume_min": row.volume_min,
        "volume_max": row.volume_max,
        "volume_step": row.volume_step,
        "point_digits": row.point_digits,
        "specs_status": row.specs_status,
        "quote_currency": row.quote_currency,
        "base_currency": row.base_currency,
        "trading_hours_note": row.trading_hours_note,
        "spread_note": row.spread_note,
        "verified_at": None if row.verified_at is None else row.verified_at.isoformat(),
        "notes": row.notes,
    }


def _profile(row: Instrument, timeframe: str) -> InstrumentProfile:
    return InstrumentProfile(
        instrument_id=row.id,
        symbol=row.broker_symbol or row.id,
        asset_class=row.asset_class,
        tick_size=row.tick_size or 0.01,
        price_decimals=row.point_digits or 2,
        contract_size=row.contract_size,
        volume_min=row.volume_min,
        volume_max=row.volume_max,
        volume_step=row.volume_step,
        specs_status=row.specs_status,
        quote_currency=row.quote_currency or "USD",
        account_currency="USD",
        timeframe=timeframe,
        point_digits=row.point_digits,
    )


def _candles(db: Session, instrument_id: str, timeframe: str, as_of: datetime | None = None) -> tuple[list[Candle], str, str]:
    query = select(CandleRow).where(CandleRow.instrument_id == instrument_id, CandleRow.timeframe == timeframe)
    if as_of is not None:
        query = query.where(CandleRow.open_time <= as_of)
    rows = list(db.scalars(query.order_by(CandleRow.open_time)).all())
    if not rows:
        return [], "unavailable", "unavailable"
    observed = [row for row in rows if row.source != "simulated_fixture"]
    if observed:
        source_name = observed[-1].source
        rows = [row for row in observed if row.source == source_name]
    candles = [
        Candle(
            time=row.open_time if row.open_time.tzinfo else row.open_time.replace(tzinfo=timezone.utc),
            open=row.open,
            high=row.high,
            low=row.low,
            close=row.close,
            volume=row.volume,
            bid=row.bid,
            ask=row.ask,
        )
        for row in rows
    ]
    return candles, rows[-1].data_status, rows[-1].source


def production_config(db: Session) -> StrategyConfig:
    row = db.scalar(select(StrategyVersion).where(StrategyVersion.environment == "production", StrategyVersion.approved.is_(True)))
    if row is None:
        return StrategyConfig()
    return StrategyConfig.from_dict(row.config)


def _context(timeframe: str, data_status: str, source: str, *, spread: float | None = None, stale: bool = False, news_risk: str = "unavailable", htf: str = "H4") -> MarketContext:
    return MarketContext(
        data_status=data_status,
        source=source,
        spread=spread,
        news_risk=news_risk,
        stale=stale,
        timeframe=timeframe,
        htf_timeframe=htf,
        htf_seconds=TIMEFRAME_SECONDS.get(htf, 14400),
        setup_seconds=TIMEFRAME_SECONDS.get(timeframe, 900),
        equity=100000,
        allow_research_assumptions=True,
    )


def _watch(db: Session, instrument_id: str, timeframe: str = "M15", as_of: datetime | None = None, overrides: dict | None = None, environment: str = "production") -> tuple[dict, list]:
    row = db.get(Instrument, instrument_id)
    if row is None:
        return {"action": "NO_TRADE", "rejection_reasons": [{"code": "INSTRUMENT", "message": "Instrument is not in the registry."}], "data_status": "unavailable", "instrument_id": instrument_id}, []
    candles, status, source = _candles(db, instrument_id, timeframe, as_of)
    htf_candles, _, _ = _candles(db, instrument_id, "H4", as_of)
    config = production_config(db)
    scope = "production"
    if overrides:
        if environment != "research":
            return {"action": "NO_TRADE", "rejection_reasons": [{"code": "RESEARCH", "message": "Parameter overrides are allowed only in research."}], "instrument_id": instrument_id}, candles
        config = StrategyConfig.from_dict({**config.to_dict(), **overrides, "version": config.version + "+research"})
        scope = "research"
    decision = analyze(
        candles,
        config=config,
        profile=_profile(row, timeframe),
        context=_context(timeframe, status, source),
        htf=htf_candles,
    )
    payload = decision.to_dict()
    payload["config_scope"] = scope
    payload["pkt"] = None if decision.data_timestamp is None else to_pkt(datetime.fromisoformat(decision.data_timestamp))
    payload["instrument"] = _instrument(row)
    if candles:
        payload["gaps"] = find_gaps(candles, TIMEFRAME_SECONDS.get(timeframe, 900))
    return payload, candles


def evaluate(db: Session, instrument_id: str, timeframe: str = "M15", as_of: datetime | None = None, overrides: dict | None = None, environment: str = "production") -> dict:
    payload, candles = _watch(db, instrument_id, timeframe, as_of, overrides, environment)
    if payload.get("strategy_version") is None:
        return payload
    db.add(
        SignalLog(
            id=str(uuid.uuid4()),
            instrument_id=instrument_id,
            timeframe=timeframe,
            candle_time=None if not candles else candles[-1].time,
            action=payload["action"],
            strategy_version=payload["strategy_version"],
            data_status=payload.get("data_status") or "unavailable",
            payload=payload,
        )
    )
    _maybe_alert(db, payload)
    db.commit()
    return payload


def _signal_worth_notice(payload: dict) -> bool:
    action = payload.get("action")
    if payload.get("strategy_version") is None:
        return False
    if action in {"BUY", "SELL"}:
        return True
    return action == "WAITING_FOR_CONFIRMATION" and payload.get("entry") is not None and payload.get("stop") is not None


def _remember_signal(db: Session, payload: dict) -> None:
    if not _signal_worth_notice(payload):
        return
    last = db.scalar(
        select(SignalLog)
        .where(SignalLog.instrument_id == payload.get("instrument_id"), SignalLog.timeframe == payload.get("timeframe"))
        .order_by(SignalLog.created_at.desc())
    )
    if last is not None and last.action == payload["action"] and (last.payload or {}).get("setup_id") == payload.get("setup_id"):
        return
    candle_time = None
    if payload.get("data_timestamp"):
        candle_time = datetime.fromisoformat(payload["data_timestamp"])
    db.add(
        SignalLog(
            id=str(uuid.uuid4()),
            instrument_id=payload.get("instrument_id") or "",
            timeframe=payload.get("timeframe") or "M15",
            candle_time=candle_time,
            action=payload["action"],
            strategy_version=payload["strategy_version"],
            data_status=payload.get("data_status") or "unavailable",
            payload=payload,
        )
    )
    _maybe_alert(db, payload)
    db.commit()


def _plan(payload: dict, fresh: bool) -> str:
    action = payload.get("action") or "NO_TRADE"
    if action == "BUY":
        text = "Manual buy. The entry, stop, and targets are drawn. Place the order yourself."
    elif action == "SELL":
        text = "Manual sell. The entry, stop, and targets are drawn. Place the order yourself."
    elif action == "WAITING_FOR_CONFIRMATION":
        text = "The plan is forming. Entry, SL, and targets are drawn. Wait for a buy or sell before you enter."
    else:
        reasons = payload.get("rejection_reasons") or []
        text = reasons[0].get("message") if reasons else "No trade. Nothing is drawn as an entry."
    if not fresh:
        return "The public price is not fresh, so this is not a live entry. " + text
    return text


def _manual_row(db: Session, instrument_id: str) -> dict:
    payload, _ = _watch(db, instrument_id, "M15")
    _remember_signal(db, payload)
    quote = TAPE.quotes.get(instrument_id) or {}
    fresh = quote.get("status") in {"live", "delayed"} and quote.get("price") is not None
    action = payload.get("action") or "NO_TRADE"
    plan = _plan(payload, fresh)
    return {
        "instrument_id": instrument_id,
        "display_name": (payload.get("instrument") or {}).get("display_name") or instrument_id,
        "action": action,
        "entry": payload.get("entry"),
        "stop": payload.get("stop"),
        "tp1": payload.get("tp1"),
        "rr1": payload.get("rr1"),
        "score": payload.get("score"),
        "data_status": payload.get("data_status"),
        "source": payload.get("source"),
        "data_timestamp": payload.get("data_timestamp"),
        "price": quote.get("price"),
        "quote_status": quote.get("status") or "unavailable",
        "vendor_symbol": quote.get("vendor_symbol") or (FEEDS.get(instrument_id) or {}).get("vendor_symbol"),
        "age_seconds": quote.get("age_seconds"),
        "note": quote.get("note") or (FEEDS.get(instrument_id) or {}).get("note"),
        "fresh": fresh,
        "tp2": payload.get("tp2"),
        "tp3": payload.get("tp3"),
        "plan": plan,
        "signal_label": _candle_label(payload.get("data_timestamp")),
        "orders_sent": False,
    }


def observer_board(db: Session) -> dict:
    rows = [_manual_row(db, instrument_id) for instrument_id in FEEDS]
    rows.sort(key=lambda item: ({"BUY": 0, "SELL": 1, "WAITING_FOR_CONFIRMATION": 2}.get(item["action"], 3), item["instrument_id"]))
    ready = [row for row in rows if row["action"] in {"BUY", "SELL"} and row["fresh"]]
    ready.sort(key=lambda item: item.get("score") or -1, reverse=True)
    follow = None if not ready else {**ready[0], "headline": f"Follow {ready[0]['action']} {ready[0]['instrument_id']}"}
    marked = [row for row in rows if row.get("entry") is not None and row.get("stop") is not None]
    marked.sort(
        key=lambda item: (
            {"BUY": 3, "SELL": 3, "WAITING_FOR_CONFIRMATION": 2}.get(item["action"], 0),
            1 if item.get("tp1") is not None else 0,
            1 if item.get("fresh") else 0,
            item.get("score") or -1,
        ),
        reverse=True,
    )
    drawn = None if not marked else {**marked[0], "headline": marked[0].get("headline") or f"{marked[0]['instrument_id']} plan"}
    if follow is not None:
        drawn = follow
    feed = TAPE.summary()
    return {
        "manual": True,
        "orders_sent": False,
        "title": "Live observer",
        "instruction": "You place every trade. This observer watches the public prices, runs the liquidity-sweep plan, and draws the signal. It never sends an order.",
        "feed_status": feed.get("status"),
        "feed_source": feed.get("source"),
        "qualified": len(ready),
        "follow": follow,
        "drawn": drawn,
        "ready": ready,
        "rows": rows,
    }


def observer_chart(db: Session, instrument_id: str, timeframe: str = "M15") -> dict:
    if instrument_id not in FEEDS:
        raise KeyError(instrument_id)
    payload, candles = _watch(db, instrument_id, timeframe)
    _remember_signal(db, payload)
    quote = dict(TAPE.quotes.get(instrument_id) or {})
    quote.pop("bars", None)
    fresh = quote.get("status") in {"live", "delayed"} and quote.get("price") is not None
    shown = candles[-96:]
    decision = dict(payload)
    if shown:
        start = shown[0].time
        visible = []
        sweeps = 0
        for marker in reversed(payload.get("markers") or []):
            try:
                stamp = datetime.fromisoformat(marker["time"])
            except (TypeError, ValueError):
                continue
            if stamp.tzinfo is None:
                stamp = stamp.replace(tzinfo=timezone.utc)
            window_start = start if start.tzinfo is not None else start.replace(tzinfo=timezone.utc)
            if stamp < window_start:
                continue
            if marker.get("kind") == "SWEEP":
                sweeps += 1
                if sweeps > 3:
                    continue
            visible.append(marker)
        visible.reverse()
        decision["markers"] = visible
    return {
        "manual": True,
        "orders_sent": False,
        "instrument_id": instrument_id,
        "timeframe": timeframe,
        "data_status": payload.get("data_status"),
        "source": payload.get("source"),
        "instruction": _plan(payload, fresh),
        "quote": quote or None,
        "candles": [
            {"time": candle.time.isoformat(), "open": candle.open, "high": candle.high, "low": candle.low, "close": candle.close, "volume": candle.volume}
            for candle in shown
        ],
        "decision": decision,
    }


def chart(db: Session, instrument_id: str, timeframe: str = "M15") -> dict:
    decision = evaluate(db, instrument_id, timeframe)
    candles, status, source = _candles(db, instrument_id, timeframe)
    return {
        "instrument_id": instrument_id,
        "timeframe": timeframe,
        "data_status": status,
        "source": source,
        "candles": [
            {
                "time": candle.time.isoformat(),
                "open": candle.open,
                "high": candle.high,
                "low": candle.low,
                "close": candle.close,
                "volume": candle.volume,
            }
            for candle in candles
        ],
        "decision": decision,
    }


def scanner(db: Session) -> dict:
    rows = []
    for instrument in db.scalars(select(Instrument).order_by(Instrument.id)).all():
        candles, status, _ = _candles(db, instrument.id, "M15")
        if not candles:
            rows.append({
                "instrument_id": instrument.id,
                "display_name": instrument.display_name,
                "asset_class": instrument.asset_class,
                "action": "NO_TRADE",
                "data_status": "unavailable",
                "qualified": False,
                "score": None,
                "reason": "No market data is stored for this instrument.",
            })
            continue
        decision = evaluate(db, instrument.id, "M15")
        rows.append(
            {
                "instrument_id": instrument.id,
                "display_name": instrument.display_name,
                "asset_class": instrument.asset_class,
                "action": decision["action"],
                "data_status": decision["data_status"],
                "qualified": decision["action"] in {"BUY", "SELL"},
                "score": decision.get("score"),
                "entry": decision.get("entry"),
                "stop": decision.get("stop"),
                "tp1": decision.get("tp1"),
                "rr1": decision.get("rr1"),
                "regime": (decision.get("regime") or {}).get("regime"),
                "reason": (decision.get("rejection_reasons") or [{}])[0].get("message") if decision["action"] == "NO_TRADE" else (decision.get("missing_confirmations") or [None])[0],
                "executable": instrument.executable,
            }
        )
    rows.sort(key=lambda item: (item["qualified"], item["score"] or -1), reverse=True)
    return {"results": rows, "qualified": sum(1 for item in rows if item["qualified"]), "note": "Unqualified rows are not ranked as trades."}


def run_research_backtest(db: Session, instrument_id: str, timeframe: str = "M15", spread: float = 0.2, slippage: float = 0.02) -> dict:
    row = db.get(Instrument, instrument_id)
    if row is None:
        raise KeyError(instrument_id)
    candles, status, source = _candles(db, instrument_id, timeframe)
    htf, _, _ = _candles(db, instrument_id, "H4")
    config = production_config(db)
    context = _context(timeframe, status, source, spread=spread)
    report = run_backtest(
        candles,
        config=config,
        profile=_profile(row, timeframe),
        context=context,
        htf=htf,
        spread=spread,
        slippage=slippage,
    )
    stored = BacktestRun(
        id=str(uuid.uuid4()),
        instrument_id=instrument_id,
        timeframe=timeframe,
        strategy_version=config.version,
        environment="research",
        metrics=_jsonable(report.metrics),
        trades=_jsonable(report.trades),
        warnings=report.warnings,
        assumptions=report.assumptions,
        data_status=status,
    )
    db.add(stored)
    db.commit()
    return {"id": stored.id, "metrics": stored.metrics, "trades": stored.trades, "warnings": stored.warnings, "assumptions": stored.assumptions, "data_status": status}


def research_sensitivity(db: Session, instrument_id: str, parameter: str, values: list[float], timeframe: str = "M15") -> dict:
    row = db.get(Instrument, instrument_id)
    if row is None:
        raise KeyError(instrument_id)
    candles, status, source = _candles(db, instrument_id, timeframe)
    htf, _, _ = _candles(db, instrument_id, "H4")
    config = production_config(db)
    context = _context(timeframe, status, source)
    result = sensitivity_check(candles, config=config, profile=_profile(row, timeframe), context=context, htf=htf, parameter=parameter, values=values)
    result["data_status"] = status
    result["production_changed"] = False
    split = split_sample(candles, config=config, profile=_profile(row, timeframe), context=context, htf=htf, in_sample_bars=max(1, len(candles) // 2))
    result["sample_split"] = split
    return result


def replay(db: Session, instrument_id: str, as_of: datetime | None, timeframe: str = "M15", version: str | None = None) -> dict:
    if as_of is None:
        candles, _, _ = _candles(db, instrument_id, timeframe)
        as_of = datetime.now(timezone.utc) if not candles else candles[-1].time
    decision = evaluate(db, instrument_id, timeframe, as_of=as_of)
    decision["replay"] = {
        "as_of": as_of.isoformat(),
        "pkt": to_pkt(as_of),
        "strategy_version": version or decision.get("strategy_version"),
        "lookahead": False,
        "note": "Only candles whose open time is at or before the requested moment were used. A higher-timeframe candle is used only after it has closed.",
    }
    db.add(AuditEvent(category="replay", message=f"Replayed {instrument_id} at {as_of.isoformat()}", payload={"action": decision.get("action")}))
    db.commit()
    return decision


def paper_cycle(db: Session, instrument_id: str) -> dict:
    row = db.get(Instrument, instrument_id)
    if row is None:
        raise KeyError(instrument_id)
    candles, status, source = _candles(db, instrument_id, "M15")
    htf, _, _ = _candles(db, instrument_id, "H4")
    config = production_config(db)
    context = _context("M15", "simulated", source, spread=0.2)
    book = PaperBook(balance=100000, profile=_profile(row, "M15"), config=config, context=context)
    book.replay(candles, htf=htf)
    for trade in book.trades:
        db.add(
            PaperOrder(
                id=str(uuid.uuid4()),
                instrument_id=instrument_id,
                side=trade["direction"],
                order_type="limit",
                volume=trade["volume"],
                price=trade["strategy_entry"],
                stop=trade["stop"],
                take_profit=trade.get("tp1"),
                status=trade["status"],
                payload={**trade, "broker_submitted": False, "label": "simulated"},
            )
        )
        db.add(
            JournalEntry(
                id=str(uuid.uuid4()),
                source="paper",
                instrument_id=instrument_id,
                direction=trade["direction"],
                entry=trade["strategy_entry"],
                stop=trade["stop"],
                take_profit=trade.get("tp1"),
                exit_price=trade.get("exit"),
                volume=trade["volume"],
                pnl=trade.get("pnl"),
                strategy_version=config.version,
                regime=trade.get("regime"),
                notes="Paper fill. No broker order was sent.",
                execution_type="paper",
                payload={"data_status": status, "broker_submitted": False},
            )
        )
    db.add(AuditEvent(category="paper", message="Paper cycle completed without a broker call", payload={"trades": len(book.trades)}))
    db.commit()
    return {"trades": book.trades, "metrics": book.report.metrics if book.report else {}, "broker_submitted": False, "data_status": status}


def manual_live_order(db: Session, intent: dict, runtime: dict, broker=None) -> dict:
    instrument = db.get(Instrument, intent.get("instrument_id"))
    instrument_payload = _instrument(instrument) if instrument else {"executable": False, "availability": "unverified", "specs_status": "unverified"}
    risk = _risk(db)
    problems = validate_live_intent({**intent, "automated": False, "strategy_approved": True}, runtime, instrument_payload, risk)
    state = "CREATED"
    state = transition(state, "VALIDATING")
    order_id = str(uuid.uuid4())
    key = intent.get("idempotency_key") or f"lp-{uuid.uuid4()}"
    if problems:
        state = transition(state, "REJECTED")
        record = _save_live(db, order_id, intent, state, key, problems)
        return record
    state = transition(state, "APPROVED")
    if broker is None:
        state = transition(state, "REJECTED")
        record = _save_live(db, order_id, intent, state, key, ["Broker is not connected. The order was not submitted."])
        return record
    state = transition(state, "SUBMITTED")
    try:
        ack = broker.place_limit(
            {
                "instrument": instrument.broker_symbol or instrument.id,
                "side": intent["side"],
                "type": "limit",
                "volume": str(intent["volume"]),
                "price": str(intent["price"]),
            },
            key,
        )
    except Exception as exc:  # noqa: BLE001 - the failure is stored, not hidden
        state = transition("SUBMITTED", "UNKNOWN")
        record = _save_live(db, order_id, intent, state, key, [f"Submission uncertainty: {exc}. The order was not sent again."])
        return record
    operation = (ack or {}).get("status")
    mapped = apply_operation(operation if operation != "accepted" else "pending", False, False)
    if mapped == "SUBMITTED":
        final = "SUBMITTED"
    else:
        final = transition("SUBMITTED", mapped) if mapped != "SUBMITTED" else "SUBMITTED"
    record = _save_live(db, order_id, intent, final, key, [], operation_id=(ack or {}).get("operation_id"), acknowledgement=ack)
    record["filled"] = False
    record["note"] = "Broker acknowledgement is not a fill."
    return record


def _save_live(db: Session, order_id: str, intent: dict, state: str, key: str, problems: list[str], operation_id: str | None = None, acknowledgement: dict | None = None) -> dict:
    payload = {"problems": problems, "intent": intent, "acknowledgement": acknowledgement, "filled": False}
    db.add(
        LiveOrder(
            id=order_id,
            instrument_id=intent.get("instrument_id") or "unknown",
            side=intent.get("side") or "buy",
            order_type=intent.get("order_type") or "limit",
            volume=float(intent.get("volume") or 0),
            price=intent.get("price"),
            stop=intent.get("stop"),
            take_profit=intent.get("take_profit"),
            state=state,
            idempotency_key=key,
            broker_operation_id=operation_id,
            automated=bool(intent.get("automated")),
            payload=payload,
        )
    )
    db.add(AuditEvent(category="execution", message=f"Live order {state}", payload=payload))
    db.commit()
    return {"id": order_id, "state": state, "problems": problems, "idempotency_key": key, "filled": False}


def _risk(db: Session) -> dict:
    row = db.get(AppSetting, "risk")
    return default_risk() if row is None else row.value


def update_risk(db: Session, payload: dict) -> dict:
    current = _risk(db)
    cleaned = sanitize_risk(payload, current)
    row = db.get(AppSetting, "risk")
    if row is None:
        db.add(AppSetting(key="risk", value=cleaned))
    else:
        row.value = cleaned
    db.commit()
    return cleaned


def set_kill(db: Session, enabled: bool) -> dict:
    row = db.get(AppSetting, "kill_switch")
    value = {"enabled": enabled}
    if row is None:
        db.add(AppSetting(key="kill_switch", value=value))
    else:
        row.value = value
    db.add(AuditEvent(category="risk", message="Kill switch updated", payload=value))
    db.commit()
    return value


def create_experiment(db: Session, name: str, overrides: dict) -> dict:
    base = production_config(db)
    config = StrategyConfig.from_dict({**base.to_dict(), **overrides})
    config.version = base.version
    item = Experiment(id=str(uuid.uuid4()), name=name, base_version=base.version, config=config.to_dict(), status="research")
    db.add(item)
    db.commit()
    return {"id": item.id, "name": item.name, "status": item.status, "config": item.config, "promoted": False}


def promote(db: Session, experiment_id: str, approve: bool, notes: str) -> dict:
    item = db.get(Experiment, experiment_id)
    if item is None:
        raise KeyError(experiment_id)
    if not approve:
        return {"promoted": False, "message": "Promotion requires explicit approval. Production was not changed."}
    version = f"{item.base_version}+{item.id[:8]}"
    db.add(StrategyVersion(version=version, environment="production", config=item.config, approved=True, notes=notes or item.name))
    previous = db.scalar(select(StrategyVersion).where(StrategyVersion.version == item.base_version))
    if previous is not None:
        previous.environment = "retired"
    item.status = "promoted"
    db.add(Promotion(id=str(uuid.uuid4()), from_version=item.base_version, to_version=version, action="promote", notes=notes))
    db.commit()
    return {"promoted": True, "version": version}


def rollback(db: Session, version: str) -> dict:
    target = db.get(StrategyVersion, version)
    if target is None or not target.approved:
        raise KeyError(version)
    current = db.scalar(select(StrategyVersion).where(StrategyVersion.environment == "production"))
    if current is not None and current.version != version:
        current.environment = "retired"
    target.environment = "production"
    db.add(Promotion(id=str(uuid.uuid4()), from_version=None if current is None else current.version, to_version=version, action="rollback", notes="Explicit rollback"))
    db.commit()
    return {"version": version, "environment": "production"}


def dashboard(db: Session, runtime: dict) -> dict:
    board = observer_board(db)
    risk = _risk(db)
    kill = db.get(AppSetting, "kill_switch")
    upcoming = {
        "status": "unavailable",
        "reason": "No macroeconomic feed is configured. Values are not estimated.",
        "source": None,
    }
    return {
        "broker": {"connected": False, "provider": "exness", "reason": "Credentials are not configured." if not runtime.get("exness_configured") else "Not connected in this process."},
        "data_feed": TAPE.summary() if TAPE.quotes else {
            "status": "simulated",
            "source": "simulated_fixture",
            "live": False,
            "broker": "not_exness",
            "note": TAPE.error or "A public price feed is used for paper trading when it is reachable. Until then the chart stays on the labeled simulated fixture.",
        },
        "account": {"balance": None, "equity": None, "reason": "No broker snapshot is available."},
        "open_positions": [],
        "daily_pnl": None,
        "risk": risk,
        "kill_switch": False if kill is None else bool(kill.value.get("enabled")),
        "automated_execution": bool(runtime.get("automated_execution")),
        "orders_sent": False,
        "qualified": board["qualified"],
        "follow": board["follow"],
        "drawn": board["drawn"],
        "ready": board["ready"],
        "instruction": board["instruction"],
        "macro": upcoming,
        "positioning": {"status": "unavailable", "reason": "CFTC COT and related positioning feeds are not configured.", "realtime": False},
        "order_book": {"status": "unavailable", "reason": "No order-book feed is connected."},
        "system": {"ok": True, "automated_execution_default": False},
    }


def _candle_label(stamp) -> str | None:
    if not stamp:
        return None
    moment = datetime.fromisoformat(stamp) if isinstance(stamp, str) else stamp
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return _pkt_label(moment)


def _pkt_label(moment: datetime) -> str:
    local = moment.astimezone(KARACHI)
    hour = local.hour % 12 or 12
    suffix = "AM" if local.hour < 12 else "PM"
    return f"{local.day} {local.strftime('%b')}, {hour}:{local.minute:02d} {suffix} PKT"


def _maybe_alert(db: Session, decision: dict) -> None:
    if not _signal_worth_notice(decision):
        return
    key = f"{decision.get('instrument_id')}:{decision.get('setup_id')}:{decision.get('action')}"
    existing = db.scalar(select(Alert).where(Alert.dedupe_key == key))
    if existing is not None:
        return
    appeared = datetime.now(timezone.utc)
    signal_at = None
    if decision.get("data_timestamp"):
        signal_at = datetime.fromisoformat(decision["data_timestamp"])
        if signal_at.tzinfo is None:
            signal_at = signal_at.replace(tzinfo=timezone.utc)
    action = decision.get("action") or "NO_TRADE"
    name = "BUY" if action == "BUY" else "SELL" if action == "SELL" else "Plan"
    instrument = decision.get("instrument_id") or "instrument"
    appeared_label = _pkt_label(appeared)
    signal_label = None if signal_at is None else _pkt_label(signal_at)
    levels = f"Entry {decision.get('entry')}  SL {decision.get('stop')}  TP1 {decision.get('tp1')}  TP2 {decision.get('tp2')}  TP3 {decision.get('tp3')}"
    when = appeared_label if signal_label is None else f"{appeared_label} (candle {signal_label})"
    db.add(
        Alert(
            id=str(uuid.uuid4()),
            alert_type=f"signal_{action.lower()}",
            instrument_id=decision.get("instrument_id"),
            message=f"{name} {instrument} appeared at {when}. {levels}. This is not an order.",
            dedupe_key=key,
            payload={
                "data_status": decision.get("data_status"),
                "score": decision.get("score"),
                "action": action,
                "entry": decision.get("entry"),
                "stop": decision.get("stop"),
                "tp1": decision.get("tp1"),
                "tp2": decision.get("tp2"),
                "tp3": decision.get("tp3"),
                "appeared_at": appeared.isoformat(),
                "appeared_pkt": to_pkt(appeared),
                "appeared_label": appeared_label,
                "signal_pkt": None if signal_at is None else to_pkt(signal_at),
                "signal_label": signal_label,
            },
        )
    )


def _jsonable(value):
    if isinstance(value, dict):
        return {key: _jsonable(item) for key, item in value.items()}
    if isinstance(value, list):
        return [_jsonable(item) for item in value]
    if isinstance(value, datetime):
        return value.isoformat()
    return value
