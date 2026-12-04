"""Require a signed-in Cursor viewer on the published app.

Local development sets LIQUIDITYPRO_LOCAL_AUTH=allow and does not set
CURSOR_APP_ID. The published host sets CURSOR_APP_ID, and then only a
verified identity header is accepted. The bypass is not a request field.
"""

from __future__ import annotations

import os
from typing import Mapping

import jwt
from fastapi import HTTPException, Request
from jwt import PyJWKClient

_jwks: dict[str, PyJWKClient] = {}


def require_viewer(request: Request) -> dict:
    return viewer_from_headers(request.headers)


def viewer_from_headers(headers: Mapping[str, str]) -> dict:
    if _local_dev_allowed():
        return {"kind": "person", "simulated": True}
    app_id = os.environ.get("CURSOR_APP_ID", "").strip()
    issuer = os.environ.get("CURSOR_APP_IDENTITY_ISSUER", "").strip().rstrip("/")
    v2 = headers.get("x-cursor-identity-v2")
    token = v2 or headers.get("x-cursor-identity")
    if not app_id or not issuer or not token:
        raise HTTPException(status_code=401, detail="Sign-in is required.")
    try:
        claims = _claims(token, app_id, issuer)
    except Exception as exc:
        raise HTTPException(status_code=401, detail="Sign-in is required.") from exc
    if v2 and (claims.get("ver") != 2 or claims.get("kind") not in {"person", "key"}):
        raise HTTPException(status_code=401, detail="Sign-in is required.")
    kind = claims.get("kind") or "person"
    if kind not in {"person", "key"}:
        raise HTTPException(status_code=401, detail="Sign-in is required.")
    return {"kind": kind, "sub": claims.get("sub"), "simulated": False}


def _local_dev_allowed() -> bool:
    if os.environ.get("CURSOR_APP_ID", "").strip() or os.environ.get("VERCEL"):
        return False
    return os.environ.get("LIQUIDITYPRO_LOCAL_AUTH") == "allow"


def _claims(token: str, app_id: str, issuer: str) -> dict:
    client = _jwks.get(issuer)
    if client is None:
        client = PyJWKClient(f"{issuer}/keys")
        _jwks[issuer] = client
    key = client.get_signing_key_from_jwt(token).key
    payload = jwt.decode(token, key, algorithms=["RS256"], audience=app_id, issuer=issuer)
    return payload if isinstance(payload, dict) else {}
