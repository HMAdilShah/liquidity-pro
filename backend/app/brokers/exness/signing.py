"""Ed25519 request signing as documented by Exness.

EXN-SIGN signs the decoded EXN-DATA bytes. Empty-body SHA-256 is the documented constant.
"""

from __future__ import annotations

import base64
import hashlib
import json
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import load_pem_private_key

EMPTY_BODY_HASH = "47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU"
SIGN_VERSION = 1


def body_hash(body: bytes) -> str:
    digest = hashlib.sha256(body).digest()
    return _b64(digest)


def _b64(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def load_private_key(material: str = "", path: str = "") -> Ed25519PrivateKey:
    if path:
        material = Path(path).read_text(encoding="utf-8")
    text = material.strip()
    if not text:
        raise ValueError("Exness private key is not configured")
    if "BEGIN" in text:
        key = load_pem_private_key(text.encode("utf-8"), password=None)
        if not isinstance(key, Ed25519PrivateKey):
            raise ValueError("Exness signing key must be Ed25519")
        return key
    compact = "".join(text.split())
    if len(compact) in {64, 128} and all(character in "0123456789abcdefABCDEF" for character in compact):
        raw_hex = bytes.fromhex(compact)
        # Exness-generated keys are 128 hex characters: 32-byte seed, then 32-byte public key.
        return Ed25519PrivateKey.from_private_bytes(raw_hex[:32])
    raw = base64.urlsafe_b64decode(compact + "=" * (-len(compact) % 4))
    if len(raw) != 32:
        raise ValueError("Ed25519 seed must be 32 bytes, or the 128-character hex key from Exness")
    return Ed25519PrivateKey.from_private_bytes(raw)


def signed_headers(
    *,
    api_key: str,
    private_key: Ed25519PrivateKey,
    method: str,
    path: str,
    body: bytes,
    timestamp_ms: int,
    idempotency_key: str,
) -> dict[str, str]:
    payload = {
        "api_key": api_key,
        "idempotency_key": idempotency_key,
        "timestamp": timestamp_ms,
        "sign_version": SIGN_VERSION,
        "method": method.upper(),
        "path": path,
        "body_hash": body_hash(body),
    }
    raw = json.dumps(payload, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    signature = private_key.sign(raw)
    return {
        "EXN-API-KEY": api_key,
        "EXN-IDEMPOTENCY-KEY": idempotency_key,
        "EXN-TIMESTAMP": str(timestamp_ms),
        "EXN-SIGN-VERSION": str(SIGN_VERSION),
        "EXN-DATA": _b64(raw),
        "EXN-SIGN": _b64(signature),
    }
