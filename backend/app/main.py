"""LiquidityPro API. Automated execution starts off in every process."""

from __future__ import annotations

from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from app import models  # noqa: F401
from app.api.routes import router
from app.core.config import get_settings
from app.core.logging import configure_logging
from app.database.base import Base
from app.database.session import get_engine, get_factory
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


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    configure_logging(settings.log_level)
    init_db()
    app.state.runtime = RuntimeState()
    yield


def create_app() -> FastAPI:
    settings = get_settings()
    app = FastAPI(title="LiquidityPro", version="0.1.0", lifespan=lifespan)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_list,
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )
    app.include_router(router, prefix="/api")
    web = Path(__file__).resolve().parents[2] / "frontend" / "build" / "web"
    if web.exists():
        app.mount("/", StaticFiles(directory=web, html=True), name="web")
    return app


app = create_app()
