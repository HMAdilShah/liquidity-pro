"""One causal session. Bars are appended only after they close. Nothing reads the future."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime

from app.strategy.displacement.measure import measure
from app.strategy.fvg.gaps import bearish_gap, bullish_gap, mitigation
from app.strategy.liquidity.sessions import active_sessions, market_calendar
from app.strategy.no_trade import REASON_TEXT, reason
from app.strategy.order_blocks.blocks import origin_index
from app.strategy.regime import classify
from app.strategy.risk.reward import opposing_targets
from app.strategy.risk.sizing import calculate_size
from app.strategy.scoring.score import combine
from app.strategy.second_order import analyze as analyze_second_order
from app.strategy.structure.swings import is_swing_high, is_swing_low
from app.strategy.structure.trend import label_structure
from app.strategy.types import (
    Candle,
    Decision,
    FVG,
    InstrumentProfile,
    MarketContext,
    OrderBlock,
    Pool,
    StrategyConfig,
    Swing,
)


@dataclass
class Setup:
    id: str
    direction: str
    reclaim_price: float
    sweep_index: int
    sweep_extreme: float
    pool_ids: list[str]
    status: str = "swept"
    reclaim_index: int | None = None
    displacement_index: int | None = None
    mss_kind: str | None = None
    break_level: float | None = None
    fvg_id: str | None = None
    ob_id: str | None = None
    entry_index: int | None = None
    reason_code: str | None = None
    reason_detail: str | None = None
    intermediate: bool = False
    body_atr: float | None = None
    reported: bool = False


@dataclass
class _Book:
    active: bool = False
    high: float | None = None
    low: float | None = None


class StrategySession:
    def __init__(self, config: StrategyConfig, profile: InstrumentProfile, context: MarketContext | None = None):
        self.config = config
        self.profile = profile
        self.context = context or MarketContext()
        self.candles: list[Candle] = []
        self.htf: list[Candle] = []
        self.tr: list[float] = []
        self.atr: list[float | None] = []
        self.swings: list[Swing] = []
        self.pools: list[Pool] = []
        self.setups: list[Setup] = []
        self.fvgs: list[FVG] = []
        self.order_blocks: list[OrderBlock] = []
        self.markers: list[dict] = []
        self.decisions: list[Decision] = []
        self._fired: set[str] = set()
        self._seq = 0
        self._day_key: object | None = None
        self._day_high: float | None = None
        self._day_low: float | None = None
        self._week_key: tuple[int, int] | None = None
        self._week_high: float | None = None
        self._week_low: float | None = None
        self._sessions = {name: _Book() for name in ("asia", "london", "new_york")}

    def set_htf(self, candles: list[Candle]) -> None:
        self.htf = list(candles)

    def set_context(self, context: MarketContext) -> None:
        self.context = context

    def update(self, candle: Candle) -> Decision:
        if self.candles and candle.time <= self.candles[-1].time:
            raise ValueError("candles must be appended in time order without duplicates")
        self.candles.append(candle)
        index = len(self.candles) - 1
        self._update_atr(index)
        self._update_swings(index)
        self._update_periods(index)
        self._update_session_levels(index)
        self._update_zones(index)
        self._advance_setups(index)
        self._detect_sweeps(index)
        decision = self._decide(index)
        self.decisions.append(decision)
        return decision

    def _next_id(self, prefix: str) -> str:
        self._seq += 1
        return f"{prefix}-{self._seq}"

    def _epsilon(self) -> float:
        return max(self.profile.tick_size * 0.5, 1e-8)

    def _update_atr(self, index: int) -> None:
        candle = self.candles[index]
        if index == 0:
            true_range = candle.high - candle.low
        else:
            previous = self.candles[index - 1].close
            true_range = max(candle.high - candle.low, abs(candle.high - previous), abs(candle.low - previous))
        self.tr.append(true_range)
        period = self.config.atr_period
        if index < period:
            self.atr.append(None)
            return
        if index == period:
            self.atr.append(sum(self.tr[1 : period + 1]) / period)
            return
        previous_atr = self.atr[-1]
        assert previous_atr is not None
        self.atr.append((previous_atr * (period - 1) + true_range) / period)

    def _update_swings(self, index: int) -> None:
        pivot = index - self.config.swing_right
        if pivot < self.config.swing_left:
            return
        if is_swing_high(self.candles, pivot, self.config.swing_left, self.config.swing_right):
            swing = Swing(pivot, "high", self.candles[pivot].high, self.candles[pivot].time, index)
            self.swings.append(swing)
            self._add_swing_pool(swing)
        if is_swing_low(self.candles, pivot, self.config.swing_left, self.config.swing_right):
            swing = Swing(pivot, "low", self.candles[pivot].low, self.candles[pivot].time, index)
            self.swings.append(swing)
            self._add_swing_pool(swing)

    def _add_swing_pool(self, swing: Swing) -> None:
        side = "BSL" if swing.kind == "high" else "SSL"
        atr = self.atr[swing.confirm_index]
        tolerance = 0.0 if not atr else self.config.equal_tolerance_atr * atr
        for pool in self.pools:
            if pool.side != side or pool.swept or pool.invalidated:
                continue
            if pool.source not in {"swing", "equal_highs", "equal_lows"}:
                continue
            if abs(pool.price - swing.price) <= tolerance:
                pool.touches += 1
                pool.price = max(pool.price, swing.price) if side == "BSL" else min(pool.price, swing.price)
                pool.source = "equal_highs" if side == "BSL" else "equal_lows"
                pool.evidence = "calculated"
                return
        self.pools.append(
            Pool(
                id=self._next_id("pool"),
                side=side,
                price=swing.price,
                created_index=swing.confirm_index,
                created_time=self.candles[swing.confirm_index].time,
                source="swing",
                timeframe=self.context.timeframe,
            )
        )

    def _add_level(self, side: str, price: float, index: int, source: str, evidence: str = "calculated") -> None:
        self.pools.append(
            Pool(
                id=self._next_id("pool"),
                side=side,
                price=price,
                created_index=index,
                created_time=self.candles[index].time,
                source=source,
                evidence=evidence,
                timeframe=self.context.timeframe,
            )
        )

    def _update_periods(self, index: int) -> None:
        candle = self.candles[index]
        day = candle.time.date()
        week = candle.time.isocalendar()[:2]
        if self._day_key is None:
            self._day_key = day
            self._day_high = candle.high
            self._day_low = candle.low
        elif day != self._day_key:
            assert self._day_high is not None and self._day_low is not None
            self._add_level("BSL", self._day_high, index, "previous_day_high")
            self._add_level("SSL", self._day_low, index, "previous_day_low")
            self._day_key = day
            self._day_high = candle.high
            self._day_low = candle.low
        else:
            self._day_high = max(self._day_high or candle.high, candle.high)
            self._day_low = min(self._day_low or candle.low, candle.low)
        if self._week_key is None:
            self._week_key = week
            self._week_high = candle.high
            self._week_low = candle.low
        elif week != self._week_key:
            assert self._week_high is not None and self._week_low is not None
            self._add_level("BSL", self._week_high, index, "previous_week_high")
            self._add_level("SSL", self._week_low, index, "previous_week_low")
            self._week_key = week
            self._week_high = candle.high
            self._week_low = candle.low
        else:
            self._week_high = max(self._week_high or candle.high, candle.high)
            self._week_low = min(self._week_low or candle.low, candle.low)

    def _update_session_levels(self, index: int) -> None:
        candle = self.candles[index]
        active = set(active_sessions(candle.time, self.profile.asset_class)["active"])
        for name, book in self._sessions.items():
            if book.active and name not in active:
                if book.high is not None and book.low is not None:
                    self._add_level("BSL", book.high, index, f"previous_{name}_high")
                    self._add_level("SSL", book.low, index, f"previous_{name}_low")
                book.active = False
                book.high = None
                book.low = None
        for name in ("asia", "london", "new_york"):
            if name not in active:
                continue
            book = self._sessions[name]
            if not book.active:
                book.active = True
                book.high = candle.high
                book.low = candle.low
            else:
                book.high = max(book.high or candle.high, candle.high)
                book.low = min(book.low or candle.low, candle.low)

    def _update_zones(self, index: int) -> None:
        candle = self.candles[index]
        for zone in self.fvgs:
            if zone.invalidated or zone.fully_mitigated:
                continue
            extreme = candle.low if zone.direction == "bullish" else candle.high
            fraction, full = mitigation(zone.direction, zone.lower, zone.upper, extreme)
            zone.mitigation = max(zone.mitigation, fraction)
            zone.fully_mitigated = full
            if zone.direction == "bullish" and candle.close < zone.lower:
                zone.invalidated = True
            if zone.direction == "bearish" and candle.close > zone.upper:
                zone.invalidated = True
        for block in self.order_blocks:
            if block.invalidated:
                continue
            if block.direction == "bullish":
                if candle.low <= block.upper:
                    block.mitigated = True
                if candle.close < block.lower:
                    block.invalidated = True
            else:
                if candle.high >= block.lower:
                    block.mitigated = True
                if candle.close > block.upper:
                    block.invalidated = True

    def _confirmed_swings(self, index: int) -> list[Swing]:
        return [swing for swing in self.swings if swing.confirm_index <= index]

    def _last_swing(self, kind: str, index: int) -> Swing | None:
        # Confirmed strictly before this bar, so the current bar cannot create the level it breaks.
        swings = [swing for swing in self.swings if swing.kind == kind and swing.confirm_index < index]
        return swings[-1] if swings else None

    def _trend_before(self, index: int) -> str:
        swings = [swing for swing in self.swings if swing.confirm_index <= index - 1]
        return label_structure(swings)["trend"]

    def _advance_setups(self, index: int) -> None:
        for setup in self.setups:
            if setup.status in {"signaled", "rejected", "invalid", "expired"}:
                continue
            candle = self.candles[index]
            if setup.direction == "bullish" and candle.close < setup.sweep_extreme:
                self._kill(setup, "INVALIDATED")
                continue
            if setup.direction == "bearish" and candle.close > setup.sweep_extreme:
                self._kill(setup, "INVALIDATED")
                continue
            if setup.reclaim_index is None:
                if index - setup.sweep_index > self.config.reclaim_bars:
                    self._kill(setup, "NO_RECLAIM")
                    continue
                if setup.direction == "bullish":
                    setup.sweep_extreme = min(setup.sweep_extreme, candle.low)
                    if candle.close > setup.reclaim_price:
                        setup.reclaim_index = index
                        setup.status = "reclaimed"
                else:
                    setup.sweep_extreme = max(setup.sweep_extreme, candle.high)
                    if candle.close < setup.reclaim_price:
                        setup.reclaim_index = index
                        setup.status = "reclaimed"
                continue
            if setup.displacement_index is None:
                if self._displacement_break(setup, index):
                    gap = self._record_impulse(setup, index)
                    if gap is None:
                        self._kill(setup, "NO_FVG")
                    else:
                        setup.status = "displaced"
                        self.markers.append(self._marker(index, setup.mss_kind or "MSS", setup.direction))
                elif index - setup.reclaim_index > self.config.setup_expiry_bars:
                    self._kill(setup, "NO_DISPLACEMENT" if setup.break_level is None else "NO_MSS")
                continue
            if index - setup.displacement_index > self.config.setup_expiry_bars:
                self._kill(setup, "EXPIRED")
                continue
            self._check_retrace(setup, index)

    def _kill(self, setup: Setup, code: str) -> None:
        setup.status = "expired" if code == "EXPIRED" else "invalid"
        setup.reason_code = code
        setup.reason_detail = REASON_TEXT[code]

    def _displacement_threshold(self, index: int) -> float:
        regime = classify(self.candles, self.atr, index, self._trend_before(index))
        multiple = self.config.displacement_body_atr
        if regime["regime"] in {"high_volatility", "volatility_expansion"}:
            multiple *= self.config.high_vol_displacement_multiplier
        return multiple

    def _displacement_break(self, setup: Setup, index: int) -> bool:
        if index <= (setup.reclaim_index or setup.sweep_index):
            return False
        atr = self.atr[index]
        bullish = setup.direction == "bullish"
        reading = measure(
            self.candles[index],
            atr,
            body_multiple=self._displacement_threshold(index),
            close_location=self.config.displacement_close_location,
            bullish=bullish,
        )
        if not reading["passed"]:
            return False
        level = self._last_swing("high" if bullish else "low", index)
        if level is None:
            return False
        close = self.candles[index].close
        if bullish and close <= level.price:
            return False
        if not bullish and close >= level.price:
            return False
        if index > 0:
            previous = self.candles[index - 1].close
            if bullish and previous > level.price:
                return False
            if not bullish and previous < level.price:
                return False
        trend = self._trend_before(index)
        setup.break_level = level.price
        setup.body_atr = reading["body_atr"]
        if bullish:
            setup.mss_kind = "CHoCH" if trend == "bearish" else "BOS"
        else:
            setup.mss_kind = "CHoCH" if trend == "bullish" else "BOS"
        return True

    def _record_impulse(self, setup: Setup, index: int) -> FVG | None:
        bounds = bullish_gap(self.candles, index) if setup.direction == "bullish" else bearish_gap(self.candles, index)
        if bounds is None:
            return None
        lower, upper = bounds
        zone = FVG(
            id=self._next_id("fvg"),
            direction=setup.direction,
            lower=lower,
            upper=upper,
            created_index=index,
            created_time=self.candles[index].time,
            timeframe=self.context.timeframe,
        )
        self.fvgs.append(zone)
        setup.fvg_id = zone.id
        setup.displacement_index = index
        origin = origin_index(self.candles, index, bullish=setup.direction == "bullish")
        if origin is not None:
            candle = self.candles[origin]
            block = OrderBlock(
                id=self._next_id("ob"),
                direction=setup.direction,
                lower=candle.low,
                upper=candle.high,
                origin_index=origin,
                created_time=candle.time,
                timeframe=self.context.timeframe,
                displacement_index=index,
            )
            self.order_blocks.append(block)
            setup.ob_id = block.id
        self._mark_broken_level(setup, index)
        return zone

    def _mark_broken_level(self, setup: Setup, index: int) -> None:
        if setup.break_level is None:
            return
        for pool in self.pools:
            if pool.swept:
                continue
            if setup.direction == "bullish" and pool.side == "BSL" and abs(pool.price - setup.break_level) <= self._epsilon():
                pool.swept = True
                pool.swept_index = index
            if setup.direction == "bearish" and pool.side == "SSL" and abs(pool.price - setup.break_level) <= self._epsilon():
                pool.swept = True
                pool.swept_index = index

    def _fvg(self, setup: Setup) -> FVG | None:
        for zone in self.fvgs:
            if zone.id == setup.fvg_id:
                return zone
        return None

    def _check_retrace(self, setup: Setup, index: int) -> None:
        if setup.displacement_index is None or index <= setup.displacement_index:
            return
        zone = self._fvg(setup)
        if zone is None:
            self._kill(setup, "NO_FVG")
            return
        candle = self.candles[index]
        if setup.direction == "bullish":
            if candle.close < zone.lower:
                self._kill(setup, "INVALID_FVG")
                return
            if candle.low <= zone.upper and candle.low > setup.sweep_extreme:
                setup.status = "ready"
                setup.entry_index = index
        else:
            if candle.close > zone.upper:
                self._kill(setup, "INVALID_FVG")
                return
            if candle.high >= zone.lower and candle.high < setup.sweep_extreme:
                setup.status = "ready"
                setup.entry_index = index

    def _detect_sweeps(self, index: int) -> None:
        candle = self.candles[index]
        epsilon = self._epsilon()
        self._open_sweep(index, "bullish", [pool for pool in self.pools if pool.side == "SSL" and not pool.swept and not pool.invalidated and pool.created_index < index and candle.low < pool.price - epsilon])
        self._open_sweep(index, "bearish", [pool for pool in self.pools if pool.side == "BSL" and not pool.swept and not pool.invalidated and pool.created_index < index and candle.high > pool.price + epsilon])

    def _open_sweep(self, index: int, direction: str, broken: list[Pool]) -> None:
        if not broken:
            return
        candle = self.candles[index]
        if direction == "bullish":
            reclaim_pool = max(broken, key=lambda pool: pool.price)
            extreme = candle.low
        else:
            reclaim_pool = min(broken, key=lambda pool: pool.price)
            extreme = candle.high
        for pool in broken:
            pool.swept = True
            pool.swept_index = index
        setup = Setup(
            id=self._next_id("setup"),
            direction=direction,
            reclaim_price=reclaim_pool.price,
            sweep_index=index,
            sweep_extreme=extreme,
            pool_ids=[pool.id for pool in broken],
        )
        atr = self.atr[index]
        deeper_side = "SSL" if direction == "bullish" else "BSL"
        deeper = [
            pool
            for pool in self.pools
            if pool.side == deeper_side and not pool.swept and pool.id not in setup.pool_ids and (
                pool.price < reclaim_pool.price if direction == "bullish" else pool.price > reclaim_pool.price
            )
        ]
        if deeper and atr and atr > 0:
            nearest = max(deeper, key=lambda pool: pool.price) if direction == "bullish" else min(deeper, key=lambda pool: pool.price)
            if abs(reclaim_pool.price - nearest.price) / atr <= self.config.intermediate_pool_atr:
                setup.intermediate = True
        if direction == "bullish" and candle.close > setup.reclaim_price:
            setup.reclaim_index = index
            setup.status = "reclaimed"
        elif direction == "bearish" and candle.close < setup.reclaim_price:
            setup.reclaim_index = index
            setup.status = "reclaimed"
        self.setups.append(setup)
        self.markers.append(self._marker(index, "SWEEP", direction))

    def _marker(self, index: int, kind: str, direction: str) -> dict:
        candle = self.candles[index]
        return {
            "index": index,
            "time": candle.time.isoformat(),
            "kind": kind,
            "direction": direction,
            "price": candle.low if direction == "bullish" else candle.high,
            "evidence": "calculated",
        }

    def _usable_htf(self, index: int) -> list[Candle]:
        close_time = self.candles[index].time.timestamp() + self.context.setup_seconds
        usable = []
        for candle in self.htf:
            if candle.time.timestamp() + self.context.htf_seconds <= close_time:
                usable.append(candle)
        return usable

    def _htf_bias(self, index: int) -> dict:
        usable = self._usable_htf(index)
        if len(usable) < self.config.atr_period + self.config.swing_left + self.config.swing_right + 2:
            return {"bias": "unavailable", "evidence": "unavailable", "closed_candles": len(usable)}
        swings: list[Swing] = []
        left = self.config.swing_left
        right = self.config.swing_right
        for pivot in range(left, len(usable) - right):
            if is_swing_high(usable, pivot, left, right):
                swings.append(Swing(pivot, "high", usable[pivot].high, usable[pivot].time, pivot + right))
            if is_swing_low(usable, pivot, left, right):
                swings.append(Swing(pivot, "low", usable[pivot].low, usable[pivot].time, pivot + right))
        swings.sort(key=lambda swing: (swing.index, swing.kind))
        trend = label_structure(swings)["trend"]
        bias = {"bullish": "bullish", "bearish": "bearish"}.get(trend, "neutral")
        return {"bias": bias, "trend": trend, "closed_candles": len(usable), "evidence": "calculated", "timeframe": self.context.htf_timeframe}

    def _active_setup(self) -> Setup | None:
        rank = {"ready": 4, "displaced": 3, "reclaimed": 2, "swept": 1}
        active = [setup for setup in self.setups if setup.status in rank and not setup.reported]
        if not active:
            return None
        active.sort(key=lambda setup: (rank[setup.status], setup.sweep_index))
        return active[-1]

    def _decide(self, index: int) -> Decision:
        candle = self.candles[index]
        structure = label_structure(self._confirmed_swings(index))
        regime = classify(self.candles, self.atr, index, structure["trend"])
        session = active_sessions(candle.time, self.profile.asset_class)
        calendar = market_calendar(candle.time, self.profile.asset_class)
        if self.context.market_open is False:
            calendar = {**calendar, "open": False, "reason": "Closed by the supplied market context."}
        htf = self._htf_bias(index)
        base = self._blank(index, structure, regime, session, calendar, htf)
        if index < self.config.atr_period + self.config.swing_right + 2 or self.atr[index] is None:
            return self._finish(base, "NO_TRADE", [reason("INSUFFICIENT_DATA")])
        setup = self._active_setup()
        blocked: list[dict[str, str]] = []
        if regime["regime"] == "dislocated":
            blocked.append(reason("ABNORMAL_VOL"))
        if self.config.block_when_market_closed and not calendar["open"]:
            blocked.append(reason("MARKET_CLOSED", calendar["reason"]))
        if setup is not None and setup.status == "ready" and setup.entry_index == index and blocked:
            self._fired.add(setup.id)
            setup.reported = True
            setup.status = "rejected"
            setup.reason_code = blocked[0]["code"]
            base.setup_id = setup.id
            return self._finish(base, "NO_TRADE", blocked, setup=setup)
        if blocked:
            return self._finish(base, "NO_TRADE", blocked, setup=setup)
        if setup is None:
            recent = next((item for item in reversed(self.setups) if item.reason_code and item.sweep_index >= index - 2 and not item.reported), None)
            if recent and recent.reason_code:
                recent.reported = True
                return self._finish(base, "NO_TRADE", [reason(recent.reason_code, recent.reason_detail)], setup=recent)
            return self._finish(base, "NO_TRADE", [reason("NO_SWEEP")])
        base.setup_id = setup.id
        base.second_order = self._second_order(setup, index)
        if setup.status == "ready" and setup.entry_index == index and setup.id not in self._fired:
            return self._signal_or_reject(base, setup, index, htf, regime, session, calendar)
        missing = {
            "swept": [reason("WAITING_RECLAIM")],
            "reclaimed": [reason("WAITING_DISPLACEMENT")],
            "displaced": [reason("WAITING_FVG")],
        }.get(setup.status, [reason("NO_SWEEP")])
        return self._finish(base, "WAITING_FOR_CONFIRMATION", [], missing=missing, setup=setup)

    def _signal_or_reject(self, base: Decision, setup: Setup, index: int, htf: dict, regime: dict, session: dict, calendar: dict) -> Decision:
        zone = self._fvg(setup)
        assert zone is not None and self.atr[index] is not None
        atr = self.atr[index]
        assert atr is not None
        buffer = max(self.config.sl_buffer_atr * atr, self.profile.tick_size)
        if setup.direction == "bullish":
            entry = zone.upper
            stop = setup.sweep_extreme - buffer
        else:
            entry = zone.lower
            stop = setup.sweep_extreme + buffer
        min_distance = max(self.config.min_target_distance_atr * atr, self.profile.tick_size)
        targets = opposing_targets(
            direction=setup.direction,
            entry=entry,
            stop=stop,
            pools=self.pools,
            min_rr=self.config.min_rr,
            min_distance=min_distance,
        )
        second = base.second_order
        components = self._components(setup, targets, htf, regime, session, atr)
        scored = combine(components)
        base.score = scored["total"]
        base.score_components = scored
        base.entry = entry
        base.stop = stop
        base.risk_price = abs(entry - stop)
        if targets["targets"]:
            prices = [item["price"] for item in targets["targets"]]
            base.tp1 = prices[0]
            base.tp2 = prices[1] if len(prices) > 1 else None
            base.tp3 = prices[2] if len(prices) > 2 else None
            base.rr1 = targets["targets"][0]["rr"]
            base.rr2 = targets["targets"][1]["rr"] if len(prices) > 1 else None
            base.rr3 = targets["targets"][2]["rr"] if len(prices) > 2 else None
        rejections: list[dict[str, str]] = []
        if not targets["ok"]:
            rejections.append(reason(targets["code"], targets["message"]))
        if second.get("blocks_signal"):
            rejections.append(reason("INTERMEDIATE_LIQUIDITY"))
        if self.config.require_htf_alignment:
            if htf["bias"] == "unavailable":
                rejections.append(reason("HTF_UNAVAILABLE"))
            elif setup.direction == "bullish" and htf["bias"] == "bearish" and not self.config.allow_countertrend:
                rejections.append(reason("HTF_CONFLICT"))
            elif setup.direction == "bearish" and htf["bias"] == "bullish" and not self.config.allow_countertrend:
                rejections.append(reason("HTF_CONFLICT"))
        spread = self.context.spread
        if spread is not None and spread > self.config.max_spread_atr * atr:
            rejections.append(reason("SPREAD"))
        if self.config.block_when_stale and self.context.stale:
            rejections.append(reason("STALE"))
        if self.config.block_when_news_high and self.context.news_risk == "high":
            rejections.append(reason("NEWS"))
        if self.config.allowed_sessions and not set(self.config.allowed_sessions).intersection(session["active"]):
            rejections.append(reason("SESSION"))
        if scored["total"] < self.config.min_score:
            rejections.append(reason("LOW_SCORE"))
        self._fired.add(setup.id)
        setup.reported = True
        if rejections:
            setup.status = "rejected"
            setup.reason_code = rejections[0]["code"]
            return self._finish(base, "NO_TRADE", rejections, setup=setup)
        setup.status = "signaled"
        base.position_size = calculate_size(
            profile=self.profile,
            equity=self.context.equity,
            risk_fraction=self.config.risk_per_trade,
            max_risk_fraction=self.config.max_risk_per_trade,
            entry=entry,
            stop=stop,
            allow_research_assumptions=self.context.allow_research_assumptions,
        )
        self.markers.append(self._marker(index, "BUY" if setup.direction == "bullish" else "SELL", setup.direction))
        return self._finish(base, "BUY" if setup.direction == "bullish" else "SELL", [], setup=setup)

    def _components(self, setup: Setup, targets: dict, htf: dict, regime: dict, session: dict, atr: float) -> dict[str, float]:
        sweep_depth = abs(setup.sweep_extreme - setup.reclaim_price) / atr if atr else 0
        sweep_score = 100.0 if sweep_depth >= 0.05 else 65.0
        reclaim_score = 100.0 if setup.reclaim_index == setup.sweep_index else 80.0
        displacement_score = min(100.0, 70.0 + 15.0 * (setup.body_atr or 1.0))
        mss_score = 100.0 if setup.mss_kind == "CHoCH" else 85.0
        zone = self._fvg(setup)
        gap = 0.0 if zone is None or atr == 0 else (zone.upper - zone.lower) / atr
        fvg_score = 100.0 if gap >= 0.05 else 70.0
        aligned = (setup.direction == "bullish" and htf["bias"] == "bullish") or (setup.direction == "bearish" and htf["bias"] == "bearish")
        if htf["bias"] == "unavailable":
            htf_score = 40.0
        elif aligned:
            htf_score = 100.0
        elif htf["bias"] == "neutral":
            htf_score = 60.0
        else:
            htf_score = 0.0
        if targets["targets"]:
            target_score = min(100.0, 50.0 + targets["targets"][0]["rr"] * 20.0)
        else:
            target_score = 0.0
        regime_score = {
            "trending": 100.0,
            "volatility_expansion": 75.0,
            "consolidating": 65.0,
            "ranging": 55.0,
            "compression": 50.0,
            "low_volatility": 60.0,
            "high_volatility": 45.0,
            "dislocated": 0.0,
        }.get(regime["regime"], 50.0)
        names = set(session["active"])
        if "london_new_york_overlap" in names:
            session_score = 100.0
        elif "london" in names or "new_york" in names:
            session_score = 80.0
        elif "asia" in names:
            session_score = 60.0
        else:
            session_score = 45.0
        if self.context.spread is None:
            spread_score = 50.0
        elif self.context.spread <= self.config.max_spread_atr * atr:
            spread_score = 100.0
        else:
            spread_score = 0.0
        news_score = {"none": 100.0, "elevated": 40.0, "high": 0.0}.get(self.context.news_risk, 50.0)
        return {
            "sweep": sweep_score,
            "reclaim": reclaim_score,
            "displacement": displacement_score,
            "mss": mss_score,
            "fvg": fvg_score,
            "htf": htf_score,
            "target": target_score,
            "regime": regime_score,
            "session": session_score,
            "spread": spread_score,
            "news": news_score,
        }

    def _second_order(self, setup: Setup, index: int) -> dict:
        return analyze_second_order(
            direction=setup.direction,
            swept_price=setup.reclaim_price,
            pools=self.pools,
            atr=self.atr[index],
            intermediate_atr=self.config.intermediate_pool_atr,
            displacement_body_atr=setup.body_atr,
            strong_body_atr=self.config.strong_displacement_body_atr,
        )

    def _blank(self, index: int, structure: dict, regime: dict, session: dict, calendar: dict, htf: dict) -> Decision:
        candle = self.candles[index]
        return Decision(
            action="NO_TRADE",
            instrument_id=self.profile.instrument_id,
            strategy_version=self.config.version,
            timeframe=self.context.timeframe,
            data_timestamp=candle.time.isoformat(),
            data_status=self.context.data_status,
            source=self.context.source,
            structure={
                "trend": structure["trend"],
                "last_high": structure["last_high"],
                "last_low": structure["last_low"],
                "swings": [swing.to_dict() | {"label": structure["labels"].get(str(swing.index))} for swing in self._confirmed_swings(index)[-12:]],
                "evidence": "calculated",
            },
            regime=regime,
            session={**session, "market": calendar},
            htf=htf,
            bar_index=index,
        )

    def _finish(
        self,
        decision: Decision,
        action: str,
        rejections: list[dict[str, str]],
        missing: list[dict[str, str]] | None = None,
        setup: Setup | None = None,
    ) -> Decision:
        decision.action = action
        decision.rejection_reasons = rejections
        decision.missing_confirmations = [item["message"] for item in (missing or [])]
        decision.liquidity = [pool.to_dict(last_price=self.candles[-1].close, now_index=decision.bar_index) for pool in self.pools[-30:]]
        decision.fvgs = [zone.to_dict() for zone in self.fvgs[-12:]]
        decision.order_blocks = [block.to_dict() for block in self.order_blocks[-8:]]
        decision.markers = self.markers[-20:]
        decision.sweeps = [self._setup_dict(item) for item in self.setups[-8:]]
        if setup is not None and decision.entry is None:
            self._project_plan(decision, setup)
        if setup is not None:
            zone = self._fvg(setup)
            decision.levels = {
                "entry": decision.entry,
                "stop": decision.stop,
                "tp1": decision.tp1,
                "tp2": decision.tp2,
                "tp3": decision.tp3,
                "sweep_extreme": setup.sweep_extreme,
                "reclaim": setup.reclaim_price,
                "fvg": None if zone is None else {"lower": zone.lower, "upper": zone.upper},
                "status": "conditional" if action == "WAITING_FOR_CONFIRMATION" else action.lower(),
                "projected": action not in {"BUY", "SELL"},
                "evidence": "calculated",
            }
            if decision.second_order == {}:
                decision.second_order = self._second_order(setup, decision.bar_index or 0)
        decision.positive_factors = self._positives(decision, setup)
        decision.negative_factors = [item["message"] for item in rejections]
        if self.context.spread is None:
            decision.negative_factors.append("Spread is unavailable.")
        if self.context.news_risk == "unavailable":
            decision.negative_factors.append("News risk is unavailable.")
        decision.explanation = self._explanation(decision, setup)
        return decision

    def _positives(self, decision: Decision, setup: Setup | None) -> list[str]:
        if setup is None or setup.reclaim_index is None:
            return []
        items = ["Liquidity was traded through and reclaimed."]
        if setup.displacement_index is not None:
            items.append(f"{setup.mss_kind or 'Structure break'} followed displacement.")
        if setup.fvg_id is not None:
            items.append("A fair value gap formed on the displacement candle.")
        if decision.rr1 is not None:
            items.append(f"Nearest opposing liquidity pays {decision.rr1:.2f}R.")
        if decision.htf.get("bias") in {"bullish", "bearish"}:
            items.append(f"Closed higher-timeframe bias is {decision.htf['bias']}.")
        return items

    def _project_plan(self, decision: Decision, setup: Setup) -> None:
        index = decision.bar_index
        if index is None or index >= len(self.atr) or self.atr[index] is None:
            return
        atr = self.atr[index]
        assert atr is not None
        buffer = max(self.config.sl_buffer_atr * atr, self.profile.tick_size)
        zone = self._fvg(setup)
        if setup.direction == "bullish":
            entry = zone.upper if zone is not None else setup.reclaim_price
            stop = setup.sweep_extreme - buffer
        else:
            entry = zone.lower if zone is not None else setup.reclaim_price
            stop = setup.sweep_extreme + buffer
        if abs(entry - stop) <= 0:
            return
        min_distance = max(self.config.min_target_distance_atr * atr, self.profile.tick_size)
        targets = opposing_targets(
            direction=setup.direction,
            entry=entry,
            stop=stop,
            pools=self.pools,
            min_rr=self.config.min_rr,
            min_distance=min_distance,
        )
        decision.entry = entry
        decision.stop = stop
        decision.risk_price = abs(entry - stop)
        prices = [item["price"] for item in targets.get("targets") or []]
        if prices:
            decision.tp1 = prices[0]
            decision.tp2 = prices[1] if len(prices) > 1 else None
            decision.tp3 = prices[2] if len(prices) > 2 else None
            decision.rr1 = targets["targets"][0]["rr"]
            decision.rr2 = targets["targets"][1]["rr"] if len(prices) > 1 else None
            decision.rr3 = targets["targets"][2]["rr"] if len(prices) > 2 else None

    def _explanation(self, decision: Decision, setup: Setup | None) -> list[str]:
        lines = [
            f"Strategy {decision.strategy_version} evaluated the closed {decision.timeframe} candle at {decision.data_timestamp}.",
            f"Data status is {decision.data_status}; source is {decision.source}.",
            "The score is a weighted rules checklist, not a probability of profit.",
        ]
        if setup is None:
            lines.append(decision.rejection_reasons[0]["message"] if decision.rejection_reasons else "No setup is active.")
            return lines
        lines.append(
            f"{setup.direction.capitalize()} sweep of {setup.reclaim_price:.5f} at bar {setup.sweep_index}, extreme {setup.sweep_extreme:.5f}."
        )
        if setup.reclaim_index is None:
            lines.append("The swept level has not been reclaimed.")
        else:
            lines.append(f"Reclaim closed back across the level at bar {setup.reclaim_index}.")
        if setup.displacement_index is not None:
            lines.append(f"{setup.mss_kind} at bar {setup.displacement_index} through {setup.break_level}.")
        if decision.entry is not None and decision.stop is not None:
            lines.append(f"Entry {decision.entry:.5f}, stop {decision.stop:.5f}.")
        if decision.tp1 is not None:
            lines.append(f"TP1 {decision.tp1:.5f} is the nearest untouched opposing pool. Later targets are not substitutes when TP1 fails the minimum R.")
        if decision.action == "WAITING_FOR_CONFIRMATION" and decision.entry is not None:
            lines.append("These entry, stop, and target prices are the plan drawn on the chart. They are not an order.")
        if decision.action == "BUY":
            lines.append("BUY. Every configured confirmation passed.")
        elif decision.action == "SELL":
            lines.append("SELL. Every configured confirmation passed.")
        elif decision.action == "WAITING_FOR_CONFIRMATION":
            lines.append("WAITING FOR CONFIRMATION. " + " ".join(decision.missing_confirmations))
        else:
            lines.append("NO TRADE. " + " ".join(item["message"] for item in decision.rejection_reasons))
        if decision.position_size:
            lines.append(decision.position_size.get("reason", ""))
        return [line for line in lines if line]

    def _setup_dict(self, setup: Setup) -> dict:
        return {
            "id": setup.id,
            "direction": setup.direction,
            "status": setup.status,
            "reclaim_price": setup.reclaim_price,
            "sweep_index": setup.sweep_index,
            "sweep_extreme": setup.sweep_extreme,
            "reclaim_index": setup.reclaim_index,
            "displacement_index": setup.displacement_index,
            "mss_kind": setup.mss_kind,
            "break_level": setup.break_level,
            "reason_code": setup.reason_code,
            "intermediate": setup.intermediate,
            "evidence": "calculated",
        }


def snapshot_state(session: StrategySession) -> dict:
    decision = session.decisions[-1].to_dict() if session.decisions else None
    return {"decision": decision, "pools": len(session.pools), "setups": len(session.setups)}
