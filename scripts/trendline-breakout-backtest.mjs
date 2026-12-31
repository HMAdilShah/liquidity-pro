import { deepBacktestStudy } from "../site/lib/observer.js";

const frames = ["M5", "M15", "M30", "H1", "H4", "D1"];

function pct(value) {
  if (value == null || !Number.isFinite(value)) return null;
  return Math.round(value * 1000) / 10;
}

const rows = [];
for (const tf of frames) {
  const study = await deepBacktestStudy({ trail: true, styles: ["trendline"], tlTf: tf });
  const row = study.strategies[0] || {};
  rows.push({
    timeframe: tf,
    horizon: row.horizon || null,
    win_rate: row.win_rate ?? null,
    win_rate_pct: pct(row.win_rate),
    closed: row.closed || 0,
    expectancy: row.expectancy ?? null,
    profit_factor: row.profit_factor ?? null,
    tp1_rate: row.tp1_rate ?? null,
    sl_rate: row.sl_rate ?? null,
    symbols_used: row.symbols_used || 0,
    avg_bars: row.avg_bars || 0,
    top_symbols: row.top_symbols || [],
    generated_at: study.generated_at,
  });
  console.error(`${tf} closed=${row.closed || 0} wr=${pct(row.win_rate)} symbols=${row.symbols_used || 0}`);
}

console.log(JSON.stringify({ generated_at: new Date().toISOString(), rows }, null, 2));
