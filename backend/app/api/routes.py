"""REST surface. Responses keep data status on every market payload."""

from __future__ import annotations

import json
import subprocess
import uuid
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Request, WebSocket
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.brokers.exness.client import ExnessClient
from app.core.secrets import broker_settings, credential_status, update_saved_credentials
from app.core.viewer import require_viewer, viewer_from_headers
from app.services.live_feed import TAPE, paper_at_market
from app.database.session import get_factory
from app.models import Alert, AuditEvent, BacktestRun, Experiment, JournalEntry, Promotion, StrategyVersion
from app.services.workstation import (
    chart,
    create_experiment,
    dashboard,
    evaluate,
    instruments,
    manual_live_order,
    observer_board,
    observer_chart,
    paper_cycle,
    production_config,
    promote,
    replay,
    research_sensitivity,
    rollback,
    run_research_backtest,
    scanner,
    set_kill,
    update_risk,
    _risk,
)

public_router = APIRouter()
router = APIRouter(dependencies=[Depends(require_viewer)])


def get_db():
    factory = get_factory()
    db = factory()
    try:
        yield db
    finally:
        db.close()


class EvaluateBody(BaseModel):
    instrument_id: str
    timeframe: str = "M15"
    as_of: datetime | None = None
    environment: str = "production"
    overrides: dict | None = None


class BacktestBody(BaseModel):
    instrument_id: str
    timeframe: str = "M15"
    spread: float = 0.2
    slippage: float = 0.02
    style: str = "liquidity"
    trail: bool = True


class ReplayBody(BaseModel):
    instrument_id: str
    as_of: datetime | None = None
    timeframe: str = "M15"
    strategy_version: str | None = None


class ExperimentBody(BaseModel):
    name: str
    overrides: dict = Field(default_factory=dict)


class PromoteBody(BaseModel):
    experiment_id: str
    approve: bool = False
    notes: str = ""


class RollbackBody(BaseModel):
    version: str


class JournalBody(BaseModel):
    instrument_id: str
    direction: str
    notes: str = ""
    entry: float | None = None
    stop: float | None = None
    take_profit: float | None = None


class LiveBody(BaseModel):
    instrument_id: str
    side: str
    volume: float
    price: float
    stop: float | None = None
    take_profit: float | None = None
    data_status: str = "simulated"
    stale: bool = False
    spread: float | None = None
    equity: float | None = None
    daily_pnl: float = 0
    risk_fraction: float = 0.005
    open_positions: int = 0
    duplicate: bool = False
    idempotency_key: str | None = None


class PaperMarketBody(BaseModel):
    instrument_id: str
    side: str
    volume: float = 0.01


class ExnessSettingsBody(BaseModel):
    api_key: str | None = None
    account_id: str | None = None
    gateway_url: str | None = None
    private_key: str | None = None
    clear: bool = False


class RiskBody(BaseModel):
    risk_fraction: float | None = None
    max_risk_fraction: float | None = None
    daily_loss_fraction: float | None = None
    max_open_positions: int | None = None
    max_correlated_positions: int | None = None
    max_spread: float | None = None


def _runtime(request: Request, db: Session) -> dict:
    from app.models import AppSetting

    state = request.app.state.runtime
    switch = db.get(AppSetting, "kill_switch")
    state.kill_switch = False if switch is None else bool(switch.value.get("enabled"))
    return {
        "automated_execution": bool(state.automated_execution),
        "exness_configured": broker_settings().exness_configured,
        "kill_switch": state.kill_switch,
    }


@router.get("/quotes")
def get_quotes() -> dict:
    return TAPE.summary()


@router.post("/paper/market")
def post_paper_market(body: PaperMarketBody, db: Session = Depends(get_db)) -> dict:
    return paper_at_market(db, body.instrument_id, body.side, body.volume)


@public_router.get("/health")
def health(request: Request) -> dict:
    flag = bool(getattr(request.app.state, "runtime", None) and request.app.state.runtime.automated_execution)
    return {
        "status": "ok",
        "service": "liquiditypro",
        "automated_execution": flag,
        "time": datetime.now(timezone.utc).isoformat(),
    }


@router.get("/dashboard")
def get_dashboard(request: Request, db: Session = Depends(get_db)) -> dict:
    return dashboard(db, _runtime(request, db))


@router.get("/instruments")
def get_instruments(db: Session = Depends(get_db)) -> dict:
    return {"instruments": instruments(db)}


@router.get("/settings/exness")
def get_exness_settings() -> dict:
    return credential_status()


@router.put("/settings/exness")
def put_exness_settings(body: ExnessSettingsBody, db: Session = Depends(get_db)) -> dict:
    try:
        status = update_saved_credentials(body.model_dump(), clear=body.clear)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    db.add(AuditEvent(category="broker", message="Exness credential status updated", payload={"configured": status["configured"], "present": status["present"]}))
    db.commit()
    return status


@router.post("/broker/discover")
def discover(db: Session = Depends(get_db)) -> dict:
    client = ExnessClient(broker_settings())
    info = client.capabilities()
    db.add(AuditEvent(category="broker", message="Discovery requested", payload=info))
    db.commit()
    if not info["configured"]:
        return {"connected": False, "discovered": False, **info}
    try:
        access = client.discover_access_point()
        listed = client.list_instruments()
    except Exception as exc:  # noqa: BLE001
        return {"connected": False, "discovered": False, "error": str(exc), **info}
    names = set(listed["instruments"])
    from app.models import Instrument

    for row in db.scalars(select(Instrument)).all():
        if row.id in names or (row.broker_symbol and row.broker_symbol in names):
            row.executable = True
            row.availability = "broker_verified"
            row.execution_provider = "exness"
            row.broker_symbol = row.broker_symbol or row.id
            row.verified_at = datetime.now(timezone.utc)
            row.data_source = "exness"
        else:
            row.executable = False
            if row.availability != "broker_verified":
                row.availability = "unverified"
    db.commit()
    return {"connected": True, "discovered": True, "access_point": access["access_point"], "instruments": sorted(names), **info}


def _js_desk(path: str, method: str = "GET", payload: dict | None = None) -> dict:
    raw = "" if payload is None else json.dumps(payload)
    script = """
import { handle } from "/agent/repos/tmp-7f6edce67cb3f3f8/site/lib/observer.js";
const [href, method, body] = process.argv.slice(1);
const res = await handle(new Request(href, { method, headers: { "content-type": "application/json" }, body: method === "GET" ? undefined : body }));
process.stdout.write(await res.text());
"""
    try:
        completed = subprocess.run(
            ["node", "--input-type=module", "-e", script, f"https://app.local{path}", method, raw],
            capture_output=True,
            text=True,
            timeout=40,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise HTTPException(status_code=502, detail="The public prices could not be read.") from exc
    if completed.returncode != 0 or not completed.stdout.strip():
        raise HTTPException(status_code=502, detail="The public prices could not be read.")
    return json.loads(completed.stdout)


@router.get("/observer")
def get_observer(style: str = "liquidity", trail: str = "1", db: Session = Depends(get_db)) -> dict:
    if style == "all":
        return _js_desk(f"/api/observer?style=all&trail={trail}")
    if style in {"price", "swing", "position"}:
        return _js_desk(f"/api/observer?style={style}&trail={trail}")
    return observer_board(db)


@router.get("/observer/{instrument_id}")
def get_observer_chart(instrument_id: str, timeframe: str = "M15", style: str = "liquidity", trail: str = "1", db: Session = Depends(get_db)) -> dict:
    if style in {"price", "swing", "position"}:
        safe_timeframe = "D1" if style == "position" else (timeframe if timeframe in {"M15", "H1", "H4"} else "M15")
        return _js_desk(f"/api/observer/{instrument_id}?timeframe={safe_timeframe}&style={style}&trail={trail}")
    try:
        return observer_chart(db, instrument_id, timeframe)
    except KeyError:
        raise HTTPException(status_code=404, detail="That symbol is not on the live observer.") from None


@router.get("/charts/{instrument_id}")
def get_chart(instrument_id: str, timeframe: str = "M15", db: Session = Depends(get_db)) -> dict:
    return chart(db, instrument_id, timeframe)


@router.post("/strategy/evaluate")
def post_evaluate(body: EvaluateBody, db: Session = Depends(get_db)) -> dict:
    return evaluate(db, body.instrument_id, body.timeframe, body.as_of, body.overrides, body.environment)


@router.get("/scanner")
def get_scanner(db: Session = Depends(get_db)) -> dict:
    return scanner(db)


@router.post("/backtests")
def post_backtest(body: BacktestBody, db: Session = Depends(get_db)) -> dict:
    if body.style in {"price", "swing", "position"}:
        return _js_desk("/api/backtests", "POST", {"instrument_id": body.instrument_id, "timeframe": "D1" if body.style == "position" else body.timeframe, "spread": 0, "slippage": 0, "trail": body.trail, "style": body.style})
    try:
        return run_research_backtest(db, body.instrument_id, body.timeframe, body.spread, body.slippage)
    except KeyError:
        raise HTTPException(status_code=404, detail="Instrument not found") from None


@router.get("/backtests/{run_id}")
def get_backtest(run_id: str, db: Session = Depends(get_db)) -> dict:
    row = db.get(BacktestRun, run_id)
    if row is None:
        raise HTTPException(status_code=404, detail="Backtest not found")
    return {"id": row.id, "metrics": row.metrics, "trades": row.trades, "warnings": row.warnings, "assumptions": row.assumptions, "data_status": row.data_status, "environment": row.environment}


@router.post("/replay")
def post_replay(body: ReplayBody, db: Session = Depends(get_db)) -> dict:
    moment = body.as_of
    if moment is not None and moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return replay(db, body.instrument_id, moment, body.timeframe, body.strategy_version)


@router.post("/paper/{instrument_id}")
def post_paper(instrument_id: str, db: Session = Depends(get_db)) -> dict:
    try:
        return paper_cycle(db, instrument_id)
    except KeyError:
        raise HTTPException(status_code=404, detail="Instrument not found") from None


@router.post("/execution/arm")
def post_arm(request: Request) -> dict:
    request.app.state.runtime.automated_execution = True
    return {
        "automated_execution": True,
        "persisted": False,
        "message": "Automated execution is on only in this process. It returns to off after a restart.",
    }


@router.post("/execution/disarm")
def post_disarm(request: Request) -> dict:
    request.app.state.runtime.automated_execution = False
    return {"automated_execution": False, "persisted": False}


@router.post("/execution/orders")
def post_order(body: LiveBody, request: Request, db: Session = Depends(get_db)) -> dict:
    return manual_live_order(db, body.model_dump(), _runtime(request, db), broker=None)


@router.get("/execution/orders")
def get_orders(db: Session = Depends(get_db)) -> dict:
    from app.models import LiveOrder

    rows = db.scalars(select(LiveOrder).order_by(LiveOrder.created_at.desc())).all()
    return {
        "automated_execution": False,
        "orders": [
            {"id": row.id, "state": row.state, "instrument_id": row.instrument_id, "filled": False, "payload": row.payload}
            for row in rows
        ],
    }


@router.get("/risk")
def get_risk(db: Session = Depends(get_db)) -> dict:
    from app.models import AppSetting

    switch = db.get(AppSetting, "kill_switch")
    return {"risk": _risk(db), "kill_switch": False if switch is None else bool(switch.value.get("enabled")), "automated_execution": False}


@router.put("/risk")
def put_risk(body: RiskBody, db: Session = Depends(get_db)) -> dict:
    try:
        return update_risk(db, {key: value for key, value in body.model_dump().items() if value is not None})
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


@router.post("/risk/kill-switch")
def post_kill(enabled: bool, db: Session = Depends(get_db)) -> dict:
    return set_kill(db, enabled)


@router.get("/strategy")
def get_strategy(db: Session = Depends(get_db)) -> dict:
    config = production_config(db)
    versions = db.scalars(select(StrategyVersion).order_by(StrategyVersion.created_at.desc())).all()
    return {
        "production": config.to_dict(),
        "versions": [{"version": row.version, "environment": row.environment, "approved": row.approved, "notes": row.notes} for row in versions],
        "automated_execution": False,
    }


@router.post("/research/experiments")
def post_experiment(body: ExperimentBody, db: Session = Depends(get_db)) -> dict:
    return create_experiment(db, body.name, body.overrides)


@router.get("/research/experiments")
def get_experiments(db: Session = Depends(get_db)) -> dict:
    rows = db.scalars(select(Experiment).order_by(Experiment.created_at.desc())).all()
    return {"experiments": [{"id": row.id, "name": row.name, "status": row.status, "config": row.config} for row in rows]}


@router.post("/research/promote")
def post_promote(body: PromoteBody, db: Session = Depends(get_db)) -> dict:
    try:
        return promote(db, body.experiment_id, body.approve, body.notes)
    except KeyError:
        raise HTTPException(status_code=404, detail="Experiment not found") from None


@router.post("/research/rollback")
def post_rollback(body: RollbackBody, db: Session = Depends(get_db)) -> dict:
    try:
        return rollback(db, body.version)
    except KeyError:
        raise HTTPException(status_code=404, detail="Approved version not found") from None


class SensitivityBody(BaseModel):
    instrument_id: str
    parameter: str = "min_rr"
    values: list[float] = Field(default_factory=lambda: [1.2, 1.5, 2.0])
    timeframe: str = "M15"


@router.post("/research/sensitivity")
def post_sensitivity(body: SensitivityBody, db: Session = Depends(get_db)) -> dict:
    try:
        return research_sensitivity(db, body.instrument_id, body.parameter, body.values, body.timeframe)
    except KeyError:
        raise HTTPException(status_code=404, detail="Instrument not found") from None


@router.get("/research/promotions")
def get_promotions(db: Session = Depends(get_db)) -> dict:
    rows = db.scalars(select(Promotion).order_by(Promotion.created_at.desc())).all()
    return {"promotions": [{"id": row.id, "action": row.action, "from_version": row.from_version, "to_version": row.to_version, "notes": row.notes} for row in rows]}


@router.get("/journal")
def get_journal(db: Session = Depends(get_db), source: str | None = None) -> dict:
    query = select(JournalEntry).order_by(JournalEntry.created_at.desc())
    if source:
        query = query.where(JournalEntry.source == source)
    rows = db.scalars(query).all()
    return {
        "entries": [
            {
                "id": row.id,
                "source": row.source,
                "instrument_id": row.instrument_id,
                "direction": row.direction,
                "entry": row.entry,
                "stop": row.stop,
                "pnl": row.pnl,
                "notes": row.notes,
                "execution_type": row.execution_type,
                "strategy_version": row.strategy_version,
                "regime": row.regime,
            }
            for row in rows
        ],
        "separation": "Paper and live journal rows are stored apart from backtest runs.",
    }


@router.post("/journal")
def post_journal(body: JournalBody, db: Session = Depends(get_db)) -> dict:
    row = JournalEntry(
        id=str(uuid.uuid4()),
        source="manual",
        instrument_id=body.instrument_id,
        direction=body.direction,
        entry=body.entry,
        stop=body.stop,
        take_profit=body.take_profit,
        notes=body.notes,
        execution_type="manual",
        payload={},
    )
    db.add(row)
    db.commit()
    return {"id": row.id}


@router.get("/alerts")
def get_alerts(db: Session = Depends(get_db)) -> dict:
    rows = db.scalars(select(Alert).order_by(Alert.created_at.desc())).all()
    cutoff = datetime.now(timezone.utc) - timedelta(minutes=20)
    rows = [
        row
        for row in rows
        if row.created_at is not None
        and (row.created_at if row.created_at.tzinfo else row.created_at.replace(tzinfo=timezone.utc)) >= cutoff
        and (row.payload or {}).get("action") in {"BUY", "SELL"}
        and (row.payload or {}).get("entry") is not None
        and (row.payload or {}).get("stop") is not None
    ]
    return {
        "alerts": [
            {
                "id": row.id,
                "type": row.alert_type,
                "instrument_id": row.instrument_id,
                "message": row.message,
                "data_status": None if not row.payload else row.payload.get("data_status"),
                "action": None if not row.payload else row.payload.get("action"),
                "style": "liquidity" if not row.payload else row.payload.get("style", "liquidity"),
                "entry": None if not row.payload else row.payload.get("entry"),
                "stop": None if not row.payload else row.payload.get("stop"),
                "tp1": None if not row.payload else row.payload.get("tp1"),
                "tp2": None if not row.payload else row.payload.get("tp2"),
                "tp3": None if not row.payload else row.payload.get("tp3"),
                "appeared_at": None if not row.payload else row.payload.get("appeared_at"),
                "appeared_pkt": None if not row.payload else row.payload.get("appeared_pkt"),
                "appeared_label": None if not row.payload else row.payload.get("appeared_label"),
                "signal_label": None if not row.payload else row.payload.get("signal_label"),
                "created_at": row.created_at.isoformat() if row.created_at else None,
            }
            for row in rows
        ]
    }


@router.get("/macro")
def get_macro() -> dict:
    return {
        "status": "unavailable",
        "events": [],
        "reason": "No free calendar source is configured. Forecast and actual values are not invented.",
        "pkt_display": "Asia/Karachi",
    }


@router.get("/positioning")
def get_positioning() -> dict:
    return {
        "status": "unavailable",
        "datasets": [],
        "reason": "CFTC commitments of traders, funding, and ETF flows are not configured.",
        "cot_is_realtime": False,
        "evidence": "unavailable",
    }


@router.get("/order-book/{instrument_id}")
def get_order_book(instrument_id: str) -> dict:
    return {"instrument_id": instrument_id, "status": "unavailable", "reason": "No order-book feed is connected. Cancellations are not inferred."}


@router.get("/liquidity/{instrument_id}")
def get_liquidity(instrument_id: str, db: Session = Depends(get_db)) -> dict:
    decision = evaluate(db, instrument_id, "M15")
    return {
        "instrument_id": instrument_id,
        "data_status": decision.get("data_status"),
        "levels": decision.get("liquidity") or [],
        "second_order": decision.get("second_order") or {},
        "forced_watch": {
            "label": "Conditional watch zones inferred from calculated liquidity. Not broker liquidation prices.",
            "potential_forced_sell": (decision.get("second_order") or {}).get("next_opposing"),
            "potential_forced_buy": (decision.get("second_order") or {}).get("deeper_pool"),
            "evidence": "inferred",
            "orders_submitted": False,
        },
    }


@router.get("/analytics")
def get_analytics(db: Session = Depends(get_db)) -> dict:
    backtests = db.scalars(select(BacktestRun)).all()
    journal = db.scalars(select(JournalEntry)).all()
    return {
        "backtests": [{"id": row.id, "instrument_id": row.instrument_id, "metrics": row.metrics, "data_status": row.data_status} for row in backtests],
        "journal": [{"id": row.id, "source": row.source, "pnl": row.pnl, "instrument_id": row.instrument_id} for row in journal],
        "note": "Backtest metrics are not live results.",
    }


@public_router.websocket("/ws")
async def stream(socket: WebSocket) -> None:
    try:
        viewer_from_headers(socket.headers)
    except HTTPException:
        await socket.close(code=1008)
        return
    await socket.accept()
    await socket.send_json(
        {
            "type": "status",
            "automated_execution": False,
            "data_status": "simulated",
            "message": "WebSocket is up. Live ticks are not invented when the broker is disconnected.",
        }
    )
    try:
        while True:
            message = await socket.receive_text()
            await socket.send_json({"type": "echo", "received": message, "executed": False})
    except Exception:
        return
