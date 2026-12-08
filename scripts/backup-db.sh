#!/usr/bin/env bash
# ==============================================================================
# Backup diario de PostgreSQL y archivos de configuración con validación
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
DB_BACKUP_FILE="${BACKUP_DIR}/${POSTGRES_DB}_${TIMESTAMP}.sql.gz"
CONFIG_BACKUP_FILE="${BACKUP_DIR}/config_${TIMESTAMP}.tar.gz"
ACTIVE_BACKUP_FILE=""

mkdir -p "$BACKUP_DIR"

cleanup_on_error() {
    if [ -n "$ACTIVE_BACKUP_FILE" ] && [ -f "$ACTIVE_BACKUP_FILE" ]; then
        rm -f "$ACTIVE_BACKUP_FILE"
    fi
}
trap cleanup_on_error ERR

# 1. Volcado lógico de PostgreSQL con --clean --if-exists para restauraciones limpias
ACTIVE_BACKUP_FILE="$DB_BACKUP_FILE"
docker exec "$DB_CONTAINER" pg_dump --clean --if-exists -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
    | gzip > "$DB_BACKUP_FILE"

if [ ! -s "$DB_BACKUP_FILE" ] || ! gzip -t "$DB_BACKUP_FILE" 2>/dev/null; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] Backup de BD vacío o corrupto: ${DB_BACKUP_FILE}" >&2
    rm -f "$DB_BACKUP_FILE"
    exit 1
fi

# Evita falsos positivos con cabeceras gzip válidas de 0 bytes descomprimidos
UNCOMPRESSED_BYTES="$(gzip -dc "$DB_BACKUP_FILE" | wc -c)"
if [ "$UNCOMPRESSED_BYTES" -eq 0 ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] El volcado SQL descomprimido está vacío: ${DB_BACKUP_FILE}" >&2
    rm -f "$DB_BACKUP_FILE"
    exit 1
fi
ACTIVE_BACKUP_FILE=""

# 2. Copia comprimida de la configuración del servidor
CONFIG_ITEMS=()
for item in guacamole filebrowser/settings.json .env docker-compose.yml; do
    if [ -e "${PROJECT_DIR}/${item}" ]; then
        CONFIG_ITEMS+=("$item")
    fi
done

if [ "${#CONFIG_ITEMS[@]}" -eq 0 ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] No se encontraron archivos de configuración para respaldar" >&2
    exit 1
fi

ACTIVE_BACKUP_FILE="$CONFIG_BACKUP_FILE"
tar -czf "$CONFIG_BACKUP_FILE" -C "$PROJECT_DIR" "${CONFIG_ITEMS[@]}"

if [ ! -s "$CONFIG_BACKUP_FILE" ] || ! tar -tzf "$CONFIG_BACKUP_FILE" >/dev/null 2>&1; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] Backup de configuración vacío o corrupto: ${CONFIG_BACKUP_FILE}" >&2
    rm -f "$CONFIG_BACKUP_FILE"
    exit 1
fi
ACTIVE_BACKUP_FILE=""
trap - ERR

# 3. Retención de 14 días: find -mtime +13 elimina archivos con >= 14 días completos
MTIME_THRESHOLD=$((RETENTION_DAYS > 0 ? RETENTION_DAYS - 1 : 0))
find "$BACKUP_DIR" -maxdepth 1 \
    \( -name "${POSTGRES_DB}_*.sql.gz" -o -name "config_*.tar.gz" \) \
    -type f -mtime "+${MTIME_THRESHOLD}" -delete

DB_SIZE="$(du -h "$DB_BACKUP_FILE" | cut -f1)"
CONFIG_SIZE="$(du -h "$CONFIG_BACKUP_FILE" | cut -f1)"
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [OK] Backup BD: ${DB_BACKUP_FILE} (${DB_SIZE}) | Config: ${CONFIG_BACKUP_FILE} (${CONFIG_SIZE})"
