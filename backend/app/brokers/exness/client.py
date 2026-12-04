"""HTTP client for the documented Exness Trader API.

Paths and fields come from trading.public.yaml 1.0.2, plus the separately
documented gateway access-point call. Nothing here invents a host.
"""

from __future__ import annotations

import time
from typing import Any
from urllib.parse import quote

import httpx

from app.brokers.base import BrokerError
from app.brokers.exness.signing import load_private_key, signed_headers
from app.core.broker_url import BrokerUrlError, approved_broker_origin
from app.core.config import Settings

SPEC_VERSION = "1.0.2"
# Exness timeframe tokens differ from the internal monthly token.
TIMEFRAMES = {
    "S1": "S1",
    "S5": "S5",
    "S15": "S15",
    "M1": "M1",
    "M3": "M3",
    "M5": "M5",
    "M10": "M10",
    "M15": "M15",
    "M30": "M30",
    "H1": "H1",
    "H2": "H2",
    "H4": "H4",
    "D1": "D1",
    "W1": "W1",
    "MN1": "MN",
    "MN": "MN",
}


class ExnessClient:
    name = "exness"

    def __init__(self, settings: Settings, transport: httpx.BaseTransport | None = None):
        self.settings = settings
        self.transport = transport
        self.access_point: str | None = None
        self.calls: list[str] = []
        self._key = None

    def capabilities(self) -> dict[str, Any]:
        missing = []
        if not self.settings.exness_api_key:
            missing.append("EXNESS_API_KEY")
        if not self.settings.exness_account_id:
            missing.append("EXNESS_ACCOUNT_ID")
        if not self.settings.exness_gateway_url:
            missing.append("EXNESS_GATEWAY_URL")
        if not (self.settings.exness_private_key or self.settings.exness_private_key_path):
            missing.append("EXNESS_PRIVATE_KEY")
        return {
            "provider": "exness",
            "spec_version": SPEC_VERSION,
            "configured": not missing,
            "missing": missing,
            "connected": False,
            "order_book": "unavailable",
            "order_book_reason": "The documented Exness streams used here are ticks and server events, not a full order book.",
            "notes": [
                "Gateway host must be copied from the Exness DNS widget. This client does not guess it.",
                "Access point discovery is GET /v1/trading/access-point on that gateway.",
                "Mutating trading calls return an acknowledgement. A fill is recorded only from a later snapshot or operation result.",
                "HTTP 429 is not retried automatically.",
            ],
        }

    def _private_key(self):
        if self._key is None:
            self._key = load_private_key(self.settings.exness_private_key, self.settings.exness_private_key_path)
        return self._key

    def _account(self) -> str:
        if not self.settings.exness_account_id:
            raise BrokerError("EXNESS_ACCOUNT_ID is not configured")
        return self.settings.exness_account_id

    def discover_access_point(self) -> dict:
        account = quote(self._account(), safe="")
        path = f"/v1/trading/access-point?account_id={account}"
        payload = self._send("GET", path, base="gateway")
        access = payload.get("access_point")
        if not access:
            raise BrokerError("Access point response did not include access_point", payload=payload)
        try:
            self.access_point = approved_broker_origin(str(access))
        except BrokerUrlError as exc:
            raise BrokerError(str(exc)) from exc
        return {"access_point": self.access_point, "account_id": payload.get("account_id"), "raw": payload}

    def list_instruments(self) -> dict:
        payload = self._send("GET", f"/v1/configuration/accounts/{self._account()}/instruments")
        names = payload.get("instruments")
        if not isinstance(names, list):
            raise BrokerError("Instrument list did not include instruments", payload=payload)
        return {"instruments": names, "raw": payload}

    def instrument_conditions(self, instrument: str) -> dict:
        path = f"/v1/configuration/accounts/{self._account()}/instruments/{quote(instrument, safe='')}/conditions"
        payload = self._send("GET", path)
        return {"conditions": _condition(payload), "raw": payload}

    def account(self) -> dict:
        payload = self._send("GET", f"/v1/configuration/accounts/{self._account()}/account")
        return {"account": payload, "raw": payload}

    def limits(self) -> dict:
        payload = self._send("GET", f"/v1/configuration/accounts/{self._account()}/limits")
        return {"limits": payload, "raw": payload}

    def candles(self, instrument: str, timeframe: str, start: str, count: int | None = None, end: str | None = None) -> dict:
        mapped = TIMEFRAMES.get(timeframe)
        if mapped is None:
            raise BrokerError(f"Timeframe {timeframe} is not in the documented Exness set")
        if count is not None and end is not None:
            raise BrokerError("Candle history uses from+count or from+to, not both")
        query = f"instrument={quote(instrument, safe='')}&timeframe={mapped}&from={quote(start, safe='')}&price_type=bid"
        if count is not None:
            query += f"&count={int(count)}"
        elif end is not None:
            query += f"&to={quote(end, safe='')}"
        else:
            raise BrokerError("Candle history requires count or to")
        payload = self._send("GET", f"/v1/market-data/accounts/{self._account()}/candles?{query}")
        return {"candles": _candles(payload), "raw": payload, "source": "exness", "data_status": "historical"}

    def snapshot(self) -> dict:
        payload = self._send("GET", f"/v1/trading/accounts/{self._account()}/snapshot")
        return {"snapshot": payload, "raw": payload}

    def place_limit(self, body: dict, idempotency_key: str) -> dict:
        if body.get("type") != "limit":
            raise BrokerError("Pending-order placement for a limit requires type=limit. Market orders use the positions endpoint.")
        return self._ack("POST", f"/v1/trading/accounts/{self._account()}/orders", body, idempotency_key)

    def open_position(self, body: dict, idempotency_key: str) -> dict:
        return self._ack("POST", f"/v1/trading/accounts/{self._account()}/positions", body, idempotency_key)

    def cancel_order(self, order_id: str, idempotency_key: str) -> dict:
        return self._ack("DELETE", f"/v1/trading/accounts/{self._account()}/orders/{quote(order_id, safe='')}", None, idempotency_key)

    def close_position(self, position_id: str, idempotency_key: str, body: dict | None = None) -> dict:
        return self._ack("DELETE", f"/v1/trading/accounts/{self._account()}/positions/{quote(position_id, safe='')}", body, idempotency_key)

    def operation_status(self, operation_id: str) -> dict:
        payload = self._send("GET", f"/v1/trading/accounts/{self._account()}/operations/{quote(operation_id, safe='')}")
        return {"operation": payload, "raw": payload}

    def _ack(self, method: str, path: str, body: dict | None, idempotency_key: str) -> dict:
        payload = self._send(method, path, body, idempotency_key)
        return {
            "acknowledgement": payload,
            "operation_id": payload.get("operation_id"),
            "client_request_id": payload.get("client_request_id"),
            "status": payload.get("status"),
            "filled": False,
            "note": "An acknowledgement is not a fill.",
        }

    def _send(self, method: str, path: str, body: dict | None = None, idempotency_key: str = "", base: str = "access") -> dict:
        if not self.settings.exness_configured:
            missing = self.capabilities()["missing"]
            raise BrokerError("Exness credentials are incomplete: " + ", ".join(missing))
        import json

        raw = b"" if body is None else json.dumps(body, separators=(",", ":")).encode("utf-8")
        if method.upper() == "GET":
            idempotency_key = ""
        elif len(idempotency_key) < 5:
            raise BrokerError("Mutating Exness requests require an idempotency key of 5 to 128 characters")
        headers = signed_headers(
            api_key=self.settings.exness_api_key,
            private_key=self._private_key(),
            method=method,
            path=path,
            body=raw,
            timestamp_ms=int(time.time() * 1000),
            idempotency_key=idempotency_key,
        )
        if raw:
            headers["Content-Type"] = "application/json"
        root = self._root(base)
        self.calls.append(f"{method.upper()} {path}")
        try:
            with httpx.Client(transport=self.transport, timeout=20.0, follow_redirects=False) as client:
                response = client.request(method.upper(), root + path, content=raw, headers=headers)
        except httpx.HTTPError as exc:
            raise BrokerError(f"Exness transport failed: {exc}") from exc
        if response.status_code == 429:
            raise BrokerError("Exness rate limit reached. This client does not retry automatically.", status_code=429, payload=_json(response))
        if response.status_code >= 400:
            raise BrokerError(f"Exness returned HTTP {response.status_code}", status_code=response.status_code, payload=_json(response))
        return _json(response)

    def _root(self, base: str) -> str:
        if base == "gateway":
            if not self.settings.exness_gateway_url:
                raise BrokerError("EXNESS_GATEWAY_URL is not configured")
            try:
                return approved_broker_origin(self.settings.exness_gateway_url)
            except BrokerUrlError as exc:
                raise BrokerError(str(exc)) from exc
        if not self.access_point:
            self.discover_access_point()
        assert self.access_point is not None
        return approved_broker_origin(self.access_point)


def _json(response: httpx.Response) -> dict:
    try:
        payload = response.json()
    except ValueError:
        return {"raw_text": response.text[:500]}
    return payload if isinstance(payload, dict) else {"raw": payload}


def _condition(payload: dict) -> dict:
    keys = (
        "instrument",
        "description",
        "international_name",
        "category",
        "base_currency",
        "quote_currency",
        "margin_currency",
        "point_digits",
        "contract_size",
        "volume_min",
        "volume_max",
        "volume_step",
        "swap_long",
        "swap_short",
        "trade_mode",
        "order_types",
        "trade_sessions",
        "commission_settings",
    )
    return {key: payload.get(key) for key in keys if key in payload}


def _candles(payload: dict) -> list[dict]:
    rows = payload.get("candles")
    if not isinstance(rows, list):
        raise BrokerError("Candle history did not include candles", payload=payload)
    parsed = []
    for item in rows:
        if not isinstance(item, dict) or "time" not in item:
            continue
        if "bid" in item or "ask" in item:
            side = item.get("bid") or item.get("ask") or {}
            parsed.append(
                {
                    "time": item["time"],
                    "open": side.get("open"),
                    "high": side.get("high"),
                    "low": side.get("low"),
                    "close": side.get("close"),
                    "volume": item.get("volume"),
                    "bid": (item.get("bid") or {}).get("close"),
                    "ask": (item.get("ask") or {}).get("close"),
                }
            )
        else:
            parsed.append(
                {
                    "time": item.get("time"),
                    "open": item.get("open"),
                    "high": item.get("high"),
                    "low": item.get("low"),
                    "close": item.get("close"),
                    "volume": item.get("volume"),
                }
            )
    return parsed
