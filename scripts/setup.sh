#!/system/bin/sh
# ============================================================================
# Mi 6 服务器前期准备：ACC 限充 + Alpine rootfs 安装
# 在 root (su) 下运行
# ============================================================================
set -e

ROOT=/data/docker
CHROOT=$ROOT/alpine
ALPINE_VER=3.19
ALPINE_TARBALL=alpine-minirootfs-${ALPINE_VER}-aarch64.tar.gz
ALPINE_URL=https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VER}/releases/aarch64/${ALPINE_TARBALL}

log() { echo "[setup] $*"; }

[ "$(id -u)" = "0" ] || { echo "请以 root 运行: su -c '$0'"; exit 1; }

# ---------- 1. ACC 限充（电池保护）----------
# 电池健康度已约 68%，长期插电限制在 70% 能显著延缓鼓包
if command -v acc >/dev/null 2>&1; then
  log "设置 ACC 限充 70/65"
  acc 70 65 >/dev/null 2>&1 || log "ACC 设置失败，可手动: acc 70 65"
  acc --start >/dev/null 2>&1 || true
else
  log "未找到 acc，跳过限充（建议装 ACC 模块）"
fi

# ---------- 2. 安装 Alpine rootfs ----------
mkdir -p "$CHROOT"
if [ -x "$CHROOT/bin/sh" ]; then
  log "Alpine rootfs 已存在，跳过"
else
  log "下载 Alpine rootfs: $ALPINE_URL"
  cd "$ROOT"
  if command -v curl >/dev/null 2>&1; then
    curl -L -o "$ALPINE_TARBALL" "$ALPINE_URL"
  elif command -v wget >/dev/null 2>&1; then
    wget -O "$ALPINE_TARBALL" "$ALPINE_URL"
  else
    log "错误: 需要 curl 或 wget"
    exit 1
  fi
  log "解压到 $CHROOT"
  tar -xzf "$ALPINE_TARBALL" -C "$CHROOT"
  log "Alpine rootfs 安装完成"
fi

# ---------- 3. 配置 Alpine 内的 docker ----------
mkdir -p "$CHROOT/etc/docker"
cat > "$CHROOT/etc/docker/daemon.json" <<'EOF'
{
  "storage-driver": "vfs",
  "iptables": false,
  "bridge": "none",
  "log-level": "info"
}
EOF
log "写入 daemon.json（vfs 存储驱动，最稳；overlay2 可后续手动切换）"

# ---------- 4. 配置 Alpine 源（国内加速可选）----------
cat > "$CHROOT/etc/apk/repositories" <<'EOF'
https://dl-cdn.alpinelinux.org/alpine/v3.19/main
https://dl-cdn.alpinelinux.org/alpine/v3.19/community
EOF

log "下一步：在 Termux 里安装 docker CLI 到 Alpine chroot："
log "  chroot $CHROOT /bin/sh -c 'apk add --no-cache docker docker-cli-compose'"
log "然后运行 start-dockerd.sh"
