# Exness integration

The adapter follows Exness Trader API public spec **1.0.2** (`https://www.exness-api.com/openapi/trading.public.yaml`) and the separately documented gateway discovery guide.

## Signing

Every request sends `EXN-API-KEY`, `EXN-IDEMPOTENCY-KEY`, `EXN-TIMESTAMP`, `EXN-SIGN-VERSION: 1`, `EXN-DATA`, and `EXN-SIGN`.

`EXN-SIGN` is an Ed25519 signature of the decoded `EXN-DATA` bytes. The signed JSON fields are `api_key`, `idempotency_key`, `timestamp`, `sign_version`, `method`, `path`, and `body_hash`. GET requests send an empty idempotency value. The empty-body SHA-256 is `47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU`.

The private key stays in `EXNESS_PRIVATE_KEY` or `EXNESS_PRIVATE_KEY_PATH`. Flutter never receives it.

## Hosts

`EXNESS_GATEWAY_URL` must be copied from the Exness DNS widget. The client calls:

`GET /v1/trading/access-point?account_id={account_id}`

and then uses the returned `access_point` for account-scoped REST. This repository does not ship a guessed hostname. That discovery route is described in the host-discovery guide; it is not part of `trading.public.yaml` 1.0.2.

## Operations implemented

- `GET /v1/configuration/accounts/{account_id}/account`
- `GET /v1/configuration/accounts/{account_id}/instruments`
- `GET /v1/configuration/accounts/{account_id}/instruments/{instrument}/conditions`
- `GET /v1/configuration/accounts/{account_id}/limits`
- `GET /v1/market-data/accounts/{account_id}/candles`
- `GET /v1/trading/accounts/{account_id}/snapshot`
- `GET /v1/trading/accounts/{account_id}/operations/{operation_id}`
- `POST /v1/trading/accounts/{account_id}/orders` for limit orders
- `POST /v1/trading/accounts/{account_id}/positions` for immediate execution
- `DELETE` order and position routes for cancel and close

Candle queries use `from` plus either `count` or `to`, never both. Internal `MN1` is sent as the documented token `MN`. Market-data OHLC values are parsed from the documented candle or bid/ask candle objects.

HTTP 429 is returned to the caller and is not retried automatically.

## Not connected yet

WebSocket ticks and server events are documented and not opened in this build, because there are no credentials and the socket is not a durable replay log. Order-book analysis is unavailable: the documented streams used by this adapter are ticks and account events, not a full book.

A successful REST acknowledgement contains `operation_id` and `status: accepted`. LiquidityPro stores that as submitted, then reconciles with operation status and the trading snapshot. `confirmed` plus a visible position becomes `FILLED`. `confirmed` without visible exposure becomes `RECONCILED`, not a guessed fill.
