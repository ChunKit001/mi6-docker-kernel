#!/data/data/com.termux/files/usr/bin/bash
# Runs INSIDE `unshare -m` (private mount namespace), launched by start-dockerd.sh
set -u
CHROOT=/data/docker/alpine
log() { echo "[ns $(date +%H:%M:%S)] $*"; }

mkdir -p "$CHROOT/proc" "$CHROOT/dev" "$CHROOT/sys" "$CHROOT/dev/pts" "$CHROOT/dev/shm" "$CHROOT/dev/mqueue"
# Make the chroot root itself a mountpoint. docker's layer extractor calls
# mount("", "/", "", MS_SLAVE|MS_REC) in its chroot; without a mountpoint at /
# this fails with EINVAL ("remount /, flags: 0x84000").
mount "$CHROOT" "$CHROOT" && log "chroot self-bind ok" || log "chroot self-bind FAILED"
mount -t proc proc "$CHROOT/proc" && log "proc ok" || log "proc FAILED"
mount /dev "$CHROOT/dev" && log "dev ok" || log "dev FAILED"
mount /sys "$CHROOT/sys" && log "sys ok" || log "sys FAILED"
mount -t mqueue mqueue "$CHROOT/dev/mqueue" && log "mqueue ok" || log "mqueue FAILED"
mount -t devpts devpts "$CHROOT/dev/pts" && log "devpts ok" || log "devpts FAILED"
mount -t tmpfs tmpfs "$CHROOT/dev/shm" && log "shm ok" || log "shm FAILED"

# --- private cgroup v1 view at $CHROOT/sys/fs/cgroup ---
CGC="$CHROOT/sys/fs/cgroup"
mount -t tmpfs tmpfs "$CGC" || log "cgroup tmpfs FAILED"

# Controllers already mounted by Android: bind into our tree.
# cpuset is deliberately NOT exposed: Android mounts it with "noprefix"
# (files are "cpus" not "cpuset.cpus") which runc cannot drive; containers
# simply inherit dockerd's cpuset (root = all cores).
for spec in \
  "cpuacct:/acct" \
  "cpu:/dev/cpuctl" \
  "schedtune:/dev/stune" \
  "memory:/sys/fs/cgroup/memory" \
  "freezer:/sys/fs/cgroup/freezer"; do
  name=${spec%%:*}; src=${spec#*:}
  if [ -d "$src" ]; then
    mkdir -p "$CGC/$name"
    mount "$src" "$CGC/$name" && log "bind cgroup $name" || log "bind cgroup $name FAILED"
  else
    log "source missing for $name ($src)"
  fi
done
# controllers Android leaves unmounted: mount fresh hierarchies
for name in devices pids blkio net_cls net_prio; do
  mkdir -p "$CGC/$name"
  mount -t cgroup -o "$name" cgroup "$CGC/$name" && log "mount cgroup $name" || log "mount cgroup $name FAILED"
done

log "starting dockerd..."
exec chroot "$CHROOT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root TERM=linux \
  /usr/bin/dockerd --host=unix:///var/run/docker.sock --data-root=/var/lib/docker
