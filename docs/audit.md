# SkillPulse DevOps Upgrade Audit

## 1. Current Architecture

SkillPulse is a small three-tier learning tracker application.

- Frontend: static HTML, CSS, and vanilla JavaScript served by Nginx from `frontend/`.
- Backend: Go service using Gin from `backend/`, exposing REST endpoints under `/api` and a `/health` endpoint.
- Database: MySQL 8.4 initialized from `mysql/init.sql`.

Traffic is designed to enter through Nginx only. The frontend Nginx container serves static files and reverse-proxies `/api/` and `/health` to the backend service on port `8080`.

The backend reads database connection settings from environment variables:

- `DB_HOST`
- `DB_PORT`
- `DB_USER`
- `DB_PASSWORD`
- `DB_NAME`
- `PORT`

The backend has a database connection retry loop and a `/health` endpoint that pings MySQL. SQL queries use parameterized statements, which is a good baseline for avoiding SQL injection.

Current API surface:

- `GET /api/skills`
- `POST /api/skills`
- `GET /api/skills/:id`
- `DELETE /api/skills/:id`
- `POST /api/skills/:id/log`
- `GET /api/dashboard`
- `GET /health`

## 2. Existing Docker Setup

The Docker setup is already functional and should be improved in place rather than duplicated.

Existing files:

- `backend/Dockerfile`
- `frontend/Dockerfile`
- `docker-compose.yml`
- `.env.example`

Backend image:

- Multi-stage build.
- Builder image: `golang:1.26-alpine`.
- Runtime image: `alpine:3.23`.
- Builds a static Linux binary with `CGO_ENABLED=0`.
- Exposes port `8080`.

Frontend image:

- Uses `nginx:alpine`.
- Copies static frontend files and `frontend/nginx.conf`.
- Exposes port `80`.

Compose services:

- `db`: MySQL 8.4 with `mysql_data` named volume and init SQL mounted from `mysql/init.sql`.
- `backend`: builds from `./backend`, uses the Docker Hub image name, and depends on healthy MySQL.
- `frontend`: builds from `./frontend`, publishes host port `80`, and depends on backend.

Strengths:

- Single public entry point through frontend/Nginx.
- Backend port is not published in Compose.
- MySQL has a healthcheck.
- MySQL data persists in a named Docker volume.
- Compose can build locally and also pull tagged registry images.

Gaps:

- `db` publishes `3306:3306`, which is convenient for local debugging but unnecessary and risky for shared or server deployments.
- Sample credentials in `.env.example` are weak and are mirrored in Kubernetes manifests.
- Containers do not declare runtime security options such as non-root users, read-only filesystems, dropped capabilities, or no-new-privileges.
- Docker image tags rely heavily on `latest` outside the CI SHA-tag flow.
- Dockerfiles do not include labels, explicit non-root runtime users, or build cache optimization using `go mod download` before copying the full backend source.
- No Compose healthcheck exists for backend or frontend.
- No separate Compose override exists for local-only conveniences such as exposing MySQL.

## 3. Existing Kubernetes Setup

Existing files:

- `k8s/base/` for shared workloads, services, RBAC, NetworkPolicy, and MySQL
- `k8s/overlays/dev` for local kind deployment
- `k8s/overlays/stg` for staging-style deployment
- `k8s/overlays/prod` for production-style deployment
- `k8s/observability` for the local/dev Prometheus and Grafana bundle
- `k8s/kind-config.yaml`
- `Makefile`

Current Kubernetes resources:

- Namespaces: `skillpulse-dev`, `skillpulse-stg`, `skillpulse-prod`, and `skillpulse-observability`.
- MySQL:
  - `Secret` named `skillpulse-db`.
  - `ConfigMap` named `mysql-init` containing schema and seed data.
  - Headless `Service` named `mysql`.
  - `StatefulSet` named `mysql` with one replica.
  - `volumeClaimTemplates` requesting `1Gi`.
  - Liveness and readiness probes.
- Backend:
  - `Deployment` with one replica.
  - `ClusterIP` service on port `8080`.
  - Environment variables wired from the MySQL secret.
  - HTTP liveness and readiness probes on `/health`.
  - Basic CPU and memory requests and memory limits.
- Frontend:
  - `Deployment` with one replica.
  - `NodePort` service on port `30080`.
  - HTTP liveness and readiness probes on `/`.
  - Basic CPU and memory requests and memory limits.
- kind:
  - One control-plane node and two worker nodes.
  - Host port `8888` mapped to NodePort `30080`.

The `Makefile` supports local Kubernetes workflows:

- `make up`
- `make down`
- `make build`
- `make load`
- `make apply`
- `make status`
- `make logs`
- `make mysql`
- `make restart`

Strengths:

- Kubernetes primitives are clear and easy to learn from.
- MySQL uses a StatefulSet and PVC instead of an ephemeral Deployment.
- Probes and resource requests exist.
- Local kind loop avoids registry round trips during development.
- Workloads use internal services for backend and database communication.

Gaps:

- Generated overlay Secrets still use placeholder literals and must be replaced for real environments.
- No environment overlays exist for local, staging, or production.
- No Ingress, TLS, domain routing, or certificate management exists.
- `NodePort` is appropriate for kind but not for a realistic cloud deployment.
- No `NetworkPolicy` restricts traffic between frontend, backend, and database.
- No pod or container `securityContext` is defined.
- No service account separation or RBAC exists.
- No `PodDisruptionBudget` exists.
- Backend and frontend run as one replica, so there is no high availability.
- No horizontal autoscaling exists.
- No migration strategy exists beyond first-run init SQL.
- The MySQL init SQL exists in `mysql/init.sql` and `k8s/base/init.sql`; use `make sync-init-sql` and `make check-init-sql` to prevent drift.
- No backup, restore, or disaster recovery process exists for the MySQL PVC.

## 4. Existing CI/CD Setup

Existing workflows:

- `.github/workflows/ci.yml`
- `.github/workflows/cd.yml`
- `.github/workflows/cd-k8s.yml`

CI workflow:

- Runs on pushes to `main`.
- Ignores `k8s/**`, `docs/**`, and Markdown-only changes.
- Checks out the repo.
- Sets up Docker Buildx.
- Logs in to Docker Hub only when `DEPLOY_ENABLED == 'true'`.
- Builds backend and frontend images.
- Pushes only when `DEPLOY_ENABLED == 'true'`.
- Tags images with both `latest` and the full commit SHA.

CD workflow for Docker Compose on EC2:

- Runs after successful CI.
- Gated by `DEPLOY_ENABLED == 'true'`.
- SSHes to EC2 using GitHub secrets.
- Clones or pulls the repo.
- Requires `.env` to exist on the server.
- Runs `docker compose pull`, `docker compose up -d`, and `docker image prune -f`.

CD workflow for local kind manifest bump:

- Runs after successful CI.
- Gated by `DEPLOY_ENABLED == 'true'`.
- Requires Docker Hub username.
- Pins image tags in the selected `k8s/overlays/<env>/kustomization.yaml` to the CI commit SHA.
- Commits the manifest bump back to `main`.

Strengths:

- Deployment is gated behind a variable.
- Images are tagged with immutable commit SHAs.
- CI can run in build-only mode before deployment secrets are configured.
- CD waits for CI success.
- The kind manifest-bump workflow demonstrates a GitOps-like pattern.

Gaps:

- No pull request CI exists.
- No unit tests, integration tests, linting, formatting checks, or vulnerability scans are run.
- No Dockerfile or workflow linting exists.
- No image provenance, SBOM, or signing exists.
- GitHub Actions permissions are not minimized in every workflow.
- Workflow actions are pinned by version tags, not immutable SHAs.
- There are two deployment targets, EC2 Compose and kind manifest bump, without a clear promotion model.
- The kind CD workflow commits directly to `main`, which is useful for a lesson but weak for a controlled deployment process.
- No GitHub Environments, manual approvals, or environment-scoped secrets are used.
- No deployment verification step checks the running app after deploy.
- No rollback workflow exists beyond manually selecting older image tags.

## 5. Security Gaps

Application security:

- No authentication or authorization.
- No CSRF protection for mutating browser-origin requests.
- No rate limiting.
- Input validation is minimal. Required fields exist for some JSON fields, but length, range, date format, and positive number validation are missing.
- Some backend errors return raw internal error messages to clients.
- Gin runs with default middleware, but no explicit production mode configuration is present.
- No security headers are configured in Nginx.
- No request body size limits are configured in Nginx or Gin.

Container security:

- Runtime containers do not explicitly run as non-root.
- No read-only root filesystem.
- No Linux capability drops.
- No image vulnerability scanning in CI.
- Base images are not pinned by digest.
- No SBOM or image signing.

Kubernetes security:

- Plaintext Kubernetes secrets are committed to Git.
- No External Secrets, Sealed Secrets, SOPS, or documented manual secret creation process.
- No `securityContext` for pods or containers.
- No `NetworkPolicy`.
- No RBAC/service account separation.
- No admission policy or policy-as-code checks.
- No TLS termination because there is no Ingress.

CI/CD security:

- Actions are not pinned to commit SHAs.
- Workflow permissions are not consistently minimized.
- No secret scanning workflow.
- No dependency scanning workflow.
- EC2 deployment uses SSH from GitHub Actions, which is acceptable for a beginner project but should be documented as a starter pattern rather than the target state.

## 6. Observability Gaps

Current observability:

- Backend logs use standard logging plus Gin default request logs.
- `make logs` tails logs from all workloads in the namespace.
- Kubernetes probes exist for frontend, backend, and MySQL.
- `/health` verifies backend-to-database connectivity.

Gaps:

- No structured JSON logging.
- No request ID or correlation ID.
- No metrics endpoint.
- No Prometheus scraping configuration.
- No dashboards.
- No alerting rules.
- No centralized log aggregation.
- No tracing.
- No synthetic uptime check.
- No deploy annotations or release tracking.
- No SLOs or basic operational runbook.

For a portfolio DevOps project, the practical target should be lightweight observability: structured logs, Prometheus metrics, Grafana dashboard, and a small set of alerts.

## 7. Backup Gaps

Current backup posture:

- Docker Compose persists MySQL data in the `mysql_data` named volume.
- Kubernetes persists MySQL data with a PVC from the StatefulSet.

Gaps:

- No automated MySQL dump job.
- No Kubernetes `CronJob` for backups.
- No off-cluster backup storage target.
- No restore procedure.
- No backup retention policy.
- No backup verification.
- No separation between seed/demo data and schema migrations.
- No documented recovery point objective or recovery time objective.

For a portfolio project, the practical target should be a simple scheduled `mysqldump`, retention, restore command, and a documented restore drill.

## 8. Multi-Environment Gaps

Current state:

- Local Docker Compose is configured through `.env`.
- Local Kubernetes uses raw manifests and kind.
- CI/CD deploy behavior is toggled by `DEPLOY_ENABLED`.
- Kubernetes manifests contain fixed namespace, image names, service types, credentials, and resource settings.

Gaps:

- No explicit `dev`, `staging`, and `prod` configuration model.
- No Kustomize overlays or Helm chart.
- No environment-specific secrets strategy.
- No environment-specific hostnames, ingress settings, resource sizing, replica counts, or image tags.
- No promotion flow from one environment to another.
- No GitHub Environments with scoped secrets and approvals.
- Compose and Kubernetes deployment modes are both present, but the intended final platform is not separated from teaching/demo paths.

Recommended direction:

- Keep Docker Compose for local development.
- Keep kind for local Kubernetes learning.
- Use Kustomize overlays for `dev`, `staging`, and `prod` Kubernetes configuration.
- Use GitHub Environments for `staging` and `prod`.
- Promote immutable image SHAs across environments.

## 9. Recommended Phased Implementation Plan

### Phase 1: Baseline Quality and Safety

Goal: make the current project safer and easier to validate without changing application behavior.

Recommended work:

- Add PR CI.
- Add Go formatting, vetting, and tests.
- Add a minimal backend test suite around health and handler behavior where practical.
- Add Docker build validation for backend and frontend.
- Add workflow permissions with least privilege.
- Add dependency and container vulnerability scanning.
- Add `.dockerignore` files if missing.
- Improve Dockerfiles in place rather than creating duplicate Dockerfiles.
- Add backend and frontend Compose healthchecks.
- Stop publishing MySQL by default in the main Compose file; move local DB exposure to an override file if needed.

Files likely changed:

- `.github/workflows/ci.yml`
- `.github/workflows/pr.yml` or equivalent new PR workflow
- `backend/Dockerfile`
- `frontend/Dockerfile`
- `backend/*_test.go`
- `docker-compose.yml`
- Optional: `docker-compose.override.yml`
- Optional: `backend/.dockerignore`
- Optional: `frontend/.dockerignore`
- `README.md`

### Phase 2: Secret and Configuration Hygiene

Goal: remove committed deploy credentials and make configuration explicit.

Recommended work:

- Replace committed Kubernetes secret values with a documented generated secret workflow.
- Keep `.env.example`, but make values clearly local-only placeholders.
- Add a Kubernetes secret template that does not contain real values.
- Decide on one practical portfolio-grade secret approach:
  - simplest: documented `kubectl create secret` command for local/kind;
  - stronger: SOPS or Sealed Secrets for Git-tracked encrypted secrets.
- Remove backend default production credentials or fail fast when required DB variables are missing in non-local environments.
- Add documentation for required GitHub repository secrets and environment variables.

Files likely changed:

- `k8s/base` and `k8s/overlays/<env>`
- Optional: `k8s/secrets.example.yaml`
- `.env.example`
- `backend/database/db.go`
- `README.md`
- `docs/audit.md` or new operational docs

### Phase 3: Kubernetes Production Shape

Goal: evolve raw kind manifests into reusable multi-environment Kubernetes configuration.

Recommended work:

- Introduce Kustomize with a shared base and overlays.
- Keep kind as `dev` or `local`.
- Add `stg` and `prod` overlays.
- Replace production `NodePort` access with Ingress.
- Add TLS plan with cert-manager for a cloud or public cluster.
- Add `securityContext` to backend, frontend, and MySQL where compatible.
- Add `NetworkPolicy` restricting:
  - frontend to backend;
  - backend to MySQL;
  - ingress controller to frontend.
- Add service accounts.
- Add `PodDisruptionBudget` for frontend and backend.
- Increase frontend and backend replicas in staging/prod overlays.
- Add rollout strategy settings.
- Avoid duplicating `mysql/init.sql`; generate the ConfigMap from the existing SQL file through Kustomize if possible.

Files likely changed:

- `k8s/base/*`
- `k8s/overlays/dev/*`
- `k8s/overlays/stg/*`
- `k8s/overlays/prod/*`
- `k8s/base` and `k8s/overlays/<env>`
- `k8s/base` and `k8s/overlays/<env>`
- `k8s/base` and `k8s/overlays/<env>`
- `k8s/base` and `k8s/overlays/<env>`
- `k8s/kind-config.yaml`
- `Makefile`
- `README.md`

### Phase 4: CI/CD Promotion and Rollback

Goal: make delivery deliberate, reproducible, and easy to demonstrate.

Recommended work:

- Keep CI building immutable SHA-tagged images.
- Add test and scan gates before image push.
- Publish SBOMs.
- Sign images if using a registry that supports the flow cleanly.
- Replace direct commits to `main` for deployment bumps with pull requests, or use environment-specific deployment branches.
- Use GitHub Environments for staging and production.
- Add manual approval before production.
- Add deployment smoke tests:
  - `/health`
  - `/api/dashboard`
  - frontend root page
- Document rollback by redeploying a previous image SHA.
- Decide whether EC2 Compose remains as a legacy lesson path or is removed from the active deployment path.

Files likely changed:

- `.github/workflows/ci.yml`
- `.github/workflows/cd.yml`
- `.github/workflows/cd-k8s.yml`
- Optional: `.github/workflows/deploy-staging.yml`
- Optional: `.github/workflows/deploy-prod.yml`
- `k8s/overlays/stg/*`
- `k8s/overlays/prod/*`
- `Makefile`
- `README.md`

### Phase 5: Observability

Goal: make the app inspectable during demos and failures.

Recommended work:

- Add structured JSON logs in the backend.
- Add request IDs.
- Add Prometheus metrics endpoint in the backend.
- Add Nginx access log format suitable for aggregation.
- Add kube-prometheus-stack or a lighter Prometheus/Grafana setup for the portfolio environment.
- Add Grafana dashboard for:
  - HTTP request count and latency;
  - error rate;
  - pod restarts;
  - CPU and memory;
  - MySQL availability.
- Add basic alerts for:
  - backend unavailable;
  - MySQL unavailable;
  - high 5xx rate;
  - repeated pod restarts;
  - PVC usage if supported.
- Add a short runbook.

Files likely changed:

- `backend/main.go`
- `backend/handlers/dashboard.go`
- `backend/handlers/skills.go`
- `backend/handlers/logs.go`
- `frontend/nginx.conf`
- `k8s/base/*`
- Optional: `k8s/observability/*`
- Optional: `docs/runbook.md`
- `README.md`

### Phase 6: Backup and Recovery

Goal: prove the stateful tier can be recovered.

Recommended work:

- Add a MySQL backup `CronJob`.
- Store dumps outside the MySQL PVC.
- For local/kind, write backups to a mounted host path or separate PVC.
- For cloud, target object storage such as S3-compatible storage.
- Add retention.
- Add a restore job or documented restore command.
- Add a restore drill to the README or runbook.
- Separate schema migrations from seed data before the app grows further.

Files likely changed:

- `k8s/base/mysql-backup-cronjob.yaml`
- `k8s/base/mysql-restore-job.yaml` or documented command
- `k8s/overlays/dev/*`
- `k8s/overlays/stg/*`
- `k8s/overlays/prod/*`
- `mysql/init.sql`
- Optional: `mysql/migrations/*`
- `Makefile`
- Optional: `docs/backup-restore.md`
- `README.md`

## 10. Files That Should Be Changed in Each Phase

| Phase | Files |
|---|---|
| Phase 1: Baseline Quality and Safety | `.github/workflows/ci.yml`, new PR workflow if desired, `backend/Dockerfile`, `frontend/Dockerfile`, `docker-compose.yml`, optional `docker-compose.override.yml`, optional `.dockerignore` files, backend test files, `README.md` |
| Phase 2: Secret and Configuration Hygiene | `k8s/base` and `k8s/overlays/<env>`, optional `k8s/secrets.example.yaml`, `.env.example`, `backend/database/db.go`, `README.md` |
| Phase 3: Kubernetes Production Shape | `k8s/base/*`, `k8s/overlays/dev/*`, `k8s/overlays/stg/*`, `k8s/overlays/prod/*`, `k8s/kind-config.yaml`, `Makefile`, `README.md` |
| Phase 4: CI/CD Promotion and Rollback | `.github/workflows/ci.yml`, `.github/workflows/cd.yml`, `.github/workflows/cd-k8s.yml`, optional staging/prod deploy workflows, Kustomize overlays, `Makefile`, `README.md` |
| Phase 5: Observability | `backend/main.go`, backend handlers, `frontend/nginx.conf`, `k8s/base/*`, optional `k8s/observability/*`, optional `docs/runbook.md`, `README.md` |
| Phase 6: Backup and Recovery | new backup/restore Kubernetes manifests, overlay configuration, `mysql/init.sql`, optional `mysql/migrations/*`, `Makefile`, optional `docs/backup-restore.md`, `README.md` |

## Practical Target State

For a portfolio DevOps project, the best target is not a large platform stack. The strongest practical story is:

- Compose remains the local developer path.
- kind remains the local Kubernetes learning path.
- Kustomize introduces clean local, staging, and production overlays.
- CI validates code, builds images, scans images, and pushes immutable SHA tags.
- CD promotes image SHAs through GitHub Environments.
- Kubernetes uses Ingress, TLS, non-root containers, NetworkPolicy, and externalized secrets.
- Observability includes structured logs, Prometheus metrics, a Grafana dashboard, and a short runbook.
- MySQL has a scheduled backup and a tested restore path.

This keeps the upgrade realistic, demonstrates core DevOps skills, and avoids adding tools that do not earn their place in this repository.
