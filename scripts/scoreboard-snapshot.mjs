import { handle } from "../site/lib/observer.js";

const styles = [
  ["swing", "Swing trades"],
  ["liquidity", "Liquidity"],
  ["trendline", "Trendline"],
  ["price", "Price action"],
  ["breakout", "Breakout"],
  ["position", "Position trades"],
];

async function desk(style) {
  const t0 = Date.now();
  const res = await handle(new Request(`http://t/api/observer?style=${style}&trail=1`));
  const j = await res.json();
  const rows = Array.isArray(j.rows) ? j.rows : [];
  let wins = 0;
  let closed = 0;
  for (const row of rows) {
    const record = row.record || {};
    wins += record.wins || 0;
    closed += record.closed || 0;
  }
  const wr = closed ? wins / closed : null;
  console.error(style, res.status, `${Date.now() - t0}ms`, "symbols", rows.length, "closed", closed);
  return { style, label: styles.find((item) => item[0] === style)?.[1] || style, wins, closed, wr };
}

const results = [];
for (const [style] of styles) {
  try {
    results.push(await desk(style));
  } catch (error) {
    console.error(style, "FAIL", error && error.message);
    results.push({ style, label: styles.find((item) => item[0] === style)?.[1] || style, wins: 0, closed: 0, wr: null });
  }
}

console.log("Strategy\tWin rate\tClosed sample");
let allWins = 0;
let allClosed = 0;
for (const row of results) {
  const wrText = row.wr == null || row.closed <= 0 ? "—" : `${Math.round(row.wr * 100)}%`;
  const closedText = row.closed <= 0 ? "0 yet" : String(row.closed);
  console.log(`${row.label}\t${wrText}\t${closedText}`);
  allWins += row.wins;
  allClosed += row.closed;
}
console.log(
  "All strategies\t" +
    (allClosed ? `${Math.round((allWins / allClosed) * 100)}%` : "—") +
    "\t" +
    (allClosed || "0 yet"),
);
