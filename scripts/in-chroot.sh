#!/system/bin/sh
# Helper: run a command inside the Alpine chroot with a sane environment
exec chroot /data/docker/alpine /usr/bin/env -i \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  HOME=/root TERM=linux /bin/sh -c "$*"
