#!/system/bin/sh
# Mi 6 (sagit) — start dockerd inside a private mount namespace (root required)
ROOT=/data/docker
CHROOT=$ROOT/alpine
T=/data/data/com.termux/files/usr
NS=$ROOT/bin/dockerd-ns.sh
PIDFILE=$ROOT/dockerd.pid

[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
[ -f "$CHROOT/bin/busybox" ] || { echo "alpine rootfs missing at $CHROOT"; exit 1; }
mkdir -p "$ROOT/bin" "$ROOT/logs"

# already running?
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "dockerd already running pid=$(cat "$PIDFILE")"
  exit 0
fi

# SELinux permissive (MIUI policy blocks dockerd mounts)
[ -e /sys/fs/selinux/enforce ] && echo 0 > /sys/fs/selinux/enforce

# Fix DNS inside chroot
printf "nameserver 223.5.5.5\nnameserver 119.29.29.29\n" > "$CHROOT/etc/resolv.conf"
mkdir -p "$CHROOT/run" "$CHROOT/var/run" "$CHROOT/var/lib/docker"

nohup "$T/bin/unshare" -m "$T/bin/bash" "$NS" >> "$ROOT/logs/dockerd.log" 2>&1 < /dev/null &
PID=$!
echo $PID > "$PIDFILE"
sleep 4
if kill -0 "$PID" 2>/dev/null; then
  echo "dockerd started pid=$PID, log=$ROOT/logs/dockerd.log"
else
  echo "dockerd exited immediately; tail log:"
  tail -20 "$ROOT/logs/dockerd.log"
  exit 1
fi
