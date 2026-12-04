# User guide

1. Start the backend with `./scripts/run_backend.sh`.
2. Start Flutter Web, or open the Android build pointed at the computer's LAN IP.
3. The dashboard shows broker offline, the public-feed status, automation off, and how many qualified setups the scanner found. Exness can stay disconnected.
4. Open Charts. When Yahoo Finance answers, XAUUSD M15 is COMEX gold futures `GC=F`, labeled with that source. It is not an Exness spot price. Entry, stop, and targets are drawn only when the strategy calculated them.
5. The scanner lists every registry symbol. Rows without data stay `NO TRADE`. A qualified row is a BUY or SELL from the shared engine.
6. Liquidity shows calculated pools and an inferred forced-buy / forced-sell watch. Those zones do not send orders.
7. Replay accepts a UTC timestamp. Leave it empty to use the newest stored candle. A time before the scripted retracement does not show the later BUY on the simulated fixture.
8. Paper trading can buy or sell at the latest public price. The fill records `broker_submitted: false` and is never sent to a broker. A stale or missing quote is rejected instead of inventing a price. The stored-candle cycle still runs when you want the strategy path. Backtests stay on the analytics page.
9. Research can create an experiment and a sensitivity table. Leave the approval switch off to keep production unchanged.
10. Broker reports whether credentials are saved. Discover marks a symbol executable only when the account's instrument list returns it.
11. Risk shows the 0.5 percent default and the kill switch. Engaging the kill switch blocks new live orders.
12. Settings stores the four Exness values on this computer. The boxes clear after save, and the API does not send the values back. Leave them empty to keep using backtests, replay, and paper trading.
13. News, positioning, and the order book remain unavailable until a real feed is configured. They do not display placeholder numbers.
