#!/usr/bin/env bash
set -euo pipefail

MODE="compose"
NAMESPACE="skillpulse-dev"
BACKUP_FILE=""

usage() {
  cat <<USAGE
Usage: $0 --file BACKUP.sql.gz [--mode compose|k8s] [--namespace NAME]

Examples:
  $0 --file backups/mysql/skillpulse-compose-20260612-120000.sql.gz --mode compose
  $0 --file backups/mysql/skillpulse-k8s-20260612-120000.sql.gz --mode k8s --namespace skillpulse-dev
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --file) BACKUP_FILE="$2"; shift 2 ;;
    --mode) MODE="$2"; shift 2 ;;
    --namespace) NAMESPACE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ -z "$BACKUP_FILE" || ! -f "$BACKUP_FILE" ]]; then
  echo "A valid --file path is required." >&2
  usage
  exit 1
fi

case "$MODE" in
  compose)
    gunzip -c "$BACKUP_FILE" | docker compose exec -T db sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -u"$MYSQL_USER" "$MYSQL_DATABASE"'
    ;;
  k8s)
    gunzip -c "$BACKUP_FILE" | kubectl exec -i -n "$NAMESPACE" statefulset/mysql -- sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -u"$MYSQL_USER" "$MYSQL_DATABASE"'
    ;;
  *)
    echo "Unsupported mode: $MODE" >&2
    usage
    exit 1
    ;;
esac

echo "Restore completed from $BACKUP_FILE"
