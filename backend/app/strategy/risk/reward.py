"""Targets from opposing liquidity. Missing targets are not invented."""

from __future__ import annotations

from app.strategy.types import Pool


def opposing_targets(
    *,
    direction: str,
    entry: float,
    stop: float,
    pools: list[Pool],
    min_rr: float,
    min_distance: float,
) -> dict:
    risk = abs(entry - stop)
    if risk <= 0:
        return {"ok": False, "code": "POOR_RR", "message": "Stop distance is zero.", "targets": []}
    if direction == "bullish":
        candidates = [pool for pool in pools if pool.side == "BSL" and not pool.swept and not pool.invalidated and pool.price >= entry + min_distance]
        candidates.sort(key=lambda pool: pool.price)
    else:
        candidates = [pool for pool in pools if pool.side == "SSL" and not pool.swept and not pool.invalidated and pool.price <= entry - min_distance]
        candidates.sort(key=lambda pool: pool.price, reverse=True)
    if not candidates:
        return {
            "ok": False,
            "code": "NO_TARGET",
            "message": "No untouched opposing liquidity target beyond the minimum distance.",
            "targets": [],
            "risk_price": risk,
        }
    selected = []
    for pool in candidates[:3]:
        reward = abs(pool.price - entry)
        selected.append(
            {
                "price": pool.price,
                "source": pool.source,
                "pool_id": pool.id,
                "rr": reward / risk,
                "evidence": "calculated",
            }
        )
    first = selected[0]
    if first["rr"] + 1e-9 < min_rr:
        return {
            "ok": False,
            "code": "POOR_RR",
            "message": f"Nearest opposing liquidity pays {first['rr']:.2f}R, below the minimum {min_rr:.2f}R. The target was not moved farther to force a pass.",
            "targets": selected,
            "risk_price": risk,
        }
    return {"ok": True, "code": None, "message": "Targets are untouched opposing liquidity.", "targets": selected, "risk_price": risk}
