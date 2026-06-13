#!/usr/bin/env bash
set -euo pipefail

MODE="compose"
NAMESPACE="skillpulse-dev"
OUT_DIR="backups/mysql"
RETENTION_DAYS="7"

usage() {
  cat <<USAGE
Usage: $0 [--mode compose|k8s] [--namespace NAME] [--out-dir DIR] [--retention-days DAYS]

Examples:
  $0 --mode compose
  $0 --mode k8s --namespace skillpulse-dev
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="$2"; shift 2 ;;
    --namespace) NAMESPACE="$2"; shift 2 ;;
    --out-dir) OUT_DIR="$2"; shift 2 ;;
    --retention-days) RETENTION_DAYS="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

mkdir -p "$OUT_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT_FILE="$OUT_DIR/skillpulse-$MODE-$STAMP.sql.gz"

case "$MODE" in
  compose)
    docker compose exec -T db sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysqldump -u"$MYSQL_USER" "$MYSQL_DATABASE"' | gzip > "$OUT_FILE"
    ;;
  k8s)
    kubectl exec -n "$NAMESPACE" statefulset/mysql -- sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysqldump -u"$MYSQL_USER" "$MYSQL_DATABASE"' | gzip > "$OUT_FILE"
    ;;
  *)
    echo "Unsupported mode: $MODE" >&2
    usage
    exit 1
    ;;
esac

find "$OUT_DIR" -type f -name 'skillpulse-*.sql.gz' -mtime +"$RETENTION_DAYS" -print -delete

echo "Backup written to $OUT_FILE"
