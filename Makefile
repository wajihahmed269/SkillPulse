CLUSTER ?= skillpulse
ENV ?= dev
NAMESPACE ?= skillpulse-$(ENV)
OVERLAY ?= k8s/overlays/$(ENV)
BACKEND_IMAGE ?= trainwithshubham/skillpulse-backend:$(ENV)
FRONTEND_IMAGE ?= trainwithshubham/skillpulse-frontend:$(ENV)
KIND_CONTEXT ?= kind-$(CLUSTER)

.PHONY: help preflight check-context use-kind-context up down build load apply apply-observability status logs mysql restart kustomize validate-kustomize backup backup-compose backup-k8s restore sync-init-sql check-init-sql

help: ## Show common developer commands
	@printf '%s\n' \
	  'Common commands:' \
	  '  make preflight' \
	  '  make up' \
	  '  make apply ENV=dev' \
	  '  make status ENV=dev' \
	  '  make use-kind-context' \
	  '  make apply-observability' \
	  '  make backup-compose' \
	  '  make backup-k8s ENV=dev' \
	  '  make down'

preflight: ## Check required local tools before kind workflow
	@missing=0; \
	if ! command -v docker >/dev/null 2>&1; then echo 'ERROR: docker is not installed or not on PATH.'; missing=1; else echo 'OK: docker found'; fi; \
	if command -v docker >/dev/null 2>&1; then if docker info >/dev/null 2>&1; then echo 'OK: docker daemon reachable'; else echo 'ERROR: docker daemon is not reachable. Start Docker and retry.'; missing=1; fi; fi; \
	if ! command -v kubectl >/dev/null 2>&1; then echo 'ERROR: kubectl is not installed or not on PATH.'; missing=1; else echo 'OK: kubectl found'; fi; \
	if ! command -v kind >/dev/null 2>&1; then \
	  echo 'ERROR: kind is not installed or not on PATH.'; \
	  echo 'Install kind with:'; \
	  echo '  curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.30.0/kind-linux-amd64'; \
	  echo '  chmod +x ./kind'; \
	  echo '  sudo mv ./kind /usr/local/bin/kind'; \
	  missing=1; \
	else echo 'OK: kind found'; fi; \
	if command -v kubectl >/dev/null 2>&1; then \
	  ctx=$$(kubectl config current-context 2>/dev/null || true); \
	  if [ -n "$$ctx" ]; then echo "Current kubectl context: $$ctx"; else echo 'WARN: no current kubectl context is set.'; fi; \
	fi; \
	if [ "$$missing" -ne 0 ]; then exit 1; fi

check-context: ## Show current kubectl context and warn on remote-looking contexts
	@ctx=$$(kubectl config current-context 2>/dev/null || true); \
	if [ -z "$$ctx" ]; then echo 'WARN: no current kubectl context is set.'; exit 0; fi; \
	echo "Current kubectl context: $$ctx"; \
	printf '%s\n' "$$ctx" | grep -Eiq 'eks|aks|gke|production|prod|staging|remote' && { \
	  echo 'WARN: this context looks remote or production-like.'; \
	  echo 'Local dev should use kind-skillpulse after make up creates the cluster.'; \
	  echo 'Run make use-kind-context only after that context exists.'; \
	} || true

use-kind-context: ## Switch kubectl to kind-skillpulse if it exists
	@kubectl config get-contexts $(KIND_CONTEXT) >/dev/null 2>&1 || { echo 'ERROR: context $(KIND_CONTEXT) does not exist. Run make up first, or create the kind cluster.'; exit 1; }
	kubectl config use-context $(KIND_CONTEXT)

up: preflight ## One-shot: build images, create kind cluster, load images, apply dev overlay
	$(MAKE) build
	kind create cluster --config k8s/kind-config.yaml --name $(CLUSTER)
	$(MAKE) use-kind-context
	$(MAKE) load
	$(MAKE) apply ENV=dev
	@echo
	@echo "  SkillPulse dev is live at http://localhost:8888"
	@echo

build: ## Build backend + frontend images for the selected environment tag
	docker build -t $(BACKEND_IMAGE) ./backend
	docker build -t $(FRONTEND_IMAGE) ./frontend

load: ## Load built images into the kind node
	kind load docker-image $(BACKEND_IMAGE) --name $(CLUSTER)
	kind load docker-image $(FRONTEND_IMAGE) --name $(CLUSTER)

apply: ## Apply selected Kustomize overlay, for example: make apply ENV=stg
	kubectl apply -k $(OVERLAY)
	kubectl rollout status statefulset/mysql -n $(NAMESPACE) --timeout=180s
	kubectl rollout status deployment/backend -n $(NAMESPACE) --timeout=120s
	kubectl rollout status deployment/frontend -n $(NAMESPACE) --timeout=120s

apply-observability: ## Apply Prometheus and Grafana bundle
	kubectl get secret grafana-admin -n skillpulse-observability >/dev/null
	kubectl apply -k k8s/observability
	kubectl rollout status deployment/prometheus -n skillpulse-observability --timeout=120s
	kubectl rollout status deployment/grafana -n skillpulse-observability --timeout=120s

kustomize: ## Render selected overlay without applying it
	kubectl kustomize $(OVERLAY)

validate-kustomize: ## Render all app overlays and observability
	$(MAKE) check-init-sql
	kubectl kustomize k8s/overlays/dev >/dev/null
	kubectl kustomize k8s/overlays/stg >/dev/null
	kubectl kustomize k8s/overlays/prod >/dev/null
	kubectl kustomize k8s/observability >/dev/null

sync-init-sql: ## Sync Compose MySQL init SQL into the Kustomize base
	cp mysql/init.sql k8s/base/init.sql

check-init-sql: ## Fail if Compose and Kubernetes init SQL drift
	cmp -s mysql/init.sql k8s/base/init.sql

status: ## Quick health snapshot for selected environment
	kubectl get pods,svc,hpa,networkpolicy -n $(NAMESPACE)

logs: ## Tail app workload logs for selected environment
	kubectl logs -n $(NAMESPACE) -l app.kubernetes.io/part-of=skillpulse --all-containers --tail=50 -f --max-log-requests=10

mysql: ## Open a mysql shell into the StatefulSet pod for selected environment
	kubectl exec -it -n $(NAMESPACE) mysql-0 -- mysql -u\$${MYSQL_USER:-skillpulse} -p skillpulse

restart: ## Rebuild + reload images, roll backend + frontend for selected environment
	$(MAKE) build ENV=$(ENV)
	$(MAKE) load ENV=$(ENV)
	kubectl rollout restart deployment/backend deployment/frontend -n $(NAMESPACE)
	kubectl rollout status deployment/backend -n $(NAMESPACE) --timeout=120s
	kubectl rollout status deployment/frontend -n $(NAMESPACE) --timeout=120s

backup: backup-k8s ## Backup MySQL for selected Kubernetes environment

backup-compose: ## Backup MySQL from Docker Compose
	./scripts/backup-mysql.sh --mode compose

backup-k8s: ## Backup MySQL from Kubernetes: make backup-k8s ENV=dev
	./scripts/backup-mysql.sh --mode k8s --namespace $(NAMESPACE)

restore: ## Restore MySQL backup: make restore FILE=backups/mysql/file.sql.gz
	@if [ -z "$(FILE)" ]; then echo "FILE is required"; exit 1; fi
	./scripts/restore-mysql.sh --mode k8s --namespace $(NAMESPACE) --file $(FILE)

down: ## Delete the kind cluster
	kind delete cluster --name $(CLUSTER)
