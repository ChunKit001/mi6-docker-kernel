#!/system/bin/sh
# Run as root on device: mounts chroot basics in a private mount ns and installs docker via apk
ROOT=/data/docker
CHROOT=$ROOT/alpine
BB=$CHROOT/bin/busybox
T=/data/data/com.termux/files/usr

exec $T/bin/unshare -m $T/bin/bash -c '
  CHROOT="$1"; BB="$2"
  set -x
  mount -t proc proc "$CHROOT/proc" || $BB mount -t proc proc "$CHROOT/proc"
  $BB mount -o bind /dev "$CHROOT/dev"
  $BB mount -o bind /sys "$CHROOT/sys"
  mkdir -p "$CHROOT/dev/pts" "$CHROOT/dev/shm"
  $BB mount -t devpts devpts "$CHROOT/dev/pts"
  $BB mount -t tmpfs tmpfs "$CHROOT/dev/shm"
  printf "nameserver 223.5.5.5\nnameserver 119.29.29.29\n" > "$CHROOT/etc/resolv.conf"
  chroot "$CHROOT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root /bin/sh -c "apk update && apk add --no-cache docker docker-cli-compose"
' _ "$CHROOT" "$BB" 2>&1
