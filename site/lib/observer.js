const FEEDS = {
  XAUUSD: { vendor: "GC=F", note: "COMEX gold futures via Yahoo Finance. Not an Exness spot quote." },
  XAGUSD: { vendor: "SI=F", note: "COMEX silver futures via Yahoo Finance. Not an Exness spot quote." },
  XCUUSD: { vendor: "HG=F", note: "COMEX copper futures via Yahoo Finance. Not an Exness spot quote." },
  EURUSD: { vendor: "EURUSD=X", note: "Yahoo Finance currency rate. Not an Exness tradable quote." },
  GBPUSD: { vendor: "GBPUSD=X", note: "Yahoo Finance currency rate. Not an Exness tradable quote." },
  USDJPY: { vendor: "USDJPY=X", note: "Yahoo Finance currency rate. Not an Exness tradable quote." },
  BTCUSD: { vendor: "BTC-USD", note: "Yahoo Finance BTC-USD. Not an Exness crypto CFD." },
  USOIL: { vendor: "CL=F", note: "NYMEX crude futures via Yahoo Finance. Not an Exness USOIL quote." },
  US500: { vendor: "^GSPC", note: "S&P 500 index via Yahoo Finance. Not an Exness US500 CFD." },
};

const HEADERS = { "cache-control": "no-store" };

export async function handle(request) {
  const url = new URL(request.url);
  const parts = url.pathname.split("/").filter(Boolean);
  const api = parts[0] === "api" ? parts.slice(1) : parts;
  try {
    if (api[0] === "health") return json({ status: "ok", service: "liquiditypro", automated_execution: false, orders_sent: false });
    if (api[0] === "dashboard") return json(await dashboard());
    if (api[0] === "alerts") return json(await alerts());
    if (api[0] === "observer" && api[1]) return json(await chart(decodeURIComponent(api[1]), url.searchParams.get("timeframe") || "M15"));
    if (api[0] === "observer") return json(await board());
    if (api[0] === "charts" && api[1]) return json(await chart(decodeURIComponent(api[1]), url.searchParams.get("timeframe") || "M15"));
    if (api[0] === "scanner") return json(await scanner());
    if (request.method === "POST" && api[0] === "backtests") {
      const body = await request.json().catch(() => ({}));
      return json(await runBacktest(body || {}));
    }
    return json({ detail: "Not found" }, 404);
  } catch (error) {
    return json({ detail: "The public prices could not be read.", orders_sent: false }, 502);
  }
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...HEADERS } });
}

async function board() {
  const rows = [];
  for (const id of Object.keys(FEEDS)) {
    rows.push(await rowFor(id));
  }
  rows.sort((a, b) => rank(b) - rank(a) || a.instrument_id.localeCompare(b.instrument_id));
  const ready = rows.filter((row) => (row.action === "BUY" || row.action === "SELL") && row.fresh);
  const follow = ready[0] ? { ...ready[0], headline: `Follow ${ready[0].action} ${ready[0].instrument_id}` } : null;
  const marked = rows.filter((row) => row.entry != null && row.stop != null);
  const drawn = follow || (marked[0] ? { ...marked[0], headline: `${marked[0].instrument_id} plan` } : null);
  return {
    manual: true,
    orders_sent: false,
    title: "Live observer",
    instruction: "You place every trade. This observer watches the public prices, draws the plan, and never sends an order.",
    qualified: ready.length,
    follow,
    drawn,
    ready,
    rows,
    record: sumRecords(rows),
  };
}

async function dashboard() {
  const view = await board();
  return {
    broker: { connected: false, provider: "exness", reason: "The published observer does not send broker orders." },
    data_feed: { status: "live", source: "yahoo_finance", live: true, broker: "not_exness", note: "Public prices from Yahoo Finance. Not an Exness quote." },
    automated_execution: false,
    orders_sent: false,
    kill_switch: false,
    qualified: view.qualified,
    follow: view.follow,
    drawn: view.drawn,
    ready: view.ready,
    instruction: view.instruction,
    macro: { status: "unavailable", reason: "No macroeconomic feed is configured." },
    positioning: { status: "unavailable", reason: "No positioning feed is configured." },
    order_book: { status: "unavailable", reason: "No order-book feed is connected." },
  };
}

async function alerts() {
  const view = await board();
  const notices = view.rows
    .filter((row) => row.entry != null && row.stop != null)
    .map((row) => ({
      id: `${row.instrument_id}:${row.action}:${row.setup_time || row.candle_time}`,
      type: `signal_${String(row.action).toLowerCase()}`,
      instrument_id: row.instrument_id,
      action: row.action,
      message: row.plan,
      entry: row.entry,
      stop: row.stop,
      tp1: row.tp1,
      tp2: row.tp2,
      tp3: row.tp3,
      appeared_at: row.setup_time || row.candle_time,
      appeared_pkt: row.signal_pkt,
      appeared_label: row.signal_label,
      signal_label: row.candle_label,
      data_status: row.data_status,
      created_at: row.candle_time,
    }));
  return { alerts: notices };
}

async function chart(id, timeframe) {
  if (!Object.hasOwn(FEEDS, id)) {
    return { detail: "That symbol is not on the live observer.", manual: true, orders_sent: false };
  }
  const loaded = await load(id);
  const decision = plan(loaded.bars);
  const shown = loaded.bars.slice(-96);
  const quote = {
    instrument_id: id,
    vendor_symbol: FEEDS[id].vendor,
    price: loaded.price,
    status: loaded.status,
    note: FEEDS[id].note,
    source: "yahoo_finance",
  };
  return {
    manual: true,
    orders_sent: false,
    instrument_id: id,
    timeframe,
    data_status: loaded.status,
    source: "yahoo_finance",
    instruction: decision.plan,
    quote,
    candles: shown.map((bar) => ({ time: bar.time, open: bar.open, high: bar.high, low: bar.low, close: bar.close, volume: bar.volume })),
    decision: {
      ...decision,
      liquidity: [],
      fvgs: [],
      order_blocks: [],
      markers: [],
    },
  };
}

async function rowFor(id) {
  const loaded = await load(id);
  const decision = plan(loaded.bars);
  const fresh = loaded.status === "live" || loaded.status === "delayed";
  return {
    instrument_id: id,
    display_name: id,
    action: decision.action,
    entry: decision.entry,
    stop: decision.stop,
    tp1: decision.tp1,
    tp2: decision.tp2,
    tp3: decision.tp3,
    rr1: decision.rr1,
    score: decision.score,
    data_status: loaded.status,
    source: "yahoo_finance",
    data_timestamp: decision.data_timestamp,
    candle_time: decision.data_timestamp,
    candle_pkt: decision.signal_pkt,
    candle_label: decision.signal_label,
    setup_time: decision.setup_time,
    signal_pkt: decision.signal_pkt,
    signal_label: decision.signal_label,
    price: loaded.price,
    quote_status: loaded.status,
    vendor_symbol: FEEDS[id].vendor,
    age_seconds: loaded.ageSeconds,
    note: FEEDS[id].note,
    fresh,
    plan: fresh ? decision.plan : `The public price is not fresh, so this is not a live entry. ${decision.plan}`,
    record: trackRecord(loaded.bars),
    orders_sent: false,
  };
}

function sumRecords(rows) {
  const total = { sl: 0, tp: 0, tp1: 0, tp2: 0, tp3: 0, open: 0 };
  for (const row of rows) {
    const record = row.record || {};
    for (const key of Object.keys(total)) total[key] += record[key] || 0;
  }
  return total;
}

function rank(row) {
  const action = row.action === "BUY" || row.action === "SELL" ? 3 : row.action === "WAITING_FOR_CONFIRMATION" ? 2 : 0;
  return action * 10 + (row.tp1 == null ? 0 : 1) + (row.fresh ? 1 : 0);
}

const cache = new Map();

async function scanner() {
  const view = await board();
  const results = view.rows.map((row) => ({
    instrument_id: row.instrument_id,
    display_name: row.instrument_id,
    asset_class: "public",
    action: row.action,
    data_status: row.data_status,
    qualified: row.action === "BUY" || row.action === "SELL",
    score: row.score,
    entry: row.entry,
    stop: row.stop,
    tp1: row.tp1,
    rr1: row.rr1,
    reason: row.plan,
    executable: false,
  }));
  return { results, qualified: view.qualified, note: "Unqualified rows are not ranked as trades. No order is sent." };
}

async function load(id) {
  const cached = cache.get(id);
  if (cached && Date.now() - cached.at < 20000) return cached.value;
  const vendor = FEEDS[id].vendor;
  const response = await fetch(`https://query1.finance.yahoo.com/v8/finance/chart/${encodeURIComponent(vendor)}?interval=15m&range=5d`, {
    headers: { "user-agent": "LiquidityPro/0.1" },
  });
  if (!response.ok) {
    const empty = { bars: [], price: null, status: "unavailable", ageSeconds: null };
    cache.set(id, { at: Date.now(), value: empty });
    return empty;
  }
  const payload = await response.json();
  const result = payload.chart && payload.chart.result && payload.chart.result[0];
  if (!result || !result.timestamp) return { bars: [], price: null, status: "unavailable", ageSeconds: null };
  const quote = (result.indicators.quote && result.indicators.quote[0]) || {};
  const raw = [];
  result.timestamp.forEach((stamp, index) => {
    const open = quote.open && quote.open[index];
    const high = quote.high && quote.high[index];
    const low = quote.low && quote.low[index];
    const close = quote.close && quote.close[index];
    if ([open, high, low, close].some((value) => value == null || !Number.isFinite(value))) return;
    raw.push({ time: stamp, open, high, low, close, volume: (quote.volume && quote.volume[index]) || 0 });
  });
  const bars = floor(raw, 15 * 60);
  const meta = result.meta || {};
  const market = meta.regularMarketTime || 0;
  const age = market ? Math.max(0, Math.floor(Date.now() / 1000 - market)) : null;
  const price = Number.isFinite(meta.regularMarketPrice) ? meta.regularMarketPrice : bars.length ? bars[bars.length - 1].close : null;
  let status = "unavailable";
  if (price != null && age != null) status = age <= 120 ? "live" : age <= 20 * 60 ? "delayed" : "stale";
  const value = { bars, price, status, ageSeconds: age };
  cache.set(id, { at: Date.now(), value });
  return value;
}

function floor(bars, seconds) {
  const buckets = new Map();
  for (const bar of bars) {
    const key = bar.time - (bar.time % seconds);
    const current = buckets.get(key);
    if (!current) {
      buckets.set(key, { ...bar, time: new Date(key * 1000).toISOString() });
      continue;
    }
    current.high = Math.max(current.high, bar.high);
    current.low = Math.min(current.low, bar.low);
    current.close = bar.close;
    current.volume += bar.volume || 0;
  }
  return [...buckets.keys()].sort((a, b) => a - b).map((key) => buckets.get(key));
}

function plan(bars) {
  const empty = base("NO_TRADE", null, "No confirmed liquidity sweep.");
  if (bars.length < 20) return empty;
  const closed = bars.slice(0, -1);
  const last = closed[closed.length - 1];
  const atr = averageRange(closed);
  const pools = swings(closed, atr);
  let setup = null;
  for (let index = 5; index < closed.length; index += 1) {
    const bar = closed[index];
    for (const pool of pools) {
      if (pool.index >= index || index - pool.index > 48) continue;
      if (pool.side === "BSL" && bar.high > pool.price && bar.close < pool.price) {
        setup = { direction: "bearish", pool: pool.price, extreme: bar.high, index, time: bar.time };
      }
      if (pool.side === "SSL" && bar.low < pool.price && bar.close > pool.price) {
        setup = { direction: "bullish", pool: pool.price, extreme: bar.low, index, time: bar.time };
      }
    }
  }
  if (!setup) return { ...empty, data_timestamp: last.time, setup_time: null, ...times(last.time) };
  const buffer = Math.max(atr * 0.1, tick(last.close));
  const entry = setup.pool;
  const stop = setup.direction === "bullish" ? setup.extreme - buffer : setup.extreme + buffer;
  const risk = Math.abs(entry - stop);
  const targets = opposing(pools, setup.direction, entry, risk);
  const recent = closed.length - 1 - setup.index <= 8;
  const action = recent ? "WAITING_FOR_CONFIRMATION" : "NO_TRADE";
  const name = setup.direction === "bullish" ? "Bullish" : "Bearish";
  const text = action === "WAITING_FOR_CONFIRMATION"
    ? `${name} plan is forming. Entry, SL, and targets are drawn. Wait for a buy or sell before you enter.`
    : "The sweep is no longer fresh. No trade.";
  return {
    action,
    instrument_id: null,
    entry: action === "NO_TRADE" ? null : entry,
    stop: action === "NO_TRADE" ? null : stop,
    tp1: action === "NO_TRADE" ? null : targets[0] || null,
    tp2: action === "NO_TRADE" ? null : targets[1] || null,
    tp3: action === "NO_TRADE" ? null : targets[2] || null,
    rr1: action === "NO_TRADE" || !targets[0] || risk === 0 ? null : Math.abs(targets[0] - entry) / risk,
    score: null,
    score_is_probability: false,
    data_timestamp: last.time,
    data_status: "delayed",
    source: "yahoo_finance",
    rejection_reasons: action === "NO_TRADE" ? [{ code: "STALE_SETUP", message: text }] : [],
    explanation: [text, "The score is a rules checklist, not a probability.", "Orders are not sent."],
    levels: {
      entry: action === "NO_TRADE" ? null : entry,
      stop: action === "NO_TRADE" ? null : stop,
      tp1: action === "NO_TRADE" ? null : targets[0] || null,
      tp2: action === "NO_TRADE" ? null : targets[1] || null,
      tp3: action === "NO_TRADE" ? null : targets[2] || null,
      sweep_extreme: setup.extreme,
      reclaim: setup.pool,
      projected: true,
      status: action === "WAITING_FOR_CONFIRMATION" ? "conditional" : "no_trade",
      evidence: "calculated",
    },
    markers: [{ time: setup.time, kind: "SWEEP", direction: setup.direction }],
    liquidity: pools.slice(-8).map((pool) => ({ price: pool.price, side: pool.side, untouched: true, invalidated: false })),
    fvgs: [],
    order_blocks: [],
    plan: text,
    setup_time: setup.time,
    ...times(setup.time),
  };
}

function touch(open, bar) {
  const long = open.direction === "bullish";
  const stopHit = long ? bar.low <= open.stop : bar.high >= open.stop;
  if (stopHit) return "sl";
  const reached = (price) => price != null && isFinite(price) && (long ? bar.high >= price : bar.low <= price);
  if (reached(open.tp3)) return "tp3";
  if (reached(open.tp2)) return "tp2";
  if (reached(open.tp1)) return "tp1";
  return null;
}

function collectTrades(bars) {
  const trades = [];
  let open = null;
  for (let index = 20; index < bars.length; index += 1) {
    const bar = bars[index];
    if (open) {
      const outcome = touch(open, bar);
      if (outcome) {
        trades.push({ ...open, status: outcome });
        open = null;
      }
    }
    if (open) continue;
    const start = Math.max(0, index - 60);
    const decision = plan(bars.slice(start, index + 1).concat([{ ...bar }]));
    if (decision.setup_time !== bar.time || decision.entry == null || decision.stop == null || decision.tp1 == null) continue;
    open = {
      direction: decision.stop < decision.entry ? "bullish" : "bearish",
      entry: decision.entry,
      stop: decision.stop,
      tp1: decision.tp1,
      tp2: decision.tp2,
      tp3: decision.tp3,
      time: bar.time,
    };
  }
  return { trades, open };
}

function trackRecord(bars) {
  const resolved = collectTrades(bars);
  const record = { sl: 0, tp: 0, tp1: 0, tp2: 0, tp3: 0, open: resolved.open ? 1 : 0 };
  for (const trade of resolved.trades) {
    if (trade.status === "sl") record.sl += 1;
    else if (trade.status === "tp1" || trade.status === "tp2" || trade.status === "tp3") {
      record.tp += 1;
      record[trade.status] += 1;
    }
  }
  return record;
}

async function runBacktest(body) {
  const id = body && body.instrument_id;
  if (!Object.hasOwn(FEEDS, id)) {
    return {
      instrument_id: id || null,
      data_status: "unavailable",
      metrics: { total_trades: 0, closed_trades: 0, win_rate: null, expectancy: null, net_profit: null, max_drawdown_fraction: null, ratio_note: "That symbol is not on the observer." },
      trades: [],
      warnings: ["Choose one of the watched symbols."],
      assumptions: ["No order is sent."],
    };
  }
  const loaded = await load(id);
  const bars = loaded.bars;
  const spread = Number(body.spread);
  const slippage = Number(body.slippage);
  const cost = (Number.isFinite(spread) ? Math.abs(spread) : 0) + (Number.isFinite(slippage) ? Math.abs(slippage) : 0);
  const resolved = collectTrades(bars);
  const trades = resolved.trades.map((trade) => {
    const long = trade.direction === "bullish";
    const exit = trade.status === "sl" ? trade.stop : trade[trade.status];
    const raw = exit == null ? null : long ? exit - trade.entry : trade.entry - exit;
    return {
      direction: long ? "long" : "short",
      strategy_entry: trade.entry,
      stop: trade.stop,
      target: trade.tp1,
      status: trade.status === "sl" ? "stopped" : trade.status,
      pnl: raw == null ? null : raw - cost,
      percent: raw == null || !trade.entry ? null : (raw / trade.entry) * 100,
    };
  });
  if (resolved.open) {
    trades.push({
      direction: resolved.open.direction === "bullish" ? "long" : "short",
      strategy_entry: resolved.open.entry,
      stop: resolved.open.stop,
      target: resolved.open.tp1,
      status: "open",
      pnl: null,
      percent: null,
    });
  }
  const record = trackRecord(bars);
  const closed = trades.filter((trade) => trade.pnl != null);
  const wins = closed.filter((trade) => trade.pnl > 0);
  let equity = 0;
  let peak = 0;
  let maxDrop = 0;
  for (const trade of closed) {
    equity += trade.pnl;
    peak = Math.max(peak, equity);
    maxDrop = Math.max(maxDrop, peak - equity);
  }
  const winRate = closed.length ? wins.length / closed.length : null;
  return {
    instrument_id: id,
    timeframe: body.timeframe || "M15",
    data_status: loaded.status,
    source: "yahoo_finance",
    orders_sent: false,
    metrics: {
      total_trades: trades.length,
      closed_trades: closed.length,
      win_rate: winRate,
      expectancy: closed.length ? equity / closed.length : null,
      net_profit: closed.length ? equity : null,
      max_drawdown_fraction: peak > 0 ? maxDrop / peak : equity < 0 ? 1 : 0,
      ratio_note: "Win rate is closed targets divided by closed trades. A result on public prices is not a promise of profit.",
      sl_hit: record.sl,
      tp_hit: record.tp,
      tp1_hit: record.tp1,
      tp2_hit: record.tp2,
      tp3_hit: record.tp3,
    },
    record,
    trades: trades.slice(-8).reverse(),
    warnings: loaded.status === "unavailable" ? ["The public prices could not be read."] : [],
    assumptions: [
      "Prices are Yahoo Finance, not an Exness quote.",
      "Each trade uses the sweep plan: entry at the swept level, stop beyond the wick, and TP1, TP2, and TP3.",
      "The track record counts a stop when price hits SL, and a target at the furthest of TP1, TP2, or TP3 reached before the stop.",
      "If one candle touches both the stop and a target, it counts as a stop.",
      "No order is sent.",
    ],
  };
}

function base(action, last, message) {
  return {
    action,
    entry: null,
    stop: null,
    tp1: null,
    tp2: null,
    tp3: null,
    rr1: null,
    score: null,
    score_is_probability: false,
    data_timestamp: last,
    rejection_reasons: [{ code: "NO_SWEEP", message }],
    explanation: [message],
    levels: { entry: null, stop: null, tp1: null, tp2: null, tp3: null },
    markers: [],
    liquidity: [],
    fvgs: [],
    order_blocks: [],
    plan: message,
    signal_pkt: null,
    signal_label: null,
  };
}

function averageRange(bars) {
  const ranges = bars.slice(-14).map((bar) => bar.high - bar.low);
  const sum = ranges.reduce((total, value) => total + value, 0);
  return Math.max(sum / Math.max(ranges.length, 1), tick(bars[bars.length - 1].close));
}

function tick(price) {
  if (price >= 100) return 0.01;
  if (price >= 10) return 0.001;
  return 0.00001;
}

function swings(bars, atr) {
  const pools = [];
  for (let index = 2; index < bars.length - 2; index += 1) {
    const bar = bars[index];
    const high = bars.slice(index - 2, index + 3).every((item) => item.high <= bar.high);
    const low = bars.slice(index - 2, index + 3).every((item) => item.low >= bar.low);
    if (high) pools.push({ index, price: bar.high, side: "BSL" });
    if (low) pools.push({ index, price: bar.low, side: "SSL" });
  }
  const merged = [];
  for (const pool of pools) {
    const twin = merged.find((item) => item.side === pool.side && Math.abs(item.price - pool.price) <= atr * 0.15);
    if (twin) twin.price = (twin.price + pool.price) / 2;
    else merged.push({ ...pool });
  }
  return merged;
}

function opposing(pools, direction, entry, risk) {
  const side = direction === "bullish" ? "BSL" : "SSL";
  const minDistance = Math.max(risk * 0.2, 0);
  const picks = pools
    .filter((pool) => pool.side === side && (direction === "bullish" ? pool.price >= entry + minDistance : pool.price <= entry - minDistance))
    .sort((a, b) => direction === "bullish" ? a.price - b.price : b.price - a.price);
  return picks.slice(0, 3).map((pool) => pool.price);
}

function times(iso) {
  const date = new Date(iso);
  const label = pktLabel(date);
  return { signal_pkt: iso, signal_label: label, appeared_label: label };
}

function pktLabel(date) {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Karachi",
    day: "numeric",
    month: "short",
    hour: "numeric",
    minute: "2-digit",
    hour12: true,
  }).formatToParts(date);
  const get = (type) => (parts.find((part) => part.type === type) || {}).value || "";
  const hour = get("hour");
  const minute = get("minute");
  const day = get("day");
  const month = get("month");
  const dayPeriod = get("dayPeriod").toUpperCase();
  return `${day} ${month}, ${hour}:${minute} ${dayPeriod} PKT`;
}
