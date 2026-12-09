# LiquidityPro: Cursor handoff

Start from this local project folder: `/Users/adil/Downloads/liquidity-pro-main`. Read this handoff and inspect the current code before making changes. This folder contains the latest deployed work, but it has no `.git` directory; the recent changes have not been pushed to GitHub. Do not reclone over this folder or assume GitHub has these updates.

Live web app: <https://liquidity-pro-live.vercel.app>

## What the project is

LiquidityPro is a manual-trading workstation for Exness-listed instruments. It scans forex, metals, crypto, indices, energy, and other supported markets, then shows BUY/SELL tickets with Entry, SL, TP1, TP2, and TP3 when a setup passes the desk rules. The user copies levels into the broker manually. The published observer does not send broker orders.

The current production web path is a Flutter web client backed by JavaScript in `site/lib/observer.js`, served through the `site/api/` routes and service worker. `frontend/lib/` contains the Flutter UI; `frontend/web/index.html` contains the web audio bridge. The repository also contains a Python/FastAPI architecture described in `README.md` and `docs/`; verify which path is active before changing or relying on it, because those docs do not fully describe the deployed Vercel observer.

Market prices are public-feed prices, chiefly Yahoo Finance with TradingView price alignment for display. They are not Exness quotes. The app must label stale/unavailable data and must never imply that public prices guarantee an executable broker fill.

## Current signal behavior

- The established Liquidity Ready strategy uses 15-minute bars. It finds a previously confirmed swing liquidity pool, a sweep and reclaim, then requires filters and a next-bar hold. Ready signals pass freshness, historical sample, win-rate, risk, reward-to-risk, and late-entry gates.
- Ready tickets expire. A setup that has already reached TP1 or moved too far from entry should not be presented as a fresh Ready ticket.
- “Behind ready” includes held setups. Its cards show BUY SETUP/SELL SETUP, list levels that can be copied, and sort newest first.
- “Early Entry Watch” is separate from Ready. It may show a small, unconfirmed candidate after a live candle sweeps and reclaims a known pool. It retains the desk quality/risk/reward/late-price checks, is not included in Ready win-rate statistics, and still needs the established confirmation before scaling up.
- Full Ready alerts use the selected alarm; Early Entry Watch uses a short beep. Clicking/copying acknowledges Ready alerts. Sound may require one user interaction to unlock browser audio.

Important current files:

- `site/lib/observer.js` — public-feed loading, liquidity sweep/reclaim plan, ready gates, early live-candle watch, historical track records, and API response construction.
- `frontend/lib/features/home_page.dart` — five-second polling, Ready/Behind ready/Early Entry UI, card copying, sound scheduling, and chart loading.
- `frontend/lib/notifications/browser_notice_web.dart` — Flutter to browser audio/notification bridge.
- `frontend/web/index.html` — Web Audio sound generation and service-worker bridge.
- `site/sw.v23.js` — service-worker alerts and background polling.
- `scripts/build_release.sh` — builds Flutter web into `site/` while preserving the observer and API routes.

## Main issue to solve first: audio precedes the visible signal

The user reports that the signal sound plays before the signal card appears, and the card often arrives late. In `HomePage._load()` (`frontend/lib/features/home_page.dart`), `_noticeReady(tradeRows)` and `_noticeEarlyEntries(tradeRows)` currently run before `_archiveSignals`, the optional chart API request, and the final `setState()` that puts the new board on screen. This can make the sound lead the visible card by the time spent on those later steps. Confirm this with timing instrumentation before changing the flow.

The UI polls every five seconds, but Home avoids starting another full-universe scan for 16 seconds. The Vercel all-desk endpoint can return a partial scan after its wait window, and `_load()` may then wait for a chart response before updating the list. Measure these stages separately; do not assume the alert sound itself is the only latency source.

## Requested work

Prioritize timely, correctly rendered signals while preserving the existing Ready quality gates:

1. Instrument the pipeline with timestamps/IDs: setup candle time, candle close/available time, data quote time, API response received, Flutter state updated, first rendered frame containing the card, and sound played. Make it possible to tell scan delay from UI/chart delay.
2. Change the UI update order so new signal cards are committed and rendered as soon as the board response arrives. Load or refresh the chart independently so it cannot hold the Ready list behind it.
3. Play the sound only after the matching signal is visible in a rendered frame. Associate sound/notifications with the signal ID, deduplicate service-worker and Flutter sounds, and avoid playing a stale alert after its row has expired or disappeared.
4. Keep the long Ready alarm and short Early Entry beep distinct. Preserve the browser audio-unlock behavior and make the UI status clear if sound is blocked.
5. Keep rejecting stale or already-achieved entries. Show a useful received/confirmed time and a clear late/expired reason instead of silently making a historical setup look new.
6. Keep the experimental live-candle sweep watch separate from confirmed Ready. Do not silently relax sample, WR, risk, RR, freshness, or late-entry gates to increase signal count.
7. Use the current backtest/replay implementation to compare before/after per-desk WR, closed sample, TP/SL outcomes, profit factor, and realized R multiples when available. Do not claim the win rate is preserved without a measured comparison. State limits from public feeds, spread/slippage, missing symbols, and small samples.
8. Keep broker execution manual and disabled unless the user explicitly requests a separate execution change.

## Other worthwhile improvements after the latency fix

- Add an end-to-end latency panel/log that distinguishes setup time, candle-close time, API time, render time, and sound time.
- Add a visible feed freshness indicator per symbol and prevent an old quote from being used to label a signal timely.
- Keep the mobile layout and the all-symbol scan responsive by separating chart refreshes from ticket-list refreshes and avoiding duplicate market-data fan-out.
- Add a reproducible replay for missed-signal reports (symbol, timeframe, approximate time, screenshot/price) so a change can be evaluated against the exact event.
- Update README/docs after verifying which backend path is actually deployed; the current README architecture and Vercel JavaScript observer are not fully aligned.

## Done criteria

- A Ready or Early Entry sound never plays before its matching card has rendered.
- A card shows a truthful signal/receive time and is not presented as fresh after its valid entry window.
- A replay of a reported missed move explains whether it was not detected, filtered, stale, or delayed in rendering.
- Existing Ready gates remain unchanged unless a measured backtest justifies a separately reviewed strategy change.
- Report the build and replay/backtest evidence, sample size, and any remaining latency/data-feed limitation.
