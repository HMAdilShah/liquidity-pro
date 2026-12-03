"""What may remain after the first obvious liquidity pool is traded through.

This module does not claim to know stop or liquidation locations.
"""

from __future__ import annotations

from app.strategy.types import Pool


def analyze(
    *,
    direction: str,
    swept_price: float,
    pools: list[Pool],
    atr: float | None,
    intermediate_atr: float,
    displacement_body_atr: float | None,
    strong_body_atr: float,
) -> dict:
    if direction == "bullish":
        deeper = [pool for pool in pools if pool.side == "SSL" and not pool.swept and pool.price < swept_price]
        deeper.sort(key=lambda pool: pool.price, reverse=True)
        opposing = [pool for pool in pools if pool.side == "BSL" and not pool.swept and pool.price > swept_price]
        opposing.sort(key=lambda pool: pool.price)
    else:
        deeper = [pool for pool in pools if pool.side == "BSL" and not pool.swept and pool.price > swept_price]
        deeper.sort(key=lambda pool: pool.price)
        opposing = [pool for pool in pools if pool.side == "SSL" and not pool.swept and pool.price < swept_price]
        opposing.sort(key=lambda pool: pool.price, reverse=True)
    nearest = deeper[0] if deeper else None
    distance = None
    intermediate = False
    if nearest and atr and atr > 0:
        distance = abs(swept_price - nearest.price) / atr
        intermediate = distance <= intermediate_atr
    strong = displacement_body_atr is not None and displacement_body_atr >= strong_body_atr
    if nearest is None:
        interpretation = "No nearer untouched pool was found beyond the swept level. That is not proof the move is finished."
    elif intermediate and not strong:
        interpretation = "A closer untouched pool remains beyond the first sweep. The first event may be intermediate. This is an inference, not a located stop cluster."
    elif intermediate and strong:
        interpretation = "A closer untouched pool remains, and displacement was strong enough to pass the configured intermediate-liquidity rule. Continuation into that pool is still possible."
    else:
        interpretation = "The next untouched pool in the sweep direction is beyond the intermediate distance. It is a monitored zone, not an automatic order."
    return {
        "evidence": "inferred",
        "first_pool_price": swept_price,
        "deeper_pool": None if nearest is None else {"price": nearest.price, "source": nearest.source, "id": nearest.id},
        "distance_atr": distance,
        "intermediate": intermediate,
        "strong_displacement": strong,
        "blocks_signal": bool(intermediate and not strong),
        "next_opposing": None if not opposing else {"price": opposing[0].price, "source": opposing[0].source, "id": opposing[0].id},
        "interpretation": interpretation,
        "not_claimed": "Actual broker liquidation prices and retail stop volumes are unavailable.",
    }
