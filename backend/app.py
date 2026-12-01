"""Optional FastAPI back-end for AME Rabbit Smart Farm.

The Android app works fully offline without it. Run it on your own server
when you want:
  * server-side least-cost feed optimisation (SciPy HiGHS) for very large
    ingredient lists,
  * an AI proxy so the provider API key stays on YOUR server (never in the
    APK): set AME_AI_PROVIDER=anthropic|openai, AME_AI_KEY, AME_AI_MODEL
    and optionally AME_AI_BASE_URL; protect the endpoint with AME_API_TOKEN.

Start:  pip install -r backend/requirements.txt
        uvicorn backend.app:app --host 0.0.0.0 --port 8080
"""
from __future__ import annotations

import html
import json
import os
from datetime import date, datetime, timezone
from pathlib import Path

from fastapi import Body, Depends, FastAPI, Header, HTTPException, Request
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

try:
    from .rabbit_core import inbreeding, least_cost_feed, mating_schedule, thi_rabbit
except ImportError:  # executed as a script from backend/
    from rabbit_core import inbreeding, least_cost_feed, mating_schedule, thi_rabbit

app = FastAPI(title="AME Rabbit Smart Farm API", version="1.0.0")


def require_token(authorization: str | None = Header(default=None)) -> None:
    token = os.environ.get("AME_API_TOKEN")
    if not token:
        raise HTTPException(503, "Server not configured: set AME_API_TOKEN")
    if authorization != f"Bearer {token}":
        raise HTTPException(401, "Invalid token")


class Ingredient(BaseModel):
    id: str
    price: float = Field(ge=0)
    min: float = Field(0, ge=0, le=100, description="min inclusion %")
    max: float = Field(100, ge=0, le=100, description="max inclusion %")
    stock: float | None = Field(None, ge=0, description="kg available")
    n: dict[str, float]


class Bound(BaseModel):
    key: str
    min: float | None = None
    max: float | None = None


class FeedRequest(BaseModel):
    ingredients: list[Ingredient]
    bounds: list[Bound]
    batch_kg: float = Field(100, gt=0)


class Animal(BaseModel):
    id: str
    sire: str | None = None
    dam: str | None = None


class ChatRequest(BaseModel):
    system: str = ""
    messages: list[dict[str, str]]


@app.get("/health")
def health() -> dict:
    return {"status": "ok", "version": app.version}


@app.post("/feed/optimize", dependencies=[Depends(require_token)])
def feed_optimize(req: FeedRequest) -> dict:
    r = least_cost_feed([i.model_dump() for i in req.ingredients],
                        [b.model_dump(exclude_none=True) for b in req.bounds], req.batch_kg)
    return {"status": r.status, "fractions": r.fractions, "cost_per_kg": r.cost_per_kg, "profile": r.profile,
            "valid": r.status == "optimal"}


@app.post("/pedigree/inbreeding", dependencies=[Depends(require_token)])
def pedigree(animals: list[Animal]) -> dict:
    return inbreeding({a.id: (a.sire, a.dam) for a in animals})


@app.get("/calendar/{mating_date}")
def calendar(mating_date: date) -> dict:
    return {k: v.isoformat() for k, v in mating_schedule(mating_date).items()}


@app.get("/thi")
def thi(temp_c: float, rh: float) -> dict:
    return {"thi": thi_rabbit(temp_c, rh)}


@app.post("/ai/chat", dependencies=[Depends(require_token)])
def ai_chat(req: ChatRequest) -> dict:
    import httpx  # imported lazily: only needed for the proxy

    provider = os.environ.get("AME_AI_PROVIDER", "")
    key = os.environ.get("AME_AI_KEY", "")
    model = os.environ.get("AME_AI_MODEL", "")
    if not (provider and key and model):
        raise HTTPException(503, "AI proxy not configured")
    if provider == "anthropic":
        base = os.environ.get("AME_AI_BASE_URL", "https://api.anthropic.com")
        r = httpx.post(f"{base}/v1/messages", timeout=90, headers={
            "x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json"},
            json={"model": model, "max_tokens": 1500, "system": req.system, "messages": req.messages})
        r.raise_for_status()
        return {"text": "\n".join(c["text"] for c in r.json()["content"] if c.get("type") == "text")}
    base = os.environ.get("AME_AI_BASE_URL", "")
    if not base:
        raise HTTPException(503, "AME_AI_BASE_URL required for OpenAI-compatible providers")
    r = httpx.post(f"{base}/chat/completions", timeout=90, headers={"authorization": f"Bearer {key}"},
                   json={"model": model, "messages": [{"role": "system", "content": req.system}, *req.messages]})
    r.raise_for_status()
    return {"text": r.json()["choices"][0]["message"]["content"]}


# ---------------------------------------------------------------- farm relay
def data_dir() -> Path:
    d = Path(os.environ.get("AME_DATA_DIR", "ame_data"))
    for sub in ("packages", "backups"):
        (d / sub).mkdir(parents=True, exist_ok=True)
    return d


def _now() -> str:
    return datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")


@app.post("/sync/packages", dependencies=[Depends(require_token)])
def sync_upload(pkg: dict = Body(...)) -> dict:
    """Stores a field package from a worker phone (append-only)."""
    if pkg.get("format") != "ame-field-sync-1" or not isinstance(pkg.get("entries"), list):
        raise HTTPException(400, "not an AME field package")
    pid = "".join(c for c in str(pkg.get("package_id", "")) if c.isalnum() or c in "-_")[:80]
    if not pid:
        raise HTTPException(400, "package_id missing")
    d = data_dir() / "packages"
    if any(p.name.endswith(f"_{pid}.json") for p in d.iterdir()):
        return {"stored": False, "duplicate": True}
    (d / f"{_now()}_{pid}.json").write_text(json.dumps(pkg), encoding="utf-8")
    return {"stored": True}


@app.get("/sync/packages", dependencies=[Depends(require_token)])
def sync_list(since: str = "") -> dict:
    """Packages received after `since` (opaque cursor returned as `until`)."""
    files = sorted(p for p in (data_dir() / "packages").iterdir() if p.suffix == ".json")
    new = [p for p in files if p.name > since]
    return {
        "packages": [json.loads(p.read_text(encoding="utf-8")) for p in new[:200]],
        "until": new[:200][-1].name if new else since,
    }


@app.post("/backup/upload", dependencies=[Depends(require_token)])
async def backup_upload(request: Request, x_file_name: str = Header(default="backup.amebak")) -> dict:
    body = await request.body()
    if not body.startswith(b"AMEENC1"):
        raise HTTPException(400, "only encrypted AME backups are accepted")
    name = "".join(c for c in x_file_name if c.isalnum() or c in "-_.")[:100] or "backup.amebak"
    d = data_dir() / "backups"
    (d / f"{_now()}_{name}").write_bytes(body)
    keep = int(os.environ.get("AME_KEEP_BACKUPS", "12"))
    for old in sorted(d.iterdir())[:-keep]:
        old.unlink()
    return {"stored": True, "bytes": len(body)}


@app.post("/dashboard/summary", dependencies=[Depends(require_token)])
def dashboard_upload(summary: dict = Body(...)) -> dict:
    (data_dir() / "summary.json").write_text(json.dumps(summary), encoding="utf-8")
    return {"stored": True}


def render_dashboard(s: dict) -> str:
    e = html.escape

    def num(v, digits=1):
        return "-" if v is None else (f"{v:.{digits}f}" if isinstance(v, float) else str(v))

    cards = []
    for f in s.get("farms", []):
        alerts = "".join(
            f'<li class="{e(str(a.get("severity", "")))}">{e(str(a.get("title", "")))}</li>' for a in f.get("alerts", [])
        ) or "<li>لا تنبيهات مفتوحة</li>"
        rows = [
            ("الأرانب", f.get("rabbits")), ("الأمهات", f.get("does")), ("الذكور", f.get("bucks")),
            ("الحوامل", f.get("pregnant")), ("المرضعات", f.get("lactating")), ("المواليد", f.get("kits")),
            ("التسمين", f.get("fattening")), ("المرضى", f.get("sick")), ("المعزولة", f.get("isolated")),
            ("ولادات 7 أيام", f.get("kindlings_7d")), ("علف 7 أيام كغ", f.get("feed_7d_kg")),
            ("الحرارة °م", f.get("temp_c")), ("الرطوبة %", f.get("humidity_pct")), ("الأمونيا", f.get("nh3_ppm")),
            (f"إيراد الشهر {e(str(f.get('currency', '')))}", f.get("income_month")),
            (f"مصروف الشهر {e(str(f.get('currency', '')))}", f.get("expense_month")),
        ]
        kpis = "".join(f"<div class=k><b>{num(v)}</b><span>{e(k)}</span></div>" for k, v in rows)
        cards.append(f"<section><h2>{e(str(f.get('name', '')))}</h2><div class=grid>{kpis}</div>"
                     f"<h3>التنبيهات</h3><ul>{alerts}</ul></section>")
    tasks = "".join(f"<li>{e(str(t.get('due')))} — {e(str(t.get('title')))}</li>" for t in s.get("tasks_due", [])) or "<li>لا مهام مستحقة</li>"
    return f"""<!doctype html><html lang=ar dir=rtl><head><meta charset=utf-8>
<meta name=viewport content="width=device-width,initial-scale=1"><meta http-equiv=refresh content=300>
<title>AME Rabbit Smart Farm</title><style>
body{{font-family:system-ui,Tahoma,sans-serif;margin:0;background:#f4f7f4;color:#1b1b1b}}
header{{background:#1b5e20;color:#fff;padding:14px 18px}}main{{padding:14px;max-width:1100px;margin:auto}}
section{{background:#fff;border-radius:10px;padding:12px 16px;margin-bottom:14px;box-shadow:0 1px 3px #0002}}
.grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(120px,1fr));gap:8px}}
.k{{background:#eef5ec;border-radius:8px;padding:8px;text-align:center}}.k b{{display:block;font-size:20px}}
.k span{{font-size:12px;color:#555}}li.critical,li.high{{color:#c62828;font-weight:bold}}li.medium{{color:#ef6c00}}
</style></head><body><header><b>AME Rabbit Smart Farm</b> — لوحة المتابعة (قراءة فقط) •
آخر تحديث {e(str(s.get('generated_at', ''))[:16].replace('T', ' '))}</header><main>{''.join(cards)}
<section><h2>مهام مستحقة</h2><ul>{tasks}</ul></section></main></body></html>"""


@app.get("/dashboard", response_class=HTMLResponse)
def dashboard(token: str = "") -> str:
    """Read-only web view. Open /dashboard?token=<AME_DASHBOARD_TOKEN or AME_API_TOKEN>."""
    expected = os.environ.get("AME_DASHBOARD_TOKEN") or os.environ.get("AME_API_TOKEN")
    if not expected or token != expected:
        raise HTTPException(401, "add ?token=…")
    f = data_dir() / "summary.json"
    if not f.exists():
        return "<p dir=rtl>لم يُنشر ملخص بعد — فعّل «نشر لوحة المتابعة» في التطبيق.</p>"
    return render_dashboard(json.loads(f.read_text(encoding="utf-8")))
