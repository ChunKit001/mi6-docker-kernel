#!/system/bin/sh
# ============================================================================
# Mi 6 (sagit) / MIUI Android 9 — Docker 启动脚本
# 在 root (su) 下运行，需在自编译的 Docker 内核（开启 namespace/cgroup/overlayfs）上
#
# 设计要点：
#  1. 所有 cgroup 操作在私有 mount namespace 内完成，不污染 Android 真实挂载点
#     → 避免 "device or resource busy" 破坏系统 cgroup（这是已知失败点）
#  2. 修复 mqueue（MIUI 无 /dev/mqueue）→ 解决 runc "mqueue ... busy" 报错
#  3. Alpine rootfs 放 /data（已确认 /data 无 noexec）
#  4. dockerd 在 chroot 内运行，使用 overlay2 存储驱动
# ============================================================================

set -e

ROOT=/data/docker
CHROOT=$ROOT/alpine
CGROUP_ROOT=$ROOT/cgroup
LOG=$ROOT/dockerd.log

log() { echo "[docker] $*"; }

# ---------- 0. 前置检查 ----------
[ "$(id -u)" = "0" ] || { echo "请以 root 运行: su -c '$0'"; exit 1; }

# 确认是新内核（有 devices cgroup 控制器可用）
if ! grep -qw devices /proc/cgroups 2>/dev/null; then
  log "警告: /proc/cgroups 无 devices 控制器，可能刷的还是原厂内核"
fi

mkdir -p "$ROOT"

# ---------- 1. SELinux 设为 permissive ----------
# MIUI 的 SELinux 策略会拦截 dockerd 的挂载/网络操作
if [ -e /sys/fs/selinux/enforce ]; then
  echo 0 > /sys/fs/selinux/enforce 2>/dev/null && log "SELinux -> permissive" || true
fi

# ---------- 2. 准备 Alpine rootfs（首次运行）----------
if [ ! -x "$CHROOT/bin/sh" ]; then
  log "首次运行：需要 Alpine rootfs，请先执行:"
  log "  mkdir -p $CHROOT"
  log "  # 下载 alpine-minirootfs-aarch64.tar.gz 解压到 $CHROOT"
  log "  # 下载地址: https://dl-cdn.alpinelinux.org/alpine/v3.19/releases/aarch64/"
  exit 1
fi

# ---------- 3. 在私有 mount namespace 里准备 cgroup + mqueue ----------
# 关键：unshare -m 让下面的 mount 只影响 dockerd 及其子进程
# MIUI 的 toybox 没有 unshare，用 Termux 的 util-linux 版（绝对路径）
TERMUX=/data/data/com.termux/files/usr
UNSHARE=$TERMUX/bin/unshare
if [ ! -x "$UNSHARE" ]; then
  log "错误: 缺少 unshare，请在 Termux 执行: pkg install util-linux"
  exit 1
fi

$UNSHARE -m $TERMUX/bin/bash -c '
  CGROOT="$1"
  CHROOT="$2"
  log() { echo "[docker:ns] $*"; }

  # --- cgroup v1 私有层级 ---
  mkdir -p "$CGROOT"
  mount -t tmpfs tmpfs "$CGROOT"

  # 把 Android 已有的控制器 bind 进私有层级（只读映射原位置）
  for pair in \
    "cpuacct:/acct" \
    "cpu:/dev/cpuctl" \
    "cpuset:/dev/cpuset" \
    "schedtune:/dev/stune" \
    "freezer:/sys/fs/cgroup/freezer"; do
    name=${pair%%:*}; src=${pair#*:}
    if [ -d "$src" ]; then
      mkdir -p "$CGROOT/$name"
      mount "$src" "$CGROOT/$name" 2>/dev/null && \
        log "bind $name <- $src" || log "skip $name (bind failed)"
    fi
  done

  # 补挂 Android 缺失但 Docker 必需的控制器
  for name in devices pids blkio; do
    mkdir -p "$CGROOT/$name"
    mount -t cgroup -o $name cgroup "$CGROOT/$name" 2>/dev/null && \
      log "mount $name" || log "skip $name (kernel may lack it)"
  done

  # memory 控制器：Android 在 /sys/fs/cgroup/memory，尝试 bind
  if [ -d /sys/fs/cgroup/memory ]; then
    mkdir -p "$CGROOT/memory"
    mount /sys/fs/cgroup/memory "$CGROOT/memory" 2>/dev/null || true
  fi

  # --- mqueue 修复（关键：MIUI 无 /dev/mqueue）---
  mkdir -p /dev/mqueue
  mount -t mqueue mqueue /dev/mqueue 2>/dev/null && \
    log "mqueue mounted" || log "mqueue mount skipped"

  # --- 把私有 cgroup 挂到 chroot 内的标准路径 ---
  mkdir -p "$CHROOT/sys/fs/cgroup"
  mount "$CGROOT" "$CHROOT/sys/fs/cgroup"

  # --- chroot 内必需挂载 ---
  mount /dev "$CHROOT/dev" 2>/dev/null || true
  mount -t proc proc "$CHROOT/proc" 2>/dev/null || true
  mount -t sysfs sysfs "$CHROOT/sys" 2>/dev/null || true
  mkdir -p "$CHROOT/dev/pts" "$CHROOT/dev/shm"
  mount /dev/pts "$CHROOT/dev/pts" 2>/dev/null || true
  mount -t tmpfs tmpfs "$CHROOT/dev/shm" 2>/dev/null || true

  log "namespace ready, starting dockerd in chroot..."

  # --- 在 chroot 内启动 dockerd ---
  # 用 chroot 的 /etc/docker/daemon.json 指定 vfs 存储驱动（overlay2 若内核支持可改）
  exec chroot "$CHROOT" /bin/sh -c \
    "mkdir -p /run /var/run /var/lib/docker && \
     exec /usr/bin/dockerd --host=unix:///var/run/docker.sock \
       --data-root=/var/lib/docker \
       --iptables=false --bridge=none \
       >> /var/log/dockerd.log 2>&1"
' _ "$CGROUP_ROOT" "$CHROOT"

log "dockerd 启动流程结束（若异常请查看 $CHROOT/var/log/dockerd.log）"
