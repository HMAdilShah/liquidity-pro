# Strategy specification

Version `liquidity-sweep-1.0.0`.

The engine looks for a liquidity sweep that is reclaimed, followed by displacement and a market-structure shift that leaves a fair value gap, then a retracement into that gap. A wick through a level is only a watch event.

## Swings

A swing high at index `p` requires `swing_left` bars on the left whose highs are less than or equal to it, and `swing_right` bars on the right whose highs are strictly lower. It can be used only at index `p + swing_right`. Swing lows mirror this. Equal highs and equal lows cluster confirmed swings whose prices fall within `equal_tolerance_atr` times ATR.

## Sweep

Bullish: a closed bar trades strictly below an untouched sell-side pool that already existed. The reclaim level is the highest pool in the cluster broken by that bar. The sweep extreme is the lowest low until the close returns above the reclaim level, which must happen within `reclaim_bars`. Bearish setups mirror this around buy-side pools.

## Displacement and structure

A later bar must close in the setup direction, with body at least `displacement_body_atr` times ATR and close location at least `displacement_close_location`. In a high-volatility or expanding regime the body multiple is scaled by `high_vol_displacement_multiplier`. The close must break the last swing that was confirmed before that bar. The break is a CHoCH when it opposes the prior swing trend, otherwise a BOS.

## Fair value gap and order block

A bullish gap exists only after the displacement candle closes with its low above the high of the candle two bars earlier. The order block is the last opposing candle in the three bars before that displacement, and only when the gap exists. Retracement is a later bar that trades into the gap without closing through it and without taking the stop.

## Targets and score

The stop sits beyond the sweep extreme by the larger of `sl_buffer_atr` times ATR and one tick. TP1 is the nearest untouched opposing pool beyond `min_target_distance_atr`. If that pool pays less than `min_rr`, the setup is rejected. A farther pool is not promoted to TP1 to manufacture the ratio. TP2 and TP3 are the next untouched pools when they exist.

The score is a weighted checklist from 0 to 100. It is not a probability. Required gates can still reject a high score: missing higher-timeframe alignment, excessive spread, stale data, a closed market, high news risk, abnormal volatility, an intermediate untouched pool without strong displacement, or a score below `min_score`.

## Second-order liquidity

When another untouched pool sits beyond the swept level within `intermediate_pool_atr`, the setup is blocked unless displacement body reaches `strong_displacement_body_atr`. The note is labeled inferred. The engine does not claim to know stop or liquidation volume.

## No trade

`NO_TRADE` and `WAITING_FOR_CONFIRMATION` are normal outputs. The scanner does not rank an unqualified row as a trade.

## Position holding desk

See `docs/POSITION_HOLDING.md`. Daily EMA20 pullback in an EMA50/EMA200 trend, ATR structure stop, targets at 1R / 2R / 4R for multi-month holds. Manual only.
