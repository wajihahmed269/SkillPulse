# SkillPulse DevOps Portfolio Project

SkillPulse is a small three-tier learning tracker used to demonstrate a practical DevOps upgrade: Docker Compose for local runtime, Kubernetes with multi-environment Kustomize overlays, GitHub Actions CI/CD, security scanning, observability, backups, and rollback hygiene.

## STAR Summary

**Situation:** The original app was a simple Go, MySQL, and Nginx stack with basic container deployment. It needed a stronger delivery story that showed how a real service can be built, secured, deployed, observed, and recovered.

**Task:** Turn the project into a recruiter-friendly DevOps portfolio example without redesigning the application itself.

**Action:** Added hardened Docker images, Docker Compose validation, Kustomize overlays for `dev`, `stg`, and `prod`, GitHub Actions CI/CD, Trivy and Gitleaks scanning, Prometheus and Grafana, MySQL backup/restore scripts, NetworkPolicy, HPA, RBAC, and rollback workflows.

**Result:** The Compose runtime has been validated locally: frontend returns HTTP 200, backend `/health` returns HTTP 200, `/api/dashboard` returns data, `/api/skills` returns data, MySQL works, and Nginx reverse proxying works.

## Architecture

```text
Browser -> Nginx frontend -> Go API -> MySQL
                    |             |
                    |             +-- /health and /metrics
                    +-- reverse proxy for /api and /health
```

| Layer | Runtime | Purpose |
|---|---|---|
| Frontend | Nginx non-root container | Static UI and reverse proxy |
| Backend | Go + Gin | REST API and Prometheus metrics |
| Database | MySQL 8.4 | Skills and learning logs |
| Local runtime | Docker Compose | Fast validation path |
| Kubernetes | Kustomize overlays | Multi-environment deployment model |

## Prerequisites

Install these before using the Kubernetes workflow:

- Docker
- kubectl
- kind
- make
- curl

Install `kind` on Linux:

```bash
curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.30.0/kind-linux-amd64
chmod +x ./kind
sudo mv ./kind /usr/local/bin/kind
```

Check your local setup:

```bash
make help
make preflight
make check-context
```

## Run Locally With Docker Compose

```bash
cp .env.example .env
docker compose up -d --build
curl http://localhost/
curl http://localhost/health
curl http://localhost/api/dashboard
curl http://localhost/api/skills
```

Compose maps the frontend as `80:8080`. The backend port is not published directly; Nginx proxies `/api` and `/health` to `backend:8080`. The backend connects to MySQL with `DB_HOST=db`.

Stop the local stack:

```bash
docker compose down -v
```

## Kubernetes With Kustomize

The Kubernetes layout is environment-aware:

```text
k8s/base/                 shared workloads, services, RBAC, NetworkPolicy, MySQL
k8s/overlays/dev/         local kind overlay, NodePort frontend, small resources
k8s/overlays/stg/         staging-style overlay, ClusterIP frontend, HPA
k8s/overlays/prod/        production-style overlay, ClusterIP frontend, HPA
k8s/observability/        local/dev Prometheus and Grafana bundle
k8s/kind-config.yaml      kind cluster and localhost port mappings
```

Common commands:

```bash
make preflight
make up
make status ENV=dev
make logs ENV=dev
make use-kind-context
make down
```

If your kubectl context points at an old EKS, AKS, GKE, production, staging, or remote cluster, `make check-context` warns before you apply anything. It does not switch contexts automatically.

## CI/CD And Rollback

GitHub Actions workflows:

| Workflow | Purpose |
|---|---|
| `ci.yml` | Build backend and frontend Docker images |
| `cd.yml` | Deploy Docker Compose stack to EC2 when enabled |
| `cd-k8s.yml` | Pin a selected Kustomize overlay to the CI commit SHA |
| `rollback.yml` | Manually repin an overlay to a known image tag |
| `security.yml` | Run Gitleaks and Trivy checks |

Set `DEPLOY_ENABLED=true` only when the required secrets and target are ready.

## DevSecOps

Security checks run in `security.yml`:

```bash
gitleaks detect --source .
trivy fs --severity HIGH,CRITICAL --ignore-unfixed .
docker build -t skillpulse-backend:scan ./backend
docker build -t skillpulse-frontend:scan ./frontend
trivy image --severity HIGH,CRITICAL --ignore-unfixed skillpulse-backend:scan
trivy image --severity HIGH,CRITICAL --ignore-unfixed skillpulse-frontend:scan
```

If a scan fails, upgrade the dependency or base image where possible. For secret findings, rotate the exposed credential before cleaning the repository.

## Observability

The `k8s/observability` bundle is local/dev only. It uses NodePort for kind access and should not be used as-is for shared staging or production clusters.

Create the Grafana admin Secret outside Git before applying the bundle:

```bash
kubectl create namespace skillpulse-observability --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic grafana-admin   -n skillpulse-observability   --from-literal=admin-user=admin   --from-literal=admin-password='<choose-a-local-password>'
make apply-observability
```

Local URLs after applying observability:

- Grafana: `http://localhost:30090`
- Prometheus: `http://localhost:30091`
- Backend metrics: `/metrics`

## Backup And Restore

Docker Compose backup:

```bash
make backup-compose
# equivalent: ./scripts/backup-mysql.sh --mode compose
```

Kubernetes backup:

```bash
make backup-k8s ENV=dev
# equivalent: ./scripts/backup-mysql.sh --mode k8s --namespace skillpulse-dev
```

Restore from a backup:

```bash
make restore ENV=dev FILE=backups/mysql/<file>.sql.gz
```

`mysql/init.sql` is the Compose source copy. If it changes, run:

```bash
make sync-init-sql
make check-init-sql
```

## Hardening Highlights

- Docker containers run as non-root where practical.
- Nginx writes runtime files under writable non-root paths.
- Kubernetes service accounts disable token automounting.
- RBAC grants no application API permissions by default.
- NetworkPolicy restricts frontend, backend, MySQL, DNS, and metrics traffic.
- HPA exists in staging and production overlays.
- Grafana credentials are created outside Git.

## Troubleshooting

**`kind: command not found`**

Run `make preflight`, then install kind:

```bash
curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.30.0/kind-linux-amd64
chmod +x ./kind
sudo mv ./kind /usr/local/bin/kind
```

**kubectl points to an old EKS, AKS, GKE, or remote context**

```bash
kubectl config current-context
make check-context
make use-kind-context
```

`make use-kind-context` switches only if `kind-skillpulse` already exists.

**Docker daemon not running**

Start Docker, then rerun:

```bash
make preflight
```

**Grafana Secret missing**

Create it before `make apply-observability`:

```bash
kubectl create secret generic grafana-admin   -n skillpulse-observability   --from-literal=admin-user=admin   --from-literal=admin-password='<choose-a-local-password>'
```

**Backup script usage**

Use flags, not positional arguments:

```bash
./scripts/backup-mysql.sh --mode compose
./scripts/backup-mysql.sh --mode k8s --namespace skillpulse-dev
```
