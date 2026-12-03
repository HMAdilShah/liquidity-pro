# Backtesting methodology

The backtest walks closed candles through `StrategySession`. When the session returns BUY or SELL, the fill model uses that decision's entry, stop, and targets.

## Fill assumptions

- The limit price was known at the prior close. The signal bar fills at the strategy entry when it trades there without trading through the stop.
- A gap through the stop cancels the fill.
- Take-profit is not booked on the entry bar.
- On a later bar, a gap beyond the stop fills at the open. Otherwise the stop fills at the stop, with configured slippage against the position.
- If the same later bar touches the stop and a target, the stop is filled and the target is not. This is the conservative path when tick data is absent.
- Spread is applied half on each side of the entry. Commission is charged on entry and exit when configured. Swap is zero unless a financing rate is supplied, and the report says so.

## Metrics

Reports include trade counts, win rate, profit factor, net and gross profit, average win and loss, expectancy, max drawdown, and average R when exits exist. Profit factor is null when there are no losses, not infinity. Sharpe and Sortino are omitted until a longer daily equity sample exists. `is_proof_of_future_profit` is always false.

## Research splits

`/api/research/sensitivity` reruns the shared engine across parameter values and across a half-sample split. A sign change between in-sample and out-of-sample expectancy is reported as a warning. The route does not write the production strategy.

Position size on an unverified instrument is a research assumption and is marked `live_allowed: false`.
