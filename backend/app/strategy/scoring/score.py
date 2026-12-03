"""Weighted checklist. The total is not a win probability."""

from __future__ import annotations

WEIGHTS = {
    "sweep": 15.0,
    "reclaim": 10.0,
    "displacement": 15.0,
    "mss": 15.0,
    "fvg": 10.0,
    "htf": 10.0,
    "target": 10.0,
    "regime": 5.0,
    "session": 5.0,
    "spread": 3.0,
    "news": 2.0,
}


def combine(components: dict[str, float]) -> dict:
    weighted = 0.0
    detail = {}
    for name, weight in WEIGHTS.items():
        raw = max(0.0, min(100.0, float(components.get(name, 0.0))))
        weighted += raw * weight
        detail[name] = {"score": round(raw, 2), "weight": weight}
    total = weighted / 100.0
    return {
        "total": round(total, 2),
        "components": detail,
        "is_probability": False,
        "interpretation": "Weighted rules checklist. Not a calibrated probability of profit.",
        "evidence": "calculated",
    }
