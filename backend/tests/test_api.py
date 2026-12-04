"""API coverage for the first vertical slice and the safety boundaries."""

import pytest
from fastapi.testclient import TestClient

from app.core.config import get_settings
from app.database.session import reset_engine


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{tmp_path / 'liquidity.db'}")
    monkeypatch.setenv("SEED_DEMO_DATA", "1")
    monkeypatch.setenv("LIQUIDITYPRO_SECRETS_FILE", str(tmp_path / "exness_secrets.json"))
    monkeypatch.setenv("LIQUIDITYPRO_PUBLIC_FEED", "0")
    monkeypatch.setenv("LIQUIDITYPRO_LOCAL_AUTH", "allow")
    monkeypatch.delenv("CURSOR_APP_ID", raising=False)
    from app.services.live_feed import TAPE

    TAPE.quotes.clear()
    TAPE.error = None
    get_settings.cache_clear()
    reset_engine()
    from app.main import create_app

    app = create_app()
    with TestClient(app) as test_client:
        yield test_client
    get_settings.cache_clear()
    reset_engine()


def test_observer_draws_a_manual_signal_and_sends_no_order(client):
    board = client.get("/api/observer")
    assert board.status_code == 200
    body = board.json()
    assert body["manual"] is True
    assert body["orders_sent"] is False
    assert any(row["instrument_id"] == "XAUUSD" for row in body["rows"])
    chart = client.get("/api/observer/XAUUSD?timeframe=M15")
    assert chart.status_code == 200
    drawn = chart.json()
    assert drawn["orders_sent"] is False
    assert drawn["decision"]["action"] == "BUY"
    assert drawn["decision"]["levels"]["entry"] is not None
    assert drawn["decision"]["levels"]["stop"] is not None
    assert drawn["decision"]["levels"]["tp1"] is not None
    assert drawn["candles"]
    assert any(row["instrument_id"] == "XAGUSD" for row in body["rows"])
    assert any(row["instrument_id"] == "BTCUSD" for row in body["rows"])
    assert all(row["instrument_id"] != "NVDA" for row in body["rows"])
    missing = client.get("/api/observer/NOSUCH")
    assert missing.status_code == 404


def test_dashboard_follows_the_ready_signal(client):
    from app.services.live_feed import TAPE

    idle = client.get("/api/dashboard").json()
    assert idle["orders_sent"] is False
    assert idle["follow"] is None
    TAPE.quotes["XAUUSD"] = {"status": "delayed", "price": 2550.0, "vendor_symbol": "GC=F", "age_seconds": 5, "note": "COMEX gold futures via Yahoo Finance."}
    board = client.get("/api/observer").json()
    assert board["follow"]["instrument_id"] == "XAUUSD"
    assert board["follow"]["action"] == "BUY"
    assert board["follow"]["orders_sent"] is False
    assert board["follow"]["entry"] is not None
    body = client.get("/api/dashboard").json()
    assert body["follow"]["headline"] == "Follow BUY XAUUSD"
    assert body["follow"]["stop"] is not None
    assert body["orders_sent"] is False


def test_each_signal_is_notified_once_with_the_time_it_appeared(client):
    client.get("/api/observer")
    first = client.get("/api/alerts")
    assert first.status_code == 200
    alerts = first.json()["alerts"]
    assert alerts
    gold = next(item for item in alerts if item["instrument_id"] == "XAUUSD")
    assert gold["action"] == "BUY"
    assert "PKT" in gold["appeared_label"]
    assert gold["signal_label"]
    assert "appeared at" in gold["message"]
    again = client.get("/api/observer")
    assert again.status_code == 200
    second = client.get("/api/alerts").json()["alerts"]
    assert len(second) == len(alerts)


def test_health_and_dashboard_show_simulation_and_execution_off(client):
    health = client.get("/api/health")
    assert health.status_code == 200
    assert health.json()["automated_execution"] is False
    dashboard = client.get("/api/dashboard")
    assert dashboard.status_code == 200
    body = dashboard.json()
    assert body["automated_execution"] is False
    assert body["data_feed"]["status"] == "simulated"
    assert body["broker"]["connected"] is False
    assert body["macro"]["status"] == "unavailable"
    assert body["order_book"]["status"] == "unavailable"


def test_xauusd_fixture_is_labeled_and_uses_the_strategy(client):
    instruments = client.get("/api/instruments").json()["instruments"]
    gold = next(item for item in instruments if item["id"] == "XAUUSD")
    assert gold["data_status"] == "simulated"
    assert gold["executable"] is False
    assert gold["availability"] == "unverified"
    nvda = next(item for item in instruments if item["id"] == "NVDA")
    assert nvda["executable"] is False
    assert nvda["data_status"] == "unavailable"
    chart = client.get("/api/charts/XAUUSD?timeframe=M15")
    assert chart.status_code == 200
    payload = chart.json()
    assert payload["source"] == "simulated_fixture"
    assert payload["data_status"] == "simulated"
    assert payload["candles"]
    assert payload["decision"]["action"] == "BUY"
    assert payload["decision"]["score_is_probability"] is False


def test_scanner_does_not_rank_missing_data_as_a_trade(client):
    body = client.get("/api/scanner").json()
    missing = next(item for item in body["results"] if item["instrument_id"] == "NVDA")
    assert missing["qualified"] is False
    assert missing["action"] == "NO_TRADE"
    assert body["results"][0]["qualified"] is True


def test_backtest_replay_and_paper_share_the_fixture_decision(client):
    replay = client.post("/api/replay", json={"instrument_id": "XAUUSD", "as_of": "2026-01-05T21:45:00+00:00", "timeframe": "M15"})
    assert replay.status_code == 200
    assert replay.json()["action"] == "BUY"
    assert replay.json()["replay"]["lookahead"] is False
    earlier = client.post("/api/replay", json={"instrument_id": "XAUUSD", "as_of": "2026-01-05T10:00:00+00:00", "timeframe": "M15"})
    assert earlier.json()["action"] != "BUY"
    backtest = client.post("/api/backtests", json={"instrument_id": "XAUUSD", "timeframe": "M15", "spread": 0, "slippage": 0})
    assert backtest.status_code == 200
    assert backtest.json()["data_status"] == "simulated"
    assert backtest.json()["trades"]
    assert backtest.json()["metrics"]["is_proof_of_future_profit"] is False
    paper = client.post("/api/paper/XAUUSD")
    assert paper.status_code == 200
    assert paper.json()["broker_submitted"] is False
    assert paper.json()["trades"][0]["broker_submitted"] is False


def test_live_order_is_rejected_without_a_broker_and_automation_resets(client):
    rejected = client.post(
        "/api/execution/orders",
        json={"instrument_id": "XAUUSD", "side": "buy", "volume": 0.1, "price": 2650, "data_status": "simulated", "spread": 0.2, "equity": 100000},
    )
    assert rejected.status_code == 200
    body = rejected.json()
    assert body["state"] == "REJECTED"
    assert body["filled"] is False
    assert body["problems"]
    armed = client.post("/api/execution/arm")
    assert armed.json()["persisted"] is False
    assert client.get("/api/health").json()["automated_execution"] is True
    client.post("/api/execution/disarm")
    assert client.get("/api/health").json()["automated_execution"] is False


def test_research_override_does_not_change_production_until_approved(client):
    before = client.get("/api/strategy").json()["production"]["min_rr"]
    experiment = client.post("/api/research/experiments", json={"name": "wider target", "overrides": {"min_rr": 3}})
    assert experiment.status_code == 200
    refused = client.post("/api/research/promote", json={"experiment_id": experiment.json()["id"], "approve": False})
    assert refused.json()["promoted"] is False
    assert client.get("/api/strategy").json()["production"]["min_rr"] == before
    approved = client.post("/api/research/promote", json={"experiment_id": experiment.json()["id"], "approve": True, "notes": "explicit"})
    assert approved.json()["promoted"] is True
    assert client.get("/api/strategy").json()["production"]["min_rr"] == 3


def test_paper_market_uses_only_a_fresh_public_price(client):
    from app.services.live_feed import TAPE

    TAPE.quotes.clear()
    rejected = client.post("/api/paper/market", json={"instrument_id": "EURUSD", "side": "buy", "volume": 0.1}).json()
    assert rejected["filled"] is False
    assert rejected["broker_submitted"] is False
    TAPE.quotes["EURUSD"] = {"instrument_id": "EURUSD", "price": 1.0817, "status": "live", "source": "yahoo_finance", "vendor_symbol": "EURUSD=X", "note": "Yahoo Finance currency rate."}
    filled = client.post("/api/paper/market", json={"instrument_id": "EURUSD", "side": "buy", "volume": 0.1}).json()
    assert filled["filled"] is True
    assert filled["broker_submitted"] is False
    assert filled["price"] == 1.0817
    TAPE.quotes.clear()


def test_broker_discovery_reports_missing_credentials(client):
    body = client.post("/api/broker/discover").json()
    assert body["connected"] is False
    assert "EXNESS_API_KEY" in body["missing"]
    paper = client.post("/api/paper/XAUUSD")
    assert paper.status_code == 200
    assert paper.json()["broker_submitted"] is False
    backtest = client.post("/api/backtests", json={"instrument_id": "XAUUSD", "timeframe": "M15"})
    assert backtest.status_code == 200
    assert backtest.json()["data_status"] == "simulated"


def test_saved_exness_credentials_are_not_returned(client):
    secret = "local-only-private-key-value"
    saved = client.put(
        "/api/settings/exness",
        json={"api_key": "key-id", "account_id": "10001", "gateway_url": "https://api.exness.com/", "private_key": secret},
    )
    assert saved.status_code == 200
    encoded = saved.text
    assert secret not in encoded
    assert "key-id" not in encoded
    assert saved.json()["present"]["private_key"] is True
    assert saved.json()["configured"] is True
    assert saved.json()["values_returned"] is False
    status = client.get("/api/settings/exness")
    assert secret not in status.text
    cleared = client.put("/api/settings/exness", json={"clear": True})
    assert cleared.json()["configured"] is False
    assert secret not in cleared.text
    macro = client.get("/api/macro").json()
    assert macro["events"] == []
    assert macro["status"] == "unavailable"


def test_unsigned_caller_cannot_change_broker_or_controls(client, monkeypatch):
    monkeypatch.setenv("CURSOR_APP_ID", "app_test")
    monkeypatch.delenv("LIQUIDITYPRO_LOCAL_AUTH", raising=False)
    for path, kwargs in (
        ("/api/settings/exness", {"json": {"gateway_url": "https://evil.example"}}),
        ("/api/broker/discover", {}),
        ("/api/execution/arm", {}),
        ("/api/risk/kill-switch", {"params": {"enabled": True}}),
        ("/api/research/promote", {"json": {"experiment_id": "missing", "approve": True}}),
    ):
        response = client.post(path, **kwargs) if path != "/api/settings/exness" else client.put(path, **kwargs)
        assert response.status_code == 401
    assert client.get("/api/health").status_code == 200
    assert client.get("/api/dashboard").status_code == 401


def test_broker_address_must_be_an_exness_https_host(client):
    secret = "local-only-private-key-value"
    for gateway in ("http://127.0.0.1", "https://evil.example", "https://user:pass@api.exness.com", "https://api.exness.com.evil.com"):
        rejected = client.put(
            "/api/settings/exness",
            json={"api_key": "key-id", "account_id": "10001", "gateway_url": gateway, "private_key": secret},
        )
        assert rejected.status_code == 422
    saved = client.put(
        "/api/settings/exness",
        json={"api_key": "key-id", "account_id": "10001", "gateway_url": "https://api.exness.com/steal", "private_key": secret},
    )
    assert saved.status_code == 422
    client.put("/api/settings/exness", json={"clear": True})


def test_risk_update_caps_at_two_percent(client):
    updated = client.put("/api/risk", json={"risk_fraction": 0.9, "max_risk_fraction": 0.9})
    assert updated.status_code == 200
    assert updated.json()["risk_fraction"] <= 0.02
    killed = client.post("/api/risk/kill-switch", params={"enabled": True})
    assert killed.json()["enabled"] is True
