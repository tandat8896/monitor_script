#!/bin/bash
umask 077
export ORACLE_SID=ORCL181
export ORACLE_HOME=/u01/app/oracle/product/18.0.0/dbhome_1
export PATH=$ORACLE_HOME/bin:/usr/bin:/bin

DIR=/home/oracle/monitor_script
LOG=$DIR/logs
mkdir -p "$LOG"

if [ "$1" != "--run" ]; then
    flock -n -o "$LOG/mon.lock" bash "$0" --run
    exit 0
fi

find "$LOG" -name "lock_*.log*" -mtime +7 -delete 2>/dev/null
if [ -f "$LOG/monitor.log" ] && [ "$(wc -c < "$LOG/monitor.log")" -gt 5242880 ]; then
    mv -f "$LOG/monitor.log" "$LOG/monitor.log.1"
fi

for i in 1 2 3 4; do
    OUT_P=$(timeout 10 sqlplus -s -L "/ as sysdba" @"$DIR/probe.sql" 2>&1)
    RC=$?
    CNT=$(echo "$OUT_P" | tr -d '[:space:]')
    if [ "$RC" -ne 0 ]; then
        echo "$(date) PROBE_FAIL rc=$RC out=$(echo "$OUT_P" | tr '\n' ' ')" >> "$LOG/monitor.log"
    elif [ "$CNT" -gt 0 ] 2>/dev/null; then
        OUT="$LOG/lock_$(date +%Y%m%d_%H%M%S).log"
        if timeout 30 sqlplus -s -L "/ as sysdba" @"$DIR/diag.sql" > "$OUT" 2>&1; then
            echo "$(date) OK cnt=$CNT file=$OUT" >> "$LOG/monitor.log"
        else
            mv -f "$OUT" "$OUT.err"
            echo "$(date) FAIL cnt=$CNT file=$OUT.err" >> "$LOG/monitor.log"
        fi
    fi
    if [ "$i" -lt 4 ]; then
        sleep 15
    fi
done
