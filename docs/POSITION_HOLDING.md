# Position holding desk

Manual observer desk for multi-month holds. You place every trade. Nothing is sent to a broker.

## Horizon

About **3–6 months**. Signals use **daily** Yahoo Finance bars (not Exness quotes).

## Setup rules

1. **Trend filter**
   - Long: EMA50 above EMA200, price above EMA200, EMA20 still near/above EMA50.
   - Short: mirror of the above.
2. **Pullback**
   - Within the last ~8 daily bars, price tagged EMA20.
3. **Trigger**
   - Confirmation candle closes back through EMA20 in the trend direction (bullish close for longs, bearish for shorts).
4. **Freshness**
   - Ready only while the confirmation candle is among the last 3 closed daily bars (about 3 days on the Ready list).

## Risk and targets

| Level | Rule |
| --- | --- |
| Entry | Confirmation daily close |
| Stop | Pullback extreme with ATR cushion, capped near 1.6–2.4 ATR / ~3.5% |
| TP1 | **1R** — first scale-out |
| TP2 | **2R** — second scale-out |
| TP3 | **4R** — runner for the multi-month hold |

Trail option (same as other desks): after TP1, move stop to break-even; after TP2, move stop to TP1 and leave a runner for TP3.

## Planning checklist

1. Confirm daily EMA50/EMA200 trend before size.
2. Copy Entry / SL / TP1 / TP2 / TP3 from the ticket.
3. Place the order yourself at the broker.
4. Scale out at TP1 and TP2; keep a reduced size for TP3.
5. Do not treat the backtest win rate as a guarantee — it is a public-price research sample.

## Backtest note

Track record and desk comparison for this style use about **two years of daily** Yahoo Finance bars. Win rate is TP1-before-stop (with half/half trailing accounting when targets are trailed), same accounting family as the other desks.
