# User guide

1. Start the backend with `./scripts/run_backend.sh`.
2. Start Flutter Web, or open the Android build pointed at the computer's LAN IP.
3. The dashboard shows broker offline, simulated data, automation off, and how many qualified setups the scanner found.
4. Open Charts. XAUUSD M15 is the simulated fixture. The badge says SIMULATED. Entry, stop, and targets are drawn only when the strategy calculated them.
5. The scanner lists every registry symbol. Rows without data stay `NO TRADE`. A qualified row is a BUY or SELL from the shared engine, still on simulated data until Exness is connected.
6. Liquidity shows calculated pools and an inferred forced-buy / forced-sell watch. Those zones do not send orders.
7. Replay accepts a UTC timestamp. A time before the scripted retracement does not show the later BUY.
8. Backtests and paper cycles state their fill assumptions. Paper rows land in the journal and are labeled simulated. Backtests stay on the analytics page.
9. Research can create an experiment and a sensitivity table. Leave the approval switch off to keep production unchanged.
10. Broker reports whether credentials are saved. Discover marks a symbol executable only when the account's instrument list returns it.
11. Risk shows the 0.5 percent default and the kill switch. Engaging the kill switch blocks new live orders.
12. Settings stores the four Exness values on this computer. The boxes clear after save, and the API does not send the values back. Leave them empty to keep using backtests, replay, and paper trading.
13. News, positioning, and the order book remain unavailable until a real feed is configured. They do not display placeholder numbers.
