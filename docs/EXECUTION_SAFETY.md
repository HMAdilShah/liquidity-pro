# Execution safety

Automated execution is constructed as off in `RuntimeState` and is not loaded from SQLite or the environment. `POST /api/execution/arm` turns it on for the current process only. A restart creates a new runtime and returns to off.

Before a live order is submitted, the guard rejects it when any of these are true:

- the instrument is not `broker_verified` and executable
- contract specifications are not verified
- the price status is not `live`, or the price is stale
- spread is missing or wider than the configured maximum
- risk per trade is above the maximum, which cannot be set above 2 percent
- the daily loss limit is reached
- the open-position cap is reached
- an equivalent order is already working
- the kill switch is on
- an automated intent arrives while automation is off
- the strategy version is not an approved production version

The default risk is 0.5 percent per trade and 2 percent daily loss. Updates cannot enable martingale or persist automation. Volume is checked against minimum, maximum, and step. Size calculations round down.

Paper trading is a separate type. Its cycle does not receive a broker client, and each stored paper order records `broker_submitted: false`. A market paper order uses the latest public quote only when that quote is live or delayed. It does not call Exness.

If a broker call fails after the order is marked submitted, the state becomes `UNKNOWN`. The same request is not sent again. Reconciliation uses operation status: `pending` stays submitted, `rejected` or `failed` is rejected, and `confirmed` becomes filled only when the snapshot shows the position.
