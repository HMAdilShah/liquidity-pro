# LiquidityPro

Read `/Users/adil/Documents/ADIL-WORK-CONTEXT.md` first if that file exists. Then read this file and `.cursor/rules/`.

## What this project is

LiquidityPro is Adil's manual trading desk for an Exness book. It scans public prices and shows Ready tickets. Adil places every broker order himself.

Local source: `/Users/adil/Downloads/liquidity-pro-main`
This folder has no `.git`. Do not reclone over it.
Full repo: https://github.com/HMAdilShah/liquidity-pro
Published app: https://github.com/HMAdilShah/liquidity-pro-webapp
Host: GitHub Pages. Vercel is disabled for this product.

## Live desks

- https://hmadilshah.github.io/liquidity-pro-webapp/focus/
- https://hmadilshah.github.io/liquidity-pro-webapp/focus2/
- https://hmadilshah.github.io/liquidity-pro-webapp/wide1/
- https://hmadilshah.github.io/liquidity-pro-webapp/wide2/

Open each desk on its own URL. A price worker from another desk stays silent.

## Work target

Keep signals accurate. Do not loosen Ready gates to create more tickets. Do not invent prices or win rates. Public prints are not Exness fills. Say so when the public print is not the broker screen.

Ready is on the 15-minute candle and must agree with the 1-hour and 4-hour trend. Keep the TP1 late filter. First target is 2R. Broker execution stays manual. Large orders stays off here.

`site/lib/observer.js` must match `frontend/web/lib/observer.js`.

## Stale notes

`CURSOR_HANDOFF.md` and parts of `README.md` describe older Vercel and next-bar behavior. Trust the live observer, the Flutter desk, and `.cursor/rules/liquidity-desks.mdc` over those older notes.

## Publish

When a change is finished, update both GitHub repos. Do not commit `.env`, credentials, or other secrets. Do not force-push.
