SHELL := /bin/bash
.DEFAULT_GOAL := help

GREEN  := \033[0;32m
YELLOW := \033[0;33m
RESET  := \033[0m

## up: Start Nginx, API, cleanup daemon, and health poller
.PHONY: up
up: _dirs _build
	@echo -e "$(GREEN)Starting infrastructure...$(RESET)"
	docker compose up -d
	@sleep 2
	@echo -e "$(GREEN)Starting cleanup daemon...$(RESET)"
	@nohup bash platform/cleanup_daemon.sh > logs/daemon-boot.log 2>&1 &
	@echo $$! > /tmp/sandbox-daemon.pid
	@echo -e "$(GREEN)Starting health poller...$(RESET)"
	@nohup python3 monitor/health_poller.py > logs/poller-boot.log 2>&1 &
	@echo $$! > /tmp/sandbox-poller.pid
	@sleep 1
	@echo ""
	@echo -e "$(GREEN)✅  Platform is up!$(RESET)"
	@echo "    Nginx:       http://localhost/"
	@echo "    Control API: http://localhost:8080/"
	@echo "    API Docs:    http://localhost:8080/docs"

## down: Stop everything and destroy all environments
.PHONY: down
down:
	@echo -e "$(YELLOW)Stopping platform...$(RESET)"
	@for f in envs/*.json; do \
		[ -f "$$f" ] || continue; \
		ENV_ID=$$(grep -o '"id": *"[^"]*"' "$$f" | sed 's/.*: *"//;s/"//'); \
		echo "  Destroying $$ENV_ID..."; \
		bash platform/destroy_env.sh "$$ENV_ID" || true; \
	done
	@[ -f /tmp/sandbox-daemon.pid ] && kill $$(cat /tmp/sandbox-daemon.pid) 2>/dev/null || true
	@[ -f /tmp/sandbox-poller.pid ] && kill $$(cat /tmp/sandbox-poller.pid) 2>/dev/null || true
	@rm -f /tmp/sandbox-daemon.pid /tmp/sandbox-poller.pid
	docker compose down
	@echo -e "$(GREEN)✅  Platform stopped.$(RESET)"

## create: Create a new sandbox environment (interactive)
.PHONY: create
create:
	@read -p "Environment name: " NAME; \
	read -p "TTL in seconds [1800]: " TTL; \
	TTL=$${TTL:-1800}; \
	bash platform/create_env.sh "$$NAME" "$$TTL"

## destroy: Destroy a specific environment (ENV=env-abc123)
.PHONY: destroy
destroy:
	@[ -n "$(ENV)" ] || (echo "❌  Usage: make destroy ENV=<env-id>"; exit 1)
	bash platform/destroy_env.sh $(ENV)

## logs: Tail app logs for an environment (ENV=env-abc123)
.PHONY: logs
logs:
	@[ -n "$(ENV)" ] || (echo "❌  Usage: make logs ENV=<env-id>"; exit 1)
	tail -f logs/$(ENV)/app.log

## health: Show health status of all active environments
.PHONY: health
health:
	@echo ""
	@echo "Active Environment Health"
	@echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
	@COUNT=0; \
	for f in envs/*.json; do \
		[ -f "$$f" ] || continue; COUNT=$$((COUNT+1)); \
		ID=$$(grep -o '"id": *"[^"]*"' "$$f" | sed 's/.*: *"//;s/"//'); \
		NAME=$$(grep -o '"name": *"[^"]*"' "$$f" | sed 's/.*: *"//;s/"//'); \
		STATUS=$$(grep -o '"status": *"[^"]*"' "$$f" | sed 's/.*: *"//;s/"//'); \
		EXPIRES=$$(grep -o '"expires_at": *[0-9]*' "$$f" | sed 's/.*: *//'); \
		REMAINING=$$((EXPIRES - $$(date +%s))); \
		printf "  %-20s %-15s status=%-12s ttl=%ds\n" "$$ID" "$$NAME" "$$STATUS" "$$REMAINING"; \
	done; \
	[ "$$COUNT" -gt 0 ] || echo "  (no active environments)"
	@echo ""

## simulate: Run an outage simulation
.PHONY: simulate
simulate:
	@[ -n "$(ENV)" ] && [ -n "$(MODE)" ] || \
		(echo "❌  Usage: make simulate ENV=<env-id> MODE=<crash|pause|network|recover|stress>"; exit 1)
	bash platform/simulate_outage.sh --env $(ENV) --mode $(MODE)

## status: Show platform component status
.PHONY: status
status:
	@echo ""
	@docker ps --format "  {{.Names}}\t{{.Status}}" \
		--filter "name=sandbox-nginx" --filter "name=sandbox-api" 2>/dev/null || true
	@printf "  cleanup-daemon\t"; \
		[ -f /tmp/sandbox-daemon.pid ] && kill -0 $$(cat /tmp/sandbox-daemon.pid) 2>/dev/null \
		&& echo "running" || echo "stopped"
	@printf "  health-poller\t"; \
		[ -f /tmp/sandbox-poller.pid ] && kill -0 $$(cat /tmp/sandbox-poller.pid) 2>/dev/null \
		&& echo "running" || echo "stopped"
	@echo ""

## clean: Wipe ALL state, logs, archives (nuclear)
.PHONY: clean
clean:
	@read -p "⚠️  Delete all state and logs? [y/N]: " C; [ "$$C" = "y" ] || exit 1
	rm -rf envs/* logs/* nginx/conf.d/*.conf
	@echo "✅  Wiped."

## help: Show this help
.PHONY: help
help:
	@echo ""
	@echo "DevOps Sandbox — Commands"
	@echo "━━━━━━━━━━━━━━━━━━━━━━━━━"
	@grep -E '^## ' $(MAKEFILE_LIST) | sed 's/## /  make /'
	@echo ""

.PHONY: _dirs
_dirs:
	@mkdir -p envs logs logs/archived nginx/conf.d

.PHONY: _build
_build:
	@echo -e "$(GREEN)Building demo-app image...$(RESET)"
	docker build -t sandbox-demo-app demo-app/ -q
	@docker network create sandbox-global 2>/dev/null || true
