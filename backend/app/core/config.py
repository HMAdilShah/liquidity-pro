"""Environment configuration. Secrets stay here and never go to the client."""

from __future__ import annotations

from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

ROOT = Path(__file__).resolve().parents[2]


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=str(ROOT.parent / ".env"), env_file_encoding="utf-8", extra="ignore")

    app_env: str = "local"
    log_level: str = "INFO"
    api_host: str = "0.0.0.0"
    api_port: int = 8741
    database_url: str = "sqlite:///./data/liquiditypro.db"
    cors_origins: str = "http://127.0.0.1:8741,http://localhost:8741,http://127.0.0.1:8742,http://localhost:8742"
    seed_demo_data: bool = True
    exness_api_key: str = ""
    exness_account_id: str = ""
    exness_gateway_url: str = ""
    exness_private_key: str = ""
    exness_private_key_path: str = ""

    @property
    def exness_configured(self) -> bool:
        return bool(self.exness_api_key and self.exness_account_id and self.exness_gateway_url and (self.exness_private_key or self.exness_private_key_path))

    @property
    def cors_list(self) -> list[str]:
        if self.cors_origins.strip() == "*":
            return ["*"]
        return [item.strip() for item in self.cors_origins.split(",") if item.strip()]


@lru_cache
def get_settings() -> Settings:
    return Settings()
