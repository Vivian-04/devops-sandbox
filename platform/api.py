"""
platform/api.py
FastAPI control plane — wraps the shell scripts as HTTP endpoints.

Run: uvicorn api:app --host 0.0.0.0 --port 8080
Docs: http://localhost:8080/docs
"""

import glob, json, os, subprocess, time
from pathlib import Path
from typing import Optional
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel

BASE_DIR    = Path(__file__).parent.parent
ENV_DIR     = BASE_DIR / "envs"
LOG_DIR     = BASE_DIR / "logs"
SCRIPTS_DIR = BASE_DIR / "platform"

app = FastAPI(title="DevOps Sandbox API", version="1.0.0")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])


def _read_state(env_id):
    p = ENV_DIR / f"{env_id}.json"
    if not p.exists():
        raise HTTPException(404, f"Environment '{env_id}' not found.")
    try:
        return json.loads(p.read_text())
    except:
        raise HTTPException(500, "Corrupt state file.")


def _all_states():
    states = []
    for f in sorted(ENV_DIR.glob("*.json")):
        try:
            states.append(json.loads(f.read_text()))
        except:
            pass
    return states


def _run_script(script, *args, timeout=60):
    return subprocess.run(
        ["bash", str(SCRIPTS_DIR / script), *args],
        capture_output=True, text=True, timeout=timeout, cwd=str(BASE_DIR)
    )


class CreateEnvRequest(BaseModel):
    name: str
    ttl: Optional[int] = 1800


class OutageRequest(BaseModel):
    mode: str


# ── 1. POST /envs ──────────────────────────────────────────────
@app.post("/envs", status_code=201)
def create_env(body: CreateEnvRequest):
    result = _run_script("create_env.sh", body.name, str(body.ttl), timeout=90)
    if result.returncode != 0:
        raise HTTPException(500, {"error": "Failed to create.", "stderr": result.stderr})
    states = _all_states()
    if not states:
        raise HTTPException(500, "State file not found after creation.")
    newest = max(states, key=lambda s: s.get("created_at", 0))
    return {"environment": newest, "output": result.stdout}


# ── 2. GET /envs ───────────────────────────────────────────────
@app.get("/envs")
def list_envs():
    now = int(time.time())
    enriched = []
    for s in _all_states():
        s["ttl_remaining"] = max(0, s.get("expires_at", 0) - now)
        enriched.append(s)
    return {"environments": enriched, "count": len(enriched)}


# ── 3. DELETE /envs/{id} ───────────────────────────────────────
@app.delete("/envs/{env_id}")
def destroy_env(env_id: str):
    _read_state(env_id)
    result = _run_script("destroy_env.sh", env_id, timeout=60)
    if result.returncode != 0:
        raise HTTPException(500, {"error": "Failed to destroy.", "stderr": result.stderr})
    return {"message": f"Environment '{env_id}' destroyed."}


# ── 4. GET /envs/{id}/logs ─────────────────────────────────────
@app.get("/envs/{env_id}/logs")
def get_logs(env_id: str):
    _read_state(env_id)
    log_file = LOG_DIR / env_id / "app.log"
    if not log_file.exists():
        return {"env_id": env_id, "lines": [], "message": "No logs yet."}
    lines = log_file.read_text(errors="replace").splitlines()
    return {"env_id": env_id, "lines": lines[-100:], "total_lines": len(lines)}


# ── 5. GET /envs/{id}/health ───────────────────────────────────
@app.get("/envs/{env_id}/health")
def get_health(env_id: str):
    state = _read_state(env_id)
    health_file = LOG_DIR / env_id / "health.log"
    if not health_file.exists():
        return {"env_id": env_id, "records": [], "current_status": state.get("status")}
    records = []
    for line in health_file.read_text(errors="replace").splitlines()[-10:]:
        try:
            records.append(json.loads(line))
        except:
            records.append({"raw": line})
    return {"env_id": env_id, "current_status": state.get("status"), "records": records}


# ── 6. POST /envs/{id}/outage ──────────────────────────────────
@app.post("/envs/{env_id}/outage")
def trigger_outage(env_id: str, body: OutageRequest):
    _read_state(env_id)
    valid = {"crash", "pause", "network", "recover", "stress"}
    if body.mode not in valid:
        raise HTTPException(400, f"Invalid mode. Choose from: {sorted(valid)}")
    result = _run_script("simulate_outage.sh", "--env", env_id, "--mode", body.mode, timeout=30)
    if result.returncode != 0:
        raise HTTPException(500, {"error": "Simulation failed.", "stderr": result.stderr})
    return {"env_id": env_id, "mode": body.mode, "output": result.stdout}


# ── Platform health ────────────────────────────────────────────
@app.get("/health")
def api_health():
    return {"status": "ok", "service": "sandbox-api"}
