"""Tests for the optional back-end (reference implementations + API)."""
import json
from datetime import date
from pathlib import Path

import pytest

from backend.rabbit_core import inbreeding, least_cost_feed, mating_schedule, thi_rabbit

ROOT = Path(__file__).resolve().parents[1]
FIX = json.loads((ROOT / "test/fixtures/feed_case.json").read_text())


def test_least_cost_feed_fixture():
    r = least_cost_feed(FIX["ingredients"], FIX["bounds"], FIX["batch_kg"])
    assert r.status == "optimal"
    assert r.cost_per_kg == pytest.approx(1.4191667324, abs=1e-6)
    assert sum(r.fractions.values()) == pytest.approx(1.0)


def test_least_cost_feed_infeasible_is_not_returned_as_mix():
    sub = [i for i in FIX["ingredients"] if i["id"] in FIX["infeasible_ingredients"]]
    r = least_cost_feed(sub, FIX["bounds"])
    assert r.status == "infeasible" and r.fractions == {} and r.cost_per_kg is None


def test_inbreeding_known_values():
    ped = {"S": (None, None), "D": (None, None), "B1": ("S", "D"), "B2": ("S", "D"), "X": ("B1", "B2"),
           "H1": ("S", None), "H2": ("S", None), "Y": ("H1", "H2"), "Z": ("S", "B2"),
           "C1": ("B1", None), "C2": ("B2", None), "W": ("C1", "C2")}
    f = inbreeding(ped)
    assert f["X"] == pytest.approx(0.25)
    assert f["Y"] == pytest.approx(0.125)
    assert f["Z"] == pytest.approx(0.25)
    assert f["W"] == pytest.approx(0.0625)


def test_calendar_and_thi():
    s = mating_schedule(date(2026, 1, 1))
    assert s["kindling"] == date(2026, 2, 1)
    assert s["palpation"] == date(2026, 1, 13)
    assert thi_rabbit(30, 50) == pytest.approx(30 - 0.155 * 15.6)


def test_api_endpoints(monkeypatch):
    fastapi = pytest.importorskip("fastapi")
    from fastapi.testclient import TestClient
    from backend.app import app

    c = TestClient(app)
    assert c.get("/health").json()["status"] == "ok"
    assert c.post("/feed/optimize", json={"ingredients": [], "bounds": []}).status_code == 503
    monkeypatch.setenv("AME_API_TOKEN", "t")
    assert c.post("/feed/optimize", json={"ingredients": [], "bounds": []}).status_code == 401
    r = c.post("/feed/optimize", headers={"authorization": "Bearer t"},
               json={"ingredients": FIX["ingredients"], "bounds": FIX["bounds"], "batch_kg": 1000})
    assert r.status_code == 200 and r.json()["valid"] is True


def test_dashboard_render_escapes_and_shows_kpis():
    pytest.importorskip("fastapi")
    from backend.app import render_dashboard
    html_out = render_dashboard({"generated_at": "2026-12-01T10:00:00", "farms": [
        {"name": "<b>Farm</b>", "rabbits": 120, "temp_c": 24.5, "currency": "ILS",
         "alerts": [{"title": "High NH3", "severity": "high"}]}], "tasks_due": [{"due": "2026-12-01", "title": "Palpate D-1"}]})
    assert "&lt;b&gt;Farm&lt;/b&gt;" in html_out and "<b>Farm</b>" not in html_out
    assert "120" in html_out and "24.5" in html_out and "Palpate D-1" in html_out


def test_sync_relay_and_backup(monkeypatch, tmp_path):
    pytest.importorskip("fastapi")
    from fastapi.testclient import TestClient
    from backend.app import app
    monkeypatch.setenv("AME_API_TOKEN", "t")
    monkeypatch.setenv("AME_DATA_DIR", str(tmp_path))
    c = TestClient(app)
    h = {"authorization": "Bearer t"}
    pkg = {"format": "ame-field-sync-1", "package_id": "dev1-1", "entries": [{"op": "task_done"}]}
    assert c.post("/sync/packages", json=pkg, headers=h).json()["stored"] is True
    assert c.post("/sync/packages", json=pkg, headers=h).json()["duplicate"] is True
    r = c.get("/sync/packages", headers=h).json()
    assert len(r["packages"]) == 1
    assert c.get("/sync/packages", params={"since": r["until"]}, headers=h).json()["packages"] == []
    assert c.post("/backup/upload", content=b"plain", headers=h).status_code == 400
    assert c.post("/backup/upload", content=b"AMEENC1xyz", headers=h).json()["stored"] is True
    assert c.get("/dashboard").status_code == 401
