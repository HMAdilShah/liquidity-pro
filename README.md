# LiquidityPro

LiquidityPro is a personal trading workstation for liquidity-sweep research, replay, backtesting, paper trading, and optional broker execution.

The strategy is one shared engine. Live analysis, historical replay, backtests, paper trading, and live-order preparation all call it. Execution differences, such as spread and slippage, are recorded separately.

## What works in this build

- FastAPI backend with SQLite, SQLAlchemy, and Alembic.
- A causal liquidity-sweep engine: swings, liquidity, sweep and reclaim, displacement, market-structure shift, fair value gap, order block, targets, score, and no-trade reasons.
- Historical replay that ignores candles which had not opened, and higher-timeframe candles which had not closed.
- Event-driven backtests and paper trading. Paper trading never submits a broker order.
- Risk limits, a kill switch, and an in-memory automated-execution switch that returns to off on every process start.
- An Exness adapter for the documented Trader API. It stays disconnected until credentials are present.
- Flutter Web and Android UI. Charts on the web use TradingView Lightweight Charts. Android draws the same backend payload with a native candlestick view.

## What is not live data

Without Exness credentials the workstation still runs. A public Yahoo Finance feed supplies charts and paper prices, labeled with the vendor symbol. Gold is COMEX futures `GC=F`, not an Exness spot quote. If that feed is unreachable, the chart falls back to a labeled simulated fixture. Paper orders are never sent to a broker, and a missing or stale quote is rejected instead of filled with an invented price.

Stocks and other unverified symbols are listed as candidates and are **not executable**. Macro, positioning, and order-book panels stay unavailable rather than showing estimated values.

## Run the backend

From the repository root, on macOS or Linux:

```bash
python3 -m venv backend/.venv
source backend/.venv/bin/activate
pip install -r backend/requirements.txt
cp .env.example .env
./scripts/run_backend.sh
```

The API listens on `0.0.0.0:8741`.

```bash
cd backend && .venv/bin/pytest
```

## Run Flutter Web

```bash
cd frontend
flutter pub get
flutter run -d web-server --web-hostname 0.0.0.0 --web-port 8742 --dart-define=API_BASE=http://127.0.0.1:8741
```

Open the printed web address. The chart page loads XAUUSD from the backend.

## Android app

The published web desk does not ship an APK. To build a local Android shell yourself (not for hosting under `site/`):

```bash
./scripts/build_release.sh
```

The APK is written only to `frontend/build/app/outputs/flutter-apk/app-release.apk`. Android needs the SDK and accepted licenses. The shell loads the published private desk, so an installed copy receives dashboard updates without reinstalling.

## GitHub Pages (https://hmadilshah.github.io/liquidity-pro-webapp/)

The `site/` build publishes to the public `HMAdilShah/liquidity-pro-webapp` project site. On `github.io`, the service worker runs the desk API locally (Yahoo + Pages-only read relay) with stale-while-revalidate caching and a hard Yahoo concurrency gate. Sharp 8s alerts stay on that local API — no private Grok proxy required.

1. Keep the **public** repository `HMAdilShah/liquidity-pro-webapp` with Pages enabled (GitHub Actions).
2. Run:

```bash
./scripts/build_release.sh
./scripts/deploy_github_pages.sh
```

Primary always-on desk remains https://liquidity-pro-785a.apps.grok.bot.

## Install on Mac

Open the published desk in Chrome or Edge and choose **Install on Mac** in Settings. When the browser does not show its native install prompt, use the install icon in the address bar. In Safari, choose **File → Add to Dock**. This creates a standalone Mac app window backed by the same private web desk; sign-in and updates remain managed by the published app.

## Exness

The published observer only scans **Exness-listed** symbols (allowlist in `site/lib/observer.js`). Yahoo Finance supplies public mirror prices — never the Exness quote — and symbols Exness does not list (for example TRXUSD) are excluded from ready trades and alerts. Ready tickets also need a live quote, enough closed sample, win rate **58%+** (Trendline **62%+**), RR ≥ 1.2, and a tight stop.

Copy the gateway host from the DNS widget in Exness Key Management into `EXNESS_GATEWAY_URL`. Add the API key, account id, and Ed25519 private key to `.env`. Do not commit that file. Discovery will mark an instrument executable only when the account's instrument list returns it.

Automated execution stays off after every restart. Arm it only from the API `POST /api/execution/arm`, and only for that process.

## Docs

See `docs/` for architecture, the strategy rules (including position holding), backtest assumptions, execution safety, data sources, and the user guide.
