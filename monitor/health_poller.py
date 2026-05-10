#!/usr/bin/env python3
import json, os, subprocess, time
from pathlib import Path

POLL_INTERVAL     = 30
FAILURE_THRESHOLD = 3
BASE_DIR = Path(__file__).parent.parent
ENV_DIR  = BASE_DIR / "envs"
LOG_DIR  = BASE_DIR / "logs"
PID_FILE = Path("/tmp/sandbox-poller.pid")
failure_counts = {}

def read_all_states():
    states = []
    for f in sorted(ENV_DIR.glob("*.json")):
        try: states.append(json.loads(f.read_text()))
        except: pass
    return states

def update_status(state_file, new_status):
    try:
        data = json.loads(state_file.read_text())
        data["status"] = new_status
        tmp = Path(str(state_file) + ".tmp")
        tmp.write_text(json.dumps(data, indent=2))
        tmp.rename(state_file)
    except Exception as e:
        print(f"  WARNING: {e}")

def get_container_ip(container_name):
    """Get container IP directly from docker inspect — no DNS needed."""
    try:
        result = subprocess.run(
            ["docker", "inspect", container_name],
            capture_output=True, text=True, timeout=5
        )
        d = json.loads(result.stdout)
        nets = d[0]["NetworkSettings"]["Networks"]
        for name, net in nets.items():
            if net.get("IPAddress"):
                return net["IPAddress"]
    except Exception as e:
        print(f"  WARNING: Could not get IP for {container_name}: {e}")
    return None

def poll_env(state):
    env_id         = state.get("id", "unknown")
    container_name = state.get("container", "")
    log_file       = LOG_DIR / env_id / "health.log"
    state_file     = ENV_DIR / f"{env_id}.json"
    log_file.parent.mkdir(parents=True, exist_ok=True)

    # Get container IP and hit port 8080 directly — bypasses nginx and
    # host networking entirely, works regardless of EC2 firewall rules
    ip = get_container_ip(container_name)
    if not ip:
        print(f"  [{env_id}] Could not get container IP — is it running?")
        return

    url = f"http://{ip}:8080/health"

    t0 = time.monotonic()
    try:
        result = subprocess.run(
            ["curl", "-s", "-o", "/dev/null", "-w", "%{http_code}",
             "--max-time", "5", url],
            capture_output=True, text=True, timeout=10
        )
        http_status = int(result.stdout.strip()) if result.stdout.strip().isdigit() else None
        error_msg   = result.stderr.strip() if result.returncode != 0 else None
    except Exception as e:
        http_status = None
        error_msg   = str(e)

    latency_ms = round((time.monotonic() - t0) * 1000, 1)
    success    = http_status is not None and 200 <= http_status < 300

    record = {
        "timestamp": time.time(), "env_id": env_id, "url": url,
        "http_status": http_status, "latency_ms": latency_ms, "ok": success,
    }
    if error_msg:
        record["error"] = error_msg

    with open(log_file, "a") as f:
        f.write(json.dumps(record) + "\n")

    if success:
        failure_counts[env_id] = 0
        if state.get("status") == "degraded":
            update_status(state_file, "running")
            print(f"  [{env_id}] Recovered -> status reset to running")
        else:
            print(f"  [{env_id}] OK (HTTP {http_status}, {latency_ms}ms)")
    else:
        failure_counts[env_id] = failure_counts.get(env_id, 0) + 1
        count = failure_counts[env_id]
        print(f"  [{env_id}] FAILED {count}/{FAILURE_THRESHOLD} (HTTP={http_status})"
              + (f" — {error_msg}" if error_msg else ""))
        if count >= FAILURE_THRESHOLD and state.get("status") != "degraded":
            print(f"\n  DEGRADED: {env_id} failed {count} consecutive checks!\n")
            update_status(state_file, "degraded")

def main():
    PID_FILE.write_text(str(os.getpid()))
    print(f"Health poller started (PID={os.getpid()}, interval={POLL_INTERVAL}s)")
    print(f"  Strategy: hit container IP:8080 directly (bypasses host networking)")
    while True:
        states = read_all_states()
        if not states:
            print(f"[{time.strftime('%H:%M:%S')}] No active environments.")
        else:
            print(f"\n[{time.strftime('%H:%M:%S')}] Polling {len(states)} environment(s)...")
            for state in states:
                if state.get("status") == "crashed":
                    continue
                try:
                    poll_env(state)
                except Exception as e:
                    print(f"  ERROR: {e}")
        time.sleep(POLL_INTERVAL)

if __name__ == "__main__":
    main()
