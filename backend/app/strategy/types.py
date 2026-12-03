"""Shared value types for the strategy engine. No I/O."""

from __future__ import annotations

from dataclasses import asdict, dataclass, field, fields
from datetime import datetime
from typing import Any


def _iso(value: datetime | None) -> str | None:
    if value is None:
        return None
    return value.isoformat()


@dataclass(frozen=True)
class Candle:
    time: datetime
    open: float
    high: float
    low: float
    close: float
    volume: float | None = None
    bid: float | None = None
    ask: float | None = None

    def __post_init__(self) -> None:
        if self.time.tzinfo is None:
            raise ValueError("candle time must be timezone-aware")
        if self.high < self.low:
            raise ValueError("high is below low")
        if self.high + 1e-9 < max(self.open, self.close) or self.low - 1e-9 > min(self.open, self.close):
            raise ValueError("open or close is outside the high-low range")


@dataclass(frozen=True)
class Swing:
    index: int
    kind: str
    price: float
    time: datetime
    confirm_index: int

    def to_dict(self) -> dict[str, Any]:
        return {
            "index": self.index,
            "kind": self.kind,
            "price": self.price,
            "time": _iso(self.time),
            "confirm_index": self.confirm_index,
            "evidence": "observed",
        }


@dataclass
class Pool:
    id: str
    side: str
    price: float
    created_index: int
    created_time: datetime
    source: str
    touches: int = 1
    swept: bool = False
    swept_index: int | None = None
    invalidated: bool = False
    evidence: str = "observed"
    timeframe: str = "M15"

    def to_dict(self, *, last_price: float | None = None, now_index: int | None = None) -> dict[str, Any]:
        distance = None if last_price is None else last_price - self.price
        age = None if now_index is None else now_index - self.created_index
        return {
            "id": self.id,
            "side": self.side,
            "price": self.price,
            "created_index": self.created_index,
            "created_time": _iso(self.created_time),
            "source": self.source,
            "touches": self.touches,
            "swept": self.swept,
            "swept_index": self.swept_index,
            "invalidated": self.invalidated,
            "untouched": not self.swept and not self.invalidated,
            "evidence": self.evidence,
            "timeframe": self.timeframe,
            "distance_from_price": distance,
            "age_bars": age,
        }


@dataclass
class FVG:
    id: str
    direction: str
    lower: float
    upper: float
    created_index: int
    created_time: datetime
    timeframe: str
    mitigation: float = 0.0
    fully_mitigated: bool = False
    invalidated: bool = False

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "direction": self.direction,
            "lower": self.lower,
            "upper": self.upper,
            "created_index": self.created_index,
            "created_time": _iso(self.created_time),
            "timeframe": self.timeframe,
            "mitigation_percent": round(self.mitigation * 100, 2),
            "fully_mitigated": self.fully_mitigated,
            "invalidated": self.invalidated,
            "evidence": "calculated",
        }


@dataclass
class OrderBlock:
    id: str
    direction: str
    lower: float
    upper: float
    origin_index: int
    created_time: datetime
    timeframe: str
    mitigated: bool = False
    invalidated: bool = False
    displacement_index: int | None = None

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "direction": self.direction,
            "lower": self.lower,
            "upper": self.upper,
            "origin_index": self.origin_index,
            "created_time": _iso(self.created_time),
            "timeframe": self.timeframe,
            "mitigated": self.mitigated,
            "invalidated": self.invalidated,
            "displacement_index": self.displacement_index,
            "evidence": "calculated",
        }


@dataclass
class StrategyConfig:
    version: str = "liquidity-sweep-1.0.0"
    swing_left: int = 2
    swing_right: int = 2
    atr_period: int = 14
    equal_tolerance_atr: float = 0.08
    reclaim_bars: int = 4
    displacement_body_atr: float = 1.0
    displacement_close_location: float = 0.60
    strong_displacement_body_atr: float = 1.8
    intermediate_pool_atr: float = 0.75
    sl_buffer_atr: float = 0.10
    min_rr: float = 1.5
    min_score: float = 55.0
    setup_expiry_bars: int = 12
    min_target_distance_atr: float = 0.20
    max_spread_atr: float = 0.20
    require_htf_alignment: bool = True
    allow_countertrend: bool = False
    high_vol_displacement_multiplier: float = 1.25
    risk_per_trade: float = 0.005
    max_risk_per_trade: float = 0.02
    partials: tuple[float, float, float] = (0.5, 0.3, 0.2)
    move_stop_to_breakeven_after_tp1: bool = False
    allowed_sessions: tuple[str, ...] = ()
    block_when_news_high: bool = True
    block_when_stale: bool = True
    block_when_market_closed: bool = True

    def to_dict(self) -> dict[str, Any]:
        raw = asdict(self)
        raw["partials"] = list(self.partials)
        raw["allowed_sessions"] = list(self.allowed_sessions)
        return raw

    @classmethod
    def from_dict(cls, data: dict[str, Any] | None) -> "StrategyConfig":
        if not data:
            return cls()
        known = {item.name for item in fields(cls)}
        kwargs: dict[str, Any] = {}
        for key, value in data.items():
            if key not in known or value is None:
                continue
            if key == "partials":
                value = tuple(value)
            elif key == "allowed_sessions":
                value = tuple(value)
            kwargs[key] = value
        return cls(**kwargs)


@dataclass
class InstrumentProfile:
    instrument_id: str
    symbol: str
    asset_class: str
    tick_size: float
    price_decimals: int = 2
    contract_size: float | None = None
    tick_value_account: float | None = None
    volume_min: float | None = None
    volume_max: float | None = None
    volume_step: float | None = None
    specs_status: str = "unverified"
    quote_currency: str = "USD"
    account_currency: str = "USD"
    timeframe: str = "M15"
    point_digits: int | None = None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class MarketContext:
    data_status: str = "historical"
    source: str = "unknown"
    spread: float | None = None
    news_risk: str = "unavailable"
    market_open: bool | None = None
    stale: bool = False
    timeframe: str = "M15"
    htf_timeframe: str = "H4"
    htf_seconds: int = 4 * 60 * 60
    setup_seconds: int = 15 * 60
    equity: float | None = None
    allow_research_assumptions: bool = False

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class Decision:
    action: str
    instrument_id: str
    strategy_version: str
    timeframe: str
    data_timestamp: str | None
    data_status: str
    source: str
    entry: float | None = None
    stop: float | None = None
    tp1: float | None = None
    tp2: float | None = None
    tp3: float | None = None
    risk_price: float | None = None
    rr1: float | None = None
    rr2: float | None = None
    rr3: float | None = None
    score: float | None = None
    score_is_probability: bool = False
    score_components: dict[str, Any] = field(default_factory=dict)
    positive_factors: list[str] = field(default_factory=list)
    negative_factors: list[str] = field(default_factory=list)
    missing_confirmations: list[str] = field(default_factory=list)
    rejection_reasons: list[dict[str, str]] = field(default_factory=list)
    explanation: list[str] = field(default_factory=list)
    setup_id: str | None = None
    regime: dict[str, Any] = field(default_factory=dict)
    session: dict[str, Any] = field(default_factory=dict)
    second_order: dict[str, Any] = field(default_factory=dict)
    position_size: dict[str, Any] | None = None
    structure: dict[str, Any] = field(default_factory=dict)
    liquidity: list[dict[str, Any]] = field(default_factory=list)
    sweeps: list[dict[str, Any]] = field(default_factory=list)
    fvgs: list[dict[str, Any]] = field(default_factory=list)
    order_blocks: list[dict[str, Any]] = field(default_factory=list)
    markers: list[dict[str, Any]] = field(default_factory=list)
    levels: dict[str, Any] = field(default_factory=dict)
    htf: dict[str, Any] = field(default_factory=dict)
    bar_index: int | None = None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)
