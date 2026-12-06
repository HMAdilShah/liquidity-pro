import { deepBacktestStudy } from "../site/lib/observer.js";

function pct(value) {
  if (value == null || !Number.isFinite(value)) return "—";
  return `${Math.round(value * 100)}%`;
}

function num(value, digits = 2) {
  if (value == null || !Number.isFinite(value)) return "—";
  if (value === Infinity) return "∞";
  return value.toFixed(digits);
}

const study = await deepBacktestStudy({ trail: true });
console.log(`Deep backtest · trail on · generated ${study.generated_at}`);
console.log("Strategy\tHorizon\tWin rate\tClosed\tExpectancy%\tPF\tTP1 hit\tSL hit\tSymbols\tAvg bars");
for (const row of study.strategies) {
  console.log(
    [
      row.label,
      row.horizon,
      pct(row.win_rate),
      row.closed || 0,
      num(row.expectancy),
      num(row.profit_factor),
      pct(row.tp1_rate),
      pct(row.sl_rate),
      row.symbols_used,
      row.avg_bars,
    ].join("\t"),
  );
}
console.log(
  [
    "All strategies",
    "mixed",
    pct(study.totals.win_rate),
    study.totals.closed || 0,
    "—",
    "—",
    "—",
    "—",
    "—",
    "—",
  ].join("\t"),
);

console.log("\nTop sample symbols by desk:");
for (const row of study.strategies) {
  const tops = (row.top_symbols || [])
    .map((item) => `${item.instrument_id} ${pct(item.win_rate)}/${item.closed}`)
    .join(", ");
  console.log(`${row.label}: ${tops || "none yet"}`);
}

console.log("\nNotes:");
console.log("- Intraday desks use 60d of M15 Yahoo bars (about 2× the live board window).");
console.log("- Position desk uses 5y of daily Yahoo bars.");
console.log("- Same entry rules as live ready tickets (including next-bar confirmation).");
console.log("- Yahoo public prices, not Exness quotes. Not a profit promise.");
