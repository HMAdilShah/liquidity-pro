"""Session clock and a documented market-hours approximation.

Broker trade sessions replace this approximation after instrument conditions
are verified. Until then the calendar is labeled calculated, not observed.
"""

from __future__ import annotations

from datetime import datetime, time
from zoneinfo import ZoneInfo

UTC = ZoneInfo("UTC")
LONDON = ZoneInfo("Europe/London")
NEW_YORK = ZoneInfo("America/New_York")
KARACHI = ZoneInfo("Asia/Karachi")

# NYSE full closures for the maintained window. Not a complete multi-decade calendar.
NYSE_HOLIDAYS = {
    "2025-01-01",
    "2025-01-09",
    "2025-01-20",
    "2025-02-17",
    "2025-04-18",
    "2025-05-26",
    "2025-06-19",
    "2025-07-04",
    "2025-09-01",
    "2025-11-27",
    "2025-12-25",
    "2026-01-01",
    "2026-01-19",
    "2026-02-16",
    "2026-04-03",
    "2026-05-25",
    "2026-06-19",
    "2026-07-03",
    "2026-09-07",
    "2026-11-26",
    "2026-12-25",
}


def to_pkt(moment: datetime) -> str:
    return moment.astimezone(KARACHI).isoformat()


def _in_local_window(moment: datetime, zone: ZoneInfo, start: time, end: time) -> bool:
    local = moment.astimezone(zone)
    current = local.time()
    if start <= end:
        return start <= current < end
    return current >= start or current < end


def active_sessions(moment: datetime, asset_class: str) -> dict:
    """Return active session names. Asia uses a fixed 00:00–08:00 UTC window."""
    moment = moment.astimezone(UTC)
    asia = time(0, 0) <= moment.time() < time(8, 0)
    london = _in_local_window(moment, LONDON, time(8, 0), time(16, 30))
    new_york = _in_local_window(moment, NEW_YORK, time(8, 0), time(17, 0))
    names: list[str] = []
    if asia:
        names.append("asia")
    if london:
        names.append("london")
    if new_york:
        names.append("new_york")
    if london and new_york:
        names.append("london_new_york_overlap")
    if asset_class == "stock":
        names = [name for name in names if name == "new_york"]
    return {
        "active": names,
        "timezone_note": "Asia 00:00-08:00 UTC. London and New York follow exchange local time, including daylight saving.",
        "pkt": to_pkt(moment),
        "evidence": "calculated",
    }


def market_calendar(moment: datetime, asset_class: str) -> dict:
    moment = moment.astimezone(UTC)
    weekday = moment.weekday()
    if asset_class == "crypto":
        return {"open": True, "reason": "crypto calendar is treated as continuous", "evidence": "calculated", "holiday_calendar": "not_applicable"}
    if asset_class == "stock":
        day = moment.astimezone(NEW_YORK).date().isoformat()
        maintained = day.startswith("2025-") or day.startswith("2026-")
        if weekday >= 5:
            return {"open": False, "reason": "US cash session weekend", "evidence": "calculated", "holiday_calendar": "partial" if not maintained else "maintained"}
        if day in NYSE_HOLIDAYS:
            return {"open": False, "reason": "US cash session holiday", "evidence": "calculated", "holiday_calendar": "maintained"}
        local = moment.astimezone(NEW_YORK)
        opened = time(9, 30) <= local.time() < time(16, 0)
        return {
            "open": opened,
            "reason": "US cash session 09:30-16:00 America/New_York" if opened else "Outside US cash session",
            "evidence": "calculated",
            "holiday_calendar": "maintained" if maintained else "partial",
        }
    # Forex, metals, indices, and energy: Friday 22:00 UTC through Sunday 22:00 UTC.
    closed = False
    reason = "weekday session approximation"
    if weekday == 5:
        closed = True
        reason = "weekend closure approximation"
    elif weekday == 6 and moment.hour < 22:
        closed = True
        reason = "weekend closure approximation"
    elif weekday == 4 and moment.hour >= 22:
        closed = True
        reason = "Friday close approximation at 22:00 UTC"
    return {
        "open": not closed,
        "reason": reason,
        "evidence": "calculated",
        "holiday_calendar": "not_applied_until_broker_sessions_are_verified",
    }
