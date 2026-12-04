"""Local Exness credentials. Values stay on disk and are never returned by the API."""

from __future__ import annotations

import json
import os
from pathlib import Path

from app.core.broker_url import BrokerUrlError, approved_broker_origin
from app.core.config import Settings, get_settings

FIELDS = ("api_key", "account_id", "gateway_url", "private_key")


def secrets_file() -> Path:
    override = os.environ.get("LIQUIDITYPRO_SECRETS_FILE", "").strip()
    if override:
        return Path(override)
    return Path(__file__).resolve().parents[2] / "data" / "exness_secrets.json"


def load_saved_credentials() -> dict[str, str]:
    path = secrets_file()
    if not path.exists():
        return {}
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    if not isinstance(payload, dict):
        return {}
    saved: dict[str, str] = {}
    for field in FIELDS:
        value = payload.get(field)
        if isinstance(value, str) and value.strip():
            saved[field] = value.strip()
    return saved


def write_saved_credentials(values: dict[str, str]) -> None:
    path = secrets_file()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({field: values.get(field, "") for field in FIELDS}, indent=2), encoding="utf-8")
    path.chmod(0o600)


def clear_saved_credentials() -> None:
    path = secrets_file()
    if path.exists():
        path.unlink()


def credential_status() -> dict:
    saved = load_saved_credentials()
    settings = broker_settings()
    present = {
        "api_key": bool(settings.exness_api_key),
        "account_id": bool(settings.exness_account_id),
        "gateway_url": bool(settings.exness_gateway_url),
        "private_key": bool(settings.exness_private_key or settings.exness_private_key_path),
    }
    return {
        "configured": settings.exness_configured,
        "present": present,
        "saved_on_this_computer": bool(saved),
        "values_returned": False,
        "paper_and_backtest": "available_without_keys",
    }


def update_saved_credentials(changes: dict[str, str | None], *, clear: bool = False) -> dict:
    if clear:
        clear_saved_credentials()
        return credential_status()
    current = load_saved_credentials()
    for field in FIELDS:
        value = changes.get(field)
        if not isinstance(value, str):
            continue
        text = value.strip()
        if not text:
            continue
        if field == "gateway_url":
            try:
                text = approved_broker_origin(text)
            except BrokerUrlError as exc:
                raise ValueError(str(exc)) from exc
        current[field] = text
    if current:
        write_saved_credentials(current)
    return credential_status()


def broker_settings() -> Settings:
    settings = get_settings().model_copy(deep=True)
    saved = load_saved_credentials()
    if saved.get("api_key"):
        settings.exness_api_key = saved["api_key"]
    if saved.get("account_id"):
        settings.exness_account_id = saved["account_id"]
    if saved.get("gateway_url"):
        try:
            settings.exness_gateway_url = approved_broker_origin(saved["gateway_url"])
        except BrokerUrlError:
            settings.exness_gateway_url = ""
    if saved.get("private_key"):
        settings.exness_private_key = saved["private_key"]
    return settings
