"""LiquidityPro API. Automated execution starts off in every process."""

from __future__ import annotations

import asyncio
import logging
import os
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from app import models  # noqa: F401
from app.api.routes import public_router, router
from app.core.config import get_settings
from app.core.logging import configure_logging
from app.database.base import Base
from app.database.session import get_engine, get_factory
from app.services.live_feed import refresh_public_feed
from app.services.seed import seed


class RuntimeState:
    def __init__(self) -> None:
        self.automated_execution = False
        self.kill_switch = False


def init_db() -> None:
    engine = get_engine()
    Base.metadata.create_all(engine)
    db = get_factory()()
    try:
        seed(db, demo=get_settings().seed_demo_data)
    finally:
        db.close()


async def _public_feed_loop() -> None:
    while True:
        try:
            await refresh_public_feed(get_factory)
        except Exception:
            logging.getLogger("liquiditypro.feed").exception("public feed loop failed")
        await asyncio.sleep(20)


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    configure_logging(settings.log_level)
    init_db()
    app.state.runtime = RuntimeState()
    task = None
    if os.environ.get("LIQUIDITYPRO_PUBLIC_FEED", "1") != "0":
        task = asyncio.create_task(_public_feed_loop())
    try:
        yield
    finally:
        if task is not None:
            task.cancel()


def create_app() -> FastAPI:
    app = FastAPI(title="LiquidityPro", version="0.1.0", lifespan=lifespan)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )
    app.include_router(public_router, prefix="/api")
    app.include_router(router, prefix="/api")

    @app.middleware("http")
    async def refresh_shell(request, call_next):
        response = await call_next(request)
        if request.url.path in {"/", "/index.html", "/flutter_bootstrap.js", "/main.dart.js", "/flutter.js"}:
            response.headers["Cache-Control"] = "no-cache"
        return response

    web = Path(__file__).resolve().parents[2] / "frontend" / "build" / "web"
    if web.exists():
        app.mount("/", StaticFiles(directory=web, html=True), name="web")
    return app


app = create_app()
