# Data sources

| Source | Status in this build | Notes |
| --- | --- | --- |
| Exness Trader API candles, ticks, account, orders | Implemented, inactive | Requires the four environment values in `.env.example`. Nothing is queried at startup. |
| Yahoo Finance public chart | Active when the host can reach Yahoo | XAUUSD maps to COMEX gold futures `GC=F`. XAUUSD247 uses live Pax Gold bars shifted onto the COMEX gold level (so weekend prices sit near Exness gold, not raw PAXG); still not the Exness SPO quote. Majors use Yahoo FX (`EURUSD=X`, …), crypto uses Yahoo crypto (`BTC-USD`, …), oils/indices use the matching Yahoo futures or index symbols. A quote younger than 180 seconds is `live`, younger than 30 minutes is `delayed`, and older quotes are `stale`. Stale or missing quotes do not create a paper fill. These rows are `yahoo_finance` and are not executable. |
| Simulated fixture | Fallback for XAUUSD, EURUSD, BTCUSD | Deterministic development prices. The gold series is the strategy test path with its quiet base joined to the scripted move, then shifted by 2550. Labeled `simulated` / `simulated_fixture`. Not a market quote. Restarting the API refreshes these rows and leaves any other source untouched. Charts prefer a non-simulated source when both exist. |
| Instrument candidates | Registry only | XAGUSD, copper, indices, energy, and the listed stocks are unverified and not executable. |
| CFTC COT, ETF flows, funding, liquidations | Unavailable | No values are estimated. COT would not be shown as real time even after a file import. |
| Economic calendar | Unavailable | Forecast and actual fields are empty. |
| Order book | Unavailable | Exness tick and event streams are not a full book. Cancellations are not inferred. |

Session labels use a documented calendar: Asia 00:00–08:00 UTC, London 08:00–16:30 Europe/London, New York 08:00–17:00 America/New_York. Forex, metals, indices, and energy use a Friday 22:00 UTC to Sunday 22:00 UTC closure approximation until broker `trade_sessions` replace it. US cash equities use 09:30–16:00 America/New_York plus a maintained holiday list for 2025 and 2026. Crypto is treated as continuous. Pakistan time is Asia/Karachi and is attached to decisions as `pkt`.

Broker condition fields that are actually returned (`volume_min`, `volume_max`, `volume_step`, `point_digits`, `contract_size`, sessions, swaps) replace research assumptions only after discovery. Research assumptions for the three fixture symbols are labeled `research_assumption` and cannot size a live order.

Gaps between stored candles are reported by the chart payload. Weekend gaps in the approximation window are not flagged as missing bars.
