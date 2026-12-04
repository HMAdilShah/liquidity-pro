"""Allow only Exness HTTPS origins. A visitor cannot choose where the API key is sent."""

from __future__ import annotations

import ipaddress
from urllib.parse import urlparse

_SUFFIXES = (".exness.com", ".exness-api.com")


class BrokerUrlError(ValueError):
    pass


def approved_broker_origin(value: str) -> str:
    text = value.strip()
    if "://" not in text:
        text = "https://" + text
    parsed = urlparse(text)
    host = (parsed.hostname or "").lower().rstrip(".")
    if parsed.scheme != "https" or parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise BrokerUrlError("The broker address must be https, with no user, query, or fragment.")
    if parsed.path not in ("", "/"):
        raise BrokerUrlError("The broker address must be a host, not a path.")
    if parsed.port not in (None, 443):
        raise BrokerUrlError("The broker address must use port 443.")
    if not host or _is_ip(host) or host in {"localhost", "exness.com", "exness-api.com"}:
        raise BrokerUrlError("The broker address is not an Exness host.")
    if not any(host.endswith(suffix) for suffix in _SUFFIXES):
        raise BrokerUrlError("The broker address is not an Exness host.")
    return f"https://{host}"


def _is_ip(host: str) -> bool:
    try:
        ipaddress.ip_address(host)
    except ValueError:
        return False
    return True
