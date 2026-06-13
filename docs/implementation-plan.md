
# SkillPulse DevOps Upgrade Implementation Plan

This repository now implements the practical DevOps backlog from `docs/audit.md` without rewriting the application.

## Completed phases

1. Multi-env Kustomize
   - Shared manifests live under `k8s/base/`.
   - Environment overlays live under `k8s/overlays/dev`, `stg`, and `prod`.
   - Overlays vary namespace, image tags, replica counts, service type, storage, and resources.

2. DevSecOps
   - `.github/workflows/security.yml` runs Gitleaks plus Trivy filesystem and image scans.
   - CI/CD workflows use cache-aware Docker builds and immutable SHA tags.

3. Observability
   - `k8s/observability/` contains a lightweight Prometheus + Grafana stack.
   - Backend exposes `/metrics` for Prometheus scraping.

4. Backup and restore
   - `scripts/backup-mysql.sh` supports Docker Compose and Kubernetes backups.
   - `scripts/restore-mysql.sh` restores compressed SQL backups for both runtimes.

5. Docker hardening
   - Existing Dockerfiles were improved in place.
   - Non-root runtime users, healthchecks, labels, and `.dockerignore` files are in place.

6. CI/CD improvements
   - Build cache is enabled.
   - SHA tagging is explicit.
   - EC2 Compose deploy includes smoke checks.
   - `rollback.yml` provides an overlay tag rollback path.

7. NetworkPolicy
   - Default deny plus explicit frontend-to-backend and backend-to-MySQL rules are defined in `k8s/base/networkpolicy.yaml`.

8. HPA
   - HPAs exist only in `stg` and `prod` overlays for frontend and backend.

9. RBAC
   - Service accounts are separate per workload.
   - Minimal namespace-scoped RBAC avoids cluster-admin permissions for the app.

10. Developer experience
   - `make preflight` checks Docker, Docker daemon reachability, kubectl, kind, and current kubectl context.
   - `make check-context` warns on remote-looking EKS, AKS, GKE, staging, or production contexts.
   - `make use-kind-context` switches only when `kind-skillpulse` already exists.
   - `make backup-compose` and `make backup-k8s ENV=dev` wrap the backup script with the correct flag syntax.

## Validation baseline

Run these after changes:

```bash
make help
make preflight
make check-context
docker compose config
docker compose build
kubectl kustomize k8s/overlays/dev
kubectl kustomize k8s/overlays/stg
kubectl kustomize k8s/overlays/prod
git status --short
```

Optional if installed:

```bash
yamllint .
kubeconform -summary k8s/overlays/dev
kubeconform -summary k8s/overlays/stg
kubeconform -summary k8s/overlays/prod
```
