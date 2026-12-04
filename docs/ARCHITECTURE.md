# Architecture

LiquidityPro separates strategy decisions from execution.

```
Flutter Web / Android
        |
        |  REST, configurable base URL
        v
FastAPI
  market data adapters  ->  normalized candles
  strategy session      ->  BUY / SELL / WAITING / NO TRADE
  backtest and paper    ->  fills, costs, journal
  execution guard       ->  live order, or a recorded rejection
  Exness adapter        ->  signed REST, only with credentials
SQLite
```

## One strategy session

`StrategySession.update` accepts one closed candle at a time. Swings become visible only after their right-hand bars have closed. Higher-timeframe candles are eligible only when their close time is at or before the setup candle's close. Replaying a prefix of the same series produces the same decision as stopping there the first time.

`analyze` and `trace` are the only decision entry points. The backtest, paper book, replay service, and live-order preparation call them. They do not reimplement sweep or target rules.

## Data status

Every candle and decision carries a status: `live`, `delayed`, `historical`, `simulated`, `calculated`, `inferred`, or `unavailable`. A public Yahoo Finance feed supplies charts and paper prices when Exness is disconnected. Those prices stay labeled with the vendor symbol and are not executable. The seeded simulated series remains the fallback.

## Research versus production

Production configuration lives in `strategy_versions` with `environment=production`. An experiment stores a separate config. Promotion requires `approve: true` and writes a new version plus a promotion row. It does not enable automated trading.

## Execution

Live orders move through an explicit state machine. An Exness acknowledgement is `SUBMITTED` or later reconciled. It is not stored as `FILLED` until a confirmed operation is matched to a snapshot position. A timeout moves the order to `UNKNOWN` and does not send a second request.

Automated execution is a process flag. It is constructed as `False` and is not read back from the database.

## Clients

Flutter Web embeds Lightweight Charts and feeds it candles from `/api/charts/{instrument}`. Android uses a canvas candlestick painter on the same payload, because the JavaScript chart runtime is web-only. Both clients read the backend URL from `--dart-define=API_BASE` or from Settings.
