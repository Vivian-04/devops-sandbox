# DevOps Sandbox Platform

A self-service platform for spinning up isolated, short-lived application environments on a single Linux VM. Think of it as a miniature internal Heroku with a chaos engineering toggle.

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                      Linux VM (host)                        │
│                                                             │
│  ┌──────────────────────────────────────────────────────┐   │
│  │              docker-compose                          │   │
│  │                                                      │   │
│  │   ┌─────────────────┐    ┌─────────────────┐        │   │
│  │   │  sandbox-nginx  │    │   sandbox-api   │        │   │
│  │   │  (nginx, :80)   │    │ (FastAPI, :8080)│        │   │
│  │   └────────┬────────┘    └─────────────────┘        │   │
│  └────────────│─────────────────────────────────────────┘   │
│               │                                             │
│  ┌────────────│─── sandbox-global (Docker bridge) ───────┐  │
│  │            │                                          │  │
│  │   ┌────────▼────┐  ┌─────────────┐  ┌─────────────┐  │  │
│  │   │ env-a1b2    │  │ env-c3d4    │  │ env-e5f6    │  │  │
│  │   │ app:8080    │  │ app:8080    │  │ app:8080    │  │  │
│  │   └─────────────┘  └─────────────┘  └─────────────┘  │  │
│  └──────────────────────────────────────────────────────┘  │
│                                                             │
│  Background processes:                                      │
│  cleanup_daemon.sh  → checks TTL every 60s                  │
│  health_poller.py   → polls /health every 30s               │
└─────────────────────────────────────────────────────────────┘

Request flow:
  Browser → :80 → Nginx → /env-abc123/ → app container:8080
```

## Prerequisites

- Linux VM (Ubuntu 22.04+)
- Docker Engine 24+
- Docker Compose v2
- Python 3.11+
- make

```bash
sudo apt-get update && sudo apt-get install -y docker.io docker-compose-v2 python3 python3-pip make
sudo usermod -aG docker $USER && newgrp docker
```

## Quick Start

```bash
# 1. Clone the repo
git clone https://github.com/Vivian-04/devops-sandbox.git
cd devops-sandbox

# 2. Copy secrets template
cp .env.example .env

# 3. Start the platform
make up

# 4. Create your first environment
make create

# 5. Visit it
curl http://localhost/<env-id>/
```

## Full Demo Walkthrough

### 1. Start the platform
```bash
make up
make status
```

### 2. Create an environment
```bash
make create
# name: demo
# TTL: 300
```

### 3. Hit the app
```bash
curl http://localhost/<env-id>/
curl http://localhost/<env-id>/health
```

### 4. Check health monitoring
```bash
make health
tail -f logs/<env-id>/health.log
```

### 5. Simulate an outage
```bash
make simulate ENV=<env-id> MODE=crash
sleep 35
make health
```

### 6. Recover
```bash
make simulate ENV=<env-id> MODE=recover
curl http://localhost/<env-id>/health
```

### 7. Destroy manually
```bash
make destroy ENV=<env-id>
docker ps | grep env
ls envs/
ls nginx/conf.d/
```

### 8. Auto-destroy
Set a short TTL when creating. The cleanup daemon destroys it automatically:
```bash
tail -f logs/cleanup.log
```

## Makefile Commands

```
make up                             # Start Nginx + API + daemon + poller
make down                           # Stop everything, destroy all envs
make create                         # Create new env (interactive)
make destroy ENV=<id>               # Destroy specific env
make logs    ENV=<id>               # Tail env app logs
make health                         # Show all env health statuses
make simulate ENV=<id> MODE=<mode>  # Run outage simulation
make status                         # Show platform component status
make clean                          # Wipe all state and logs
```

## Outage Simulation Modes

| Mode | Effect | Recovery |
|------|--------|---------|
| crash | Kills the container | make simulate MODE=recover |
| pause | Freezes the container | make simulate MODE=recover |
| network | Disconnects from network | make simulate MODE=recover |
| recover | Heals whatever is broken | — |
| stress | 30s CPU spike | Auto-resolves |

## API Endpoints

| Method | Path | Description |
|--------|------|-------------|
| POST | /envs | Create environment |
| GET | /envs | List all environments |
| DELETE | /envs/:id | Destroy environment |
| GET | /envs/:id/logs | Last 100 lines of app.log |
| GET | /envs/:id/health | Last 10 health check results |
| POST | /envs/:id/outage | Trigger simulation |

Interactive docs: `http://<your-ec2-public-ip>:8080/docs`

## File Structure

```
devops-sandbox/
├── platform/
│   ├── create_env.sh       # spin up an env
│   ├── destroy_env.sh      # tear down an env
│   ├── cleanup_daemon.sh   # TTL reaper
│   ├── simulate_outage.sh  # chaos engineering
│   ├── api.py              # FastAPI control plane
│   └── requirements.txt
├── nginx/
│   ├── nginx.conf          # main config
│   └── conf.d/             # per-env configs (gitignored)
├── monitor/
│   └── health_poller.py    # 30s health polling
├── demo-app/
│   ├── app.py              # Flask demo app
│   ├── Dockerfile
│   └── requirements.txt
├── docker-compose.yml
├── Makefile
├── .env.example
└── README.md
```

## Known Limitations

1. No authentication on the control API
2. Single VM only — no distributed Docker support
3. Path-based routing requires apps to handle prefix correctly
4. stress mode requires stress-ng in the app container
5. No TLS — HTTP only
6. Health poller contacts containers directly on Docker network (bypasses nginx)
