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

import os
from datetime import date

from fastapi import Depends, FastAPI, Header, HTTPException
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
