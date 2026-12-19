# 小米 6 (sagit) Docker 内核编译包

目标：在保留 MIUI / Android 9 的前提下，编译一个支持 Docker 的 4.4.153 内核，并可选用 VPN（WireGuard）等服务器扩展能力。

## 关键事实（已对真机核实）

| 项目 | 值 |
|---|---|
| 系统 | MIUI 稳定版 `PKQ1.190118.001`，Android 9（**不改动**） |
| 内核 | `4.4.153-perf+`，源码用官方 `sagit-p-oss` 分支（版本精确匹配） |
| 工具链 | **gcc 4.9**（与真机一致，保证 `CONFIG_MODVERSIONS` 的 vendor 模块 CRC 匹配） |
| Root | 备份的 boot.img **已被 Magisk 21.1 patch**（含 `.backup/.magisk`），重打包后 root 自动保留 |
| 文件系统 | `/data` 无 `noexec`，可直接 chroot |
| 缺失的关键能力 | PID_NS / USER_NS / CGROUP_DEVICE / MEMCG / OVERLAY_FS / POSIX_MQUEUE 等（原厂内核关闭，需本次打开） |

## 文件说明

- `kernel.config`：真机 `/proc/config.gz` 导出的完整配置（5094 行），作为编译基线。
- `docker.config`：本次要打开的 Docker + 扩展选项片段（含依赖），覆盖在基线上。
- `boot.img.gz`：真机 boot 分区备份的 gzip 压缩包（64MB→15MB，MD5 `44934f4c...`），已含 Magisk patch；Actions 打包前解压并校验 MD5。
- `.github/workflows/build.yml`：GitHub Actions 编译脚本（gcc 4.9 + WireGuard 可降级 + magiskboot 重打包）。
- `scripts/setup.sh`：ACC 限充 + Alpine rootfs 安装。
- `scripts/start-dockerd.sh`：私有 mount namespace + cgroup/mqueue 修复 + 启动 dockerd。

## 编译步骤

1. 在 GitHub 新建一个空仓库（比如 `mi6-docker-kernel`）。
2. 把本目录的**全部文件**（含隐藏的 `.github` 目录）上传到仓库。
3. 打开仓库 → Actions → 「Build Mi 6 Docker Kernel」→ Run workflow。
   - 可选开关 `enable_wireguard`：默认开启。若集成或编译失败会自动降级为不带 WireGuard 的版本，不会导致整体失败。
4. 等待编译（约 10-20 分钟），在 Artifacts 下载 `mi6-docker-boot`。
5. 解压得到 `boot-docker.img`。
6. 从 Artifacts 里的 `kernel/out/.config` 确认关键选项为 `y`（PID_NS / CGROUP_DEVICE / OVERLAY_FS / MEMCG 等）。

## 刷入步骤（务必按顺序）

1. 推送新镜像到手机：
   ```
   adb push boot-docker.img /sdcard/
   ```
2. dd 写入 boot 分区（原 boot 已备份，可随时恢复）：
   ```
   adb shell 'su -c "dd if=/sdcard/boot-docker.img of=/dev/block/bootdevice/by-name/boot"'
   ```
3. 重启：
   ```
   adb reboot
   ```
4. 开机后验证内核版本、配置、root：
   ```
   adb shell 'su -c "uname -a; zcat /proc/config.gz | grep -E \"CONFIG_(PID_NS|CGROUP_DEVICE|OVERLAY_FS|MEMCG|WIREGUARD)\"; id"'
   ```
   `id` 若返回 `uid=0` 说明 Magisk root 已保留。

## 配置 Docker 用户态

1. 先装 Alpine rootfs 并设置 ACC 限充（root 下运行）：
   ```
   adb push scripts/setup.sh /data/local/tmp/setup.sh
   adb shell 'su -c "sh /data/local/tmp/setup.sh"'
   ```
2. 在 chroot 里安装 docker CLI：
   ```
   adb shell 'su -c "chroot /data/docker/alpine /bin/sh -c \"apk add --no-cache docker docker-cli-compose\""'
   ```
3. 启动 dockerd（root 下运行，内部会在私有 mount namespace 里修好 cgroup/mqueue）：
   ```
   adb push scripts/start-dockerd.sh /data/local/tmp/start-dockerd.sh
   adb shell 'su -c "sh /data/local/tmp/start-dockerd.sh"'
   ```
4. 在 chroot 里验证：
   ```
   adb shell 'su -c "chroot /data/docker/alpine /bin/sh -c \"docker info\""'
   ```

说明：当前 daemon.json 用 `vfs` 存储驱动 + 关闭 bridge/iptables，这是为了先让 daemon 稳定起来。确认内核 overlayfs 可用后，可改为 `overlay2` 并开启网络获得完整功能。

## 出问题怎么恢复

开机卡住或驱动失效时，进 TWRP 或重新进系统后把原 boot 刷回去：

```
adb push boot.img /sdcard/     # 原始 boot（含 Magisk）
adb shell 'su -c "dd if=/sdcard/boot.img of=/dev/block/bootdevice/by-name/boot"'
adb reboot
```

## 已知风险（诚实说明）

- **这是"具备 Docker 内核能力"的内核，不保证 Docker 一次跑通。** 已知有小米 6 用户改内核后卡在 `runc ... mqueue ... device or resource busy`；本方案的 `start-dockerd.sh` 专门针对该点做了修复，但仍需真机验证。
- `CONFIG_LOCALVERSION="-perf"` 必须保持（真机 `uname -r` 的 `+` 是编译脚本自动加的），改了会导致模块版本检查失败。
- WireGuard 在 4.4 上靠 backport 补丁，属"梦想档"：编译失败会自动降级，不影响 Docker 主线。
- 驱动兼容性：gcc 4.9 与真机一致，理论上 vendor 模块（Wi-Fi/指纹/充电）能正常工作；但仍建议刷前备份 boot。
