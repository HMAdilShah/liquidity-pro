"""Exness signing matches the documented empty-body hash and Ed25519 payload."""

import base64
import json

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, NoEncryption, PrivateFormat

from app.brokers.exness.signing import EMPTY_BODY_HASH, body_hash, load_private_key, signed_headers


def test_empty_body_hash_matches_the_spec():
    assert body_hash(b"") == EMPTY_BODY_HASH


def test_signature_verifies_decoded_payload_bytes():
    key = Ed25519PrivateKey.generate()
    headers = signed_headers(
        api_key="exnsk-test",
        private_key=key,
        method="GET",
        path="/v1/configuration/accounts/1/account",
        body=b"",
        timestamp_ms=1773656070123,
        idempotency_key="",
    )
    assert headers["EXN-IDEMPOTENCY-KEY"] == ""
    assert headers["EXN-SIGN-VERSION"] == "1"
    raw = base64.urlsafe_b64decode(headers["EXN-DATA"] + "==")
    signature = base64.urlsafe_b64decode(headers["EXN-SIGN"] + "==")
    key.public_key().verify(signature, raw)
    payload = json.loads(raw)
    assert payload["body_hash"] == EMPTY_BODY_HASH
    assert payload["path"] == "/v1/configuration/accounts/1/account"
    pem = key.private_bytes(Encoding.PEM, PrivateFormat.PKCS8, NoEncryption()).decode()
    assert load_private_key(pem).public_key().public_bytes_raw() == key.public_key().public_bytes_raw()


def test_exness_generated_hex_private_key_uses_the_seed():
    key = Ed25519PrivateKey.generate()
    seed = key.private_bytes_raw()
    public = key.public_key().public_bytes_raw()
    generated = (seed + public).hex()
    assert len(generated) == 128
    loaded = load_private_key(generated)
    assert loaded.public_key().public_bytes_raw() == public
    assert load_private_key(seed.hex()).public_key().public_bytes_raw() == public
