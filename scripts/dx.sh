#!/system/bin/sh
# dx.sh - run a command inside a running container (alternative to `docker exec`)
# usage: dx.sh <container> <command...>
D=/data/docker/bin/in-chroot.sh
NAME="$1"; shift
if [ -z "$NAME" ] || [ $# -eq 0 ]; then echo "usage: dx.sh <container> <cmd...>"; exit 1; fi
PID=$($D "docker inspect -f '{{.State.Pid}}' $NAME" 2>/dev/null | tr -d '\r\n ')
case "$PID" in ''|*[!0-9]*) echo "dx: container '$NAME' not found"; exit 1;; esac
if [ "$PID" -le 0 ] 2>/dev/null; then echo "dx: container '$NAME' is not running"; exit 1; fi
exec /data/data/com.termux/files/usr/bin/nsenter -t "$PID" -m -u -i -p --root --wd \
  /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root TERM=linux "$@"
