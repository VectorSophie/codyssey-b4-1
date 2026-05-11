#!/bin/bash
# monitor.sh - System health check and resource monitoring for agent-app
# Owner: agent-dev / Group: agent-core / Permissions: 750
# Cron: run every minute as agent-admin

# --- Configuration ---
APP_NAME="agent-app"
APP_PORT="${AGENT_PORT:-15034}"
LOG_DIR="${AGENT_LOG_DIR:-/var/log/agent-app}"
LOG_FILE="${LOG_DIR}/monitor.log"
MAX_LOG_SIZE=$((10 * 1024 * 1024))  # 10MB
MAX_LOG_FILES=10

CPU_WARN=20
MEM_WARN=10
DISK_WARN=80

TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")

# --- CPU usage via /proc/stat (two-sample delta) ---
get_cpu_usage() {
    local arr1 arr2 idle1 idle2 total1=0 total2=0 val

    read -ra arr1 < /proc/stat
    sleep 0.5
    read -ra arr2 < /proc/stat

    idle1=${arr1[4]}
    idle2=${arr2[4]}

    for val in "${arr1[@]:1}"; do total1=$((total1 + val)); done
    for val in "${arr2[@]:1}"; do total2=$((total2 + val)); done

    local delta_total=$((total2 - total1))
    local delta_idle=$((idle2  - idle1))

    if [ "$delta_total" -eq 0 ]; then
        echo "0.0"
    else
        awk "BEGIN {printf \"%.1f\", (1 - $delta_idle / $delta_total) * 100}"
    fi
}

# --- Log rotation: max 10MB / 10 files ---
rotate_log() {
    [ -f "$LOG_FILE" ] || return

    local size
    size=$(stat -c%s "$LOG_FILE" 2>/dev/null || echo 0)
    [ "$size" -le "$MAX_LOG_SIZE" ] && return

    local i
    [ -f "${LOG_FILE}.${MAX_LOG_FILES}" ] && rm -f "${LOG_FILE}.${MAX_LOG_FILES}"
    for i in $(seq $((MAX_LOG_FILES - 1)) -1 1); do
        [ -f "${LOG_FILE}.${i}" ] && mv "${LOG_FILE}.${i}" "${LOG_FILE}.$((i + 1))"
    done
    mv "$LOG_FILE" "${LOG_FILE}.1"
}

# ============================================================
# MAIN
# ============================================================

echo "====== SYSTEM MONITOR RESULT ======"
echo ""

# ---- [HEALTH CHECK] ----
echo "[HEALTH CHECK]"

PID=$(pgrep -f "$APP_NAME" | head -1)
if [ -z "$PID" ]; then
    echo "Checking process '${APP_NAME}'... [FAIL] (Process not found)"
    exit 1
fi
echo "Checking process '${APP_NAME}'... [OK] (PID: ${PID})"

if ss -tulnp 2>/dev/null | grep -qE ":${APP_PORT}[[:space:]]|:${APP_PORT}$"; then
    echo "Checking port ${APP_PORT}... [OK]"
else
    echo "Checking port ${APP_PORT}... [FAIL] (Not listening)"
    exit 1
fi

echo ""

# ---- [FIREWALL CHECK] ----
echo "[FIREWALL CHECK]"
if command -v ufw &>/dev/null; then
    UFW_STATUS=$(ufw status 2>/dev/null | head -1)
    if echo "$UFW_STATUS" | grep -qi "inactive"; then
        echo "[WARNING] Firewall (UFW) is inactive!"
    else
        echo "Firewall (UFW): ${UFW_STATUS} [OK]"
    fi
elif command -v firewall-cmd &>/dev/null; then
    if [ "$(firewall-cmd --state 2>/dev/null)" != "running" ]; then
        echo "[WARNING] Firewall (firewalld) is not running!"
    else
        echo "Firewall (firewalld): running [OK]"
    fi
else
    echo "[WARNING] No firewall (UFW/firewalld) detected!"
fi

echo ""

# ---- [RESOURCE MONITORING] ----
echo "[RESOURCE MONITORING]"

CPU=$(get_cpu_usage)
MEM=$(free | awk '/^Mem:/ {printf "%.1f", $3/$2*100}')
DISK=$(df / | awk 'NR==2 {gsub(/%/,""); print $5}')

echo "CPU Usage  : ${CPU}%"
echo "MEM Usage  : ${MEM}%"
echo "DISK Used  : ${DISK}%"
echo ""

# ---- Threshold warnings ----
awk "BEGIN {exit !(${CPU} > ${CPU_WARN})}" && \
    echo "[WARNING] CPU threshold exceeded (${CPU}% > ${CPU_WARN}%)"

awk "BEGIN {exit !(${MEM} > ${MEM_WARN})}" && \
    echo "[WARNING] MEM threshold exceeded (${MEM}% > ${MEM_WARN}%)"

[ "${DISK}" -gt "${DISK_WARN}" ] && \
    echo "[WARNING] DISK threshold exceeded (${DISK}% > ${DISK_WARN}%)"

echo ""

# ---- Log write ----
mkdir -p "$LOG_DIR"
rotate_log
echo "[${TIMESTAMP}] PID:${PID} CPU:${CPU}% MEM:${MEM}% DISK_USED:${DISK}%" >> "$LOG_FILE"
echo "[INFO] Log appended: ${LOG_FILE}"
echo ""
echo "===================================="
