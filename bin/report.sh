#!/bin/bash
# report.sh - Analyze monitor.log and print CPU/MEM/DISK statistics
# Bonus 1: optional time range filter via START_TIME / END_TIME args
# Usage: report.sh [START "YYYY-MM-DD HH:MM:SS"] [END "YYYY-MM-DD HH:MM:SS"]
#   e.g. report.sh "2026-05-11 10:00:00" "2026-05-11 11:00:00"

LOG_FILE="${AGENT_LOG_DIR:-/var/log/agent-app}/monitor.log"
START_FILTER="${1:-}"
END_FILTER="${2:-}"

if [ ! -f "$LOG_FILE" ]; then
    echo "[ERROR] Log file not found: $LOG_FILE"
    exit 1
fi

LINE_COUNT=$(wc -l < "$LOG_FILE")
if [ "$LINE_COUNT" -eq 0 ]; then
    echo "[ERROR] Log file is empty: $LOG_FILE"
    exit 1
fi

echo "====== STATISTICS REPORT ======"
echo ""

gawk -v start="$START_FILTER" -v end="$END_FILTER" '
{
    # Extract timestamp: [YYYY-MM-DD HH:MM:SS]
    match($0, /\[([0-9-]+ [0-9:]+)\]/, ts_arr)
    ts = ts_arr[1]

    # Apply time range filter if specified
    if (start != "" && ts < start) next
    if (end   != "" && ts > end)   next

    # Extract metrics
    match($0, /CPU:([0-9.]+)%/,      cpu_m)
    match($0, /MEM:([0-9.]+)%/,      mem_m)
    match($0, /DISK_USED:([0-9]+)%/, disk_m)

    cpu  = cpu_m[1]  + 0
    mem  = mem_m[1]  + 0
    disk = disk_m[1] + 0

    n++
    cpu_sum  += cpu
    mem_sum  += mem
    disk_sum += disk

    if (n == 1) {
        cpu_max = cpu;  cpu_min = cpu;  cpu_max_ts  = ts; cpu_min_ts  = ts
        mem_max = mem;  mem_min = mem;  mem_max_ts  = ts; mem_min_ts  = ts
        disk_max = disk; disk_min = disk; disk_max_ts = ts; disk_min_ts = ts
    }

    if (cpu  > cpu_max)  { cpu_max  = cpu;  cpu_max_ts  = ts }
    if (cpu  < cpu_min)  { cpu_min  = cpu;  cpu_min_ts  = ts }
    if (mem  > mem_max)  { mem_max  = mem;  mem_max_ts  = ts }
    if (mem  < mem_min)  { mem_min  = mem;  mem_min_ts  = ts }
    if (disk > disk_max) { disk_max = disk; disk_max_ts = ts }
    if (disk < disk_min) { disk_min = disk; disk_min_ts = ts }
}
END {
    if (n == 0) {
        print "  [INFO] No log entries found in the specified range."
        exit 0
    }
    printf "  [CPU]\n"
    printf "    Average : %.1f%%\n",    cpu_sum / n
    printf "    Maximum : %.1f%% at %s\n", cpu_max,  cpu_max_ts
    printf "    Minimum : %.1f%% at %s\n", cpu_min,  cpu_min_ts
    printf "  [Memory]\n"
    printf "    Average : %.1f%%\n",    mem_sum / n
    printf "    Maximum : %.1f%% at %s\n", mem_max,  mem_max_ts
    printf "    Minimum : %.1f%% at %s\n", mem_min,  mem_min_ts
    printf "  [Disk]\n"
    printf "    Average : %.0f%%\n",   disk_sum / n
    printf "    Maximum : %.0f%% at %s\n", disk_max, disk_max_ts
    printf "    Minimum : %.0f%% at %s\n", disk_min, disk_min_ts
    printf "  [Samples]\n"
    printf "    Data Points: %d samples\n", n
}
' "$LOG_FILE"

echo ""
echo "================================"
