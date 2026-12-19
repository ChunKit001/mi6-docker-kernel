#!/system/bin/sh
# Magisk late_start service.d: auto-start Docker daemon on boot (Mi 6 server)
LOG=/data/docker/logs/boot.log
T=/data/data/com.termux/files/usr/bin/unshare
(
  mkdir -p /data/docker/logs
  echo "[boot $(date)] waiting for boot + termux bins" >> "$LOG"
  # wait until Android finished booting and /data/data (FBE) is unlocked
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] || [ ! -x "$T" ]; do
    sleep 2; i=$((i+1)); [ $i -gt 180 ] && { echo "[boot $(date)] timeout waiting" >> "$LOG"; exit 1; }
  done
  sleep 8
  /data/docker/bin/start-dockerd.sh >> "$LOG" 2>&1
  echo "[boot $(date)] start-dockerd rc=$?" >> "$LOG"
) &
