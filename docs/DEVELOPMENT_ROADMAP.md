# Development roadmap

This repository is the first working workstation, not a claim that every feed in the original brief is already live.

## In place

Shared strategy engine and tests, instrument registry, simulated fixture, chart API, scanner, replay, backtest, paper trading, journal, research promotion, risk guard, order state machine, Exness signed client, Flutter Web and Android shells.

## Next, and what blocks it

- Live XAUUSD candles and ticks: Exness API key, account id, gateway URL from the DNS widget, and the Ed25519 private key. After discovery, only returned symbols become executable.
- WebSocket ticks and transaction reconciliation: same credentials, plus handling the documented warning that the socket does not replay missed events. Rest snapshot remains the recovery path.
- Verified contract specs and live position size: instrument conditions from the account. Research assumptions stay blocked for live orders.
- Economic calendar and COT: a lawful file or free source, stored with publication time and delay. No estimated prints.
- Order book: only if a real depth feed exists. The current Exness surface does not provide one here.
- Walk-forward on multi-year broker history: the sensitivity route exists; a short fixture cannot support a promotion by itself.
- Android store signing: `flutter build apk` produces a release APK signed with the debug keystore so it can be installed for development. A private release keystore is still required before any store upload, and it must not be committed.

Machine-learning entries are intentionally absent. The live decision path stays the versioned rule set.
