#!/usr/bin/env bash
# ==============================================================================
# Backup automatizado de PostgreSQL con compresión gzip y retención configurable
# ==============================================================================
# Uso manual:
#   ./scripts/backup-db.sh
#
# Ejemplo en cron (diario a las 03:30):
#   30 3 * * * /ruta/al/repo/scripts/backup-db.sh >> /ruta/al/repo/backups/backup.log 2>&1
# ==============================================================================

set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ENV_FILE="${PROJECT_DIR}/.env"

if [ ! -f "$ENV_FILE" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] No se encontró el archivo ${ENV_FILE}" >&2
    exit 1
fi

set -a
# shellcheck source=/dev/null
source "$ENV_FILE"
set +a

: "${POSTGRES_USER:?Error: define POSTGRES_USER en .env}"
: "${POSTGRES_DB:?Error: define POSTGRES_DB en .env}"

DB_CONTAINER="${DB_CONTAINER:-app-db}"
BACKUP_DIR="${BACKUP_DIR:-${PROJECT_DIR}/backups}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"

# Resuelve rutas relativas de BACKUP_DIR respecto a la raíz del repositorio
if [[ "$BACKUP_DIR" != /* ]]; then
    BACKUP_DIR="${PROJECT_DIR}/${BACKUP_DIR#./}"
fi

TIMESTAMP="$(date +"%Y-%m-%d_%H-%M")"
BACKUP_FILE="${BACKUP_DIR}/${POSTGRES_DB}_${TIMESTAMP}.sql.gz"

mkdir -p "$BACKUP_DIR"

cleanup_on_error() {
    if [ -f "$BACKUP_FILE" ]; then
        rm -f "$BACKUP_FILE"
    fi
}
trap cleanup_on_error ERR

docker exec "$DB_CONTAINER" pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" | gzip > "$BACKUP_FILE"

if [ ! -s "$BACKUP_FILE" ] || ! gzip -t "$BACKUP_FILE" 2>/dev/null; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] Backup vacío o corrupto: ${BACKUP_FILE}" >&2
    rm -f "$BACKUP_FILE"
    exit 1
fi

# Comprueba que el contenido descomprimido no esté vacío (evita falsos positivos con cabeceras gzip de 0 bytes)
UNCOMPRESSED_BYTES="$(gzip -dc "$BACKUP_FILE" | wc -c)"
if [ "$UNCOMPRESSED_BYTES" -eq 0 ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] El volcado SQL descomprimido está vacío: ${BACKUP_FILE}" >&2
    rm -f "$BACKUP_FILE"
    exit 1
fi

trap - ERR

find "$BACKUP_DIR" -maxdepth 1 -name "${POSTGRES_DB}_*.sql.gz" -type f -mtime "+${RETENTION_DAYS}" -delete

BACKUP_SIZE="$(du -h "$BACKUP_FILE" | cut -f1)"
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [OK] Backup creado: ${BACKUP_FILE} (${BACKUP_SIZE})"
