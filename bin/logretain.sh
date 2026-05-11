#!/bin/bash
# logretain.sh - Time-based log retention policy (Bonus 2)
#   - Compress *.log files older than 7 days in LOG_DIR
#   - Move compressed archives to ARCHIVE_DIR
#   - Delete archives older than 30 days from ARCHIVE_DIR

LOG_DIR="${AGENT_LOG_DIR:-/var/log/agent-app}"
ARCHIVE_DIR="/var/log/monitor/agent-app/archive"
COMPRESS_AGE_DAYS=7
DELETE_AGE_DAYS=30

# ---- Validate log directory ----
if [ ! -d "$LOG_DIR" ]; then
    echo "[WARNING] Log directory not found: $LOG_DIR — skipping compression."
    exit 0
fi

# ---- Ensure archive directory exists ----
if ! mkdir -p "$ARCHIVE_DIR" 2>/dev/null; then
    echo "[WARNING] Cannot create archive directory: $ARCHIVE_DIR (permission denied?) — skipping."
    exit 0
fi

# ---- Compress logs older than 7 days ----
COMPRESS_COUNT=0
while IFS= read -r -d '' file; do
    if gzip -f "$file" 2>/dev/null; then
        gz_file="${file}.gz"
        if mv "$gz_file" "$ARCHIVE_DIR/" 2>/dev/null; then
            echo "[INFO] Archived: $(basename "$gz_file") → $ARCHIVE_DIR/"
            COMPRESS_COUNT=$((COMPRESS_COUNT + 1))
        else
            echo "[WARNING] Failed to move ${gz_file} to ${ARCHIVE_DIR}/"
            # Restore original to avoid data loss
            gunzip "${ARCHIVE_DIR}/$(basename "$gz_file")" 2>/dev/null || true
        fi
    else
        echo "[WARNING] Failed to compress: $file"
    fi
done < <(find "$LOG_DIR" -maxdepth 1 -name "*.log" -mtime "+${COMPRESS_AGE_DAYS}" -print0 2>/dev/null)

if [ "$COMPRESS_COUNT" -eq 0 ]; then
    echo "[INFO] No log files older than ${COMPRESS_AGE_DAYS} days found in ${LOG_DIR}."
else
    echo "[INFO] Compressed and archived ${COMPRESS_COUNT} log file(s)."
fi

# ---- Delete archives older than 30 days ----
DELETE_COUNT=0
while IFS= read -r -d '' file; do
    if rm -f "$file" 2>/dev/null; then
        echo "[INFO] Deleted old archive: $(basename "$file")"
        DELETE_COUNT=$((DELETE_COUNT + 1))
    else
        echo "[WARNING] Failed to delete: $file"
    fi
done < <(find "$ARCHIVE_DIR" -maxdepth 1 -name "*.gz" -mtime "+${DELETE_AGE_DAYS}" -print0 2>/dev/null)

if [ "$DELETE_COUNT" -eq 0 ]; then
    echo "[INFO] No archives older than ${DELETE_AGE_DAYS} days found in ${ARCHIVE_DIR}."
else
    echo "[INFO] Deleted ${DELETE_COUNT} archive file(s) older than ${DELETE_AGE_DAYS} days."
fi
