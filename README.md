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
- `scripts/split-gz-dtb.py`、`scripts/patch-modversions.py`：CI 用的两个小工具，分别负责拆分 `Image.gz-dtb`、跳过 `check_version()` 的 modversions CRC 校验。
- `scripts/apk-install-docker.sh`：在 chroot 内安装 docker + docker-cli-compose。
- `scripts/in-chroot.sh`：带完整环境变量进入 chroot 的快捷入口。
- `scripts/daemon.json`：dockerd 配置（overlay2 / bridge none / iptables false）。
- `scripts/dockerd-ns.sh`：私有 mount namespace 内准备 proc/dev/sys、cgroup、mqueue 并 exec dockerd。
- `scripts/start-dockerd.sh`：在本机启动 `dockerd-ns.sh`，记录 pid/日志。
- `scripts/99-dockerd.sh`：Magisk `service.d` 开机自启脚本。
- `scripts/dx.sh`：在运行中的容器里执行命令的替代入口（本机 `docker exec` 不可用，见下）。

## 编译步骤

1. 在 GitHub 新建一个空仓库（比如 `mi6-docker-kernel`）。
2. 把本目录的**全部文件**（含隐藏的 `.github` 目录）上传到仓库。
3. 打开仓库 → Actions → 「Build Mi 6 Docker Kernel」→ Run workflow。
   - 可选开关 `enable_wireguard`：默认开启。若集成或编译失败会自动降级为不带 WireGuard 的版本，不会导致整体失败。
4. 等待编译（约 10-20 分钟），在 Artifacts 下载 `mi6-docker-boot`。
5. 解压得到 `boot-docker.img`。
6. 从 Artifacts 里的 `kernel/out/.config` 确认关键选项为 `y`（PID_NS / CGROUP_DEVICE / OVERLAY_FS / MEMCG 等）。

## 刷入步骤（务必按顺序）

> 实测 `fastboot flash boot` 写 64MB 镜像会卡住，推荐进 TWRP 用 dd 刷。

1. 重启到 TWRP 并把新镜像推到 `/tmp/`：
   ```
   adb reboot recovery
   adb wait-for-recovery
   adb push boot-docker.img /tmp/
   ```
2. 在 TWRP 终端里 dd 写入 boot 分区，前后做 md5 校验（原 boot 已备份，可随时恢复）：
   ```
   adb shell 'md5sum /tmp/boot-docker.img; dd if=/tmp/boot-docker.img of=/dev/block/bootdevice/by-name/boot bs=4096; md5sum /dev/block/bootdevice/by-name/boot'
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

## 配置 Docker 用户态（已在真机验证通过）

> 实测结果：dockerd 25.0.5 + overlay2 正常启动；容器可运行；`--network host` 下 DNS/外网/局域网访问均正常；
> memory / pids / cpu cgroup 限额、bind 卷、reboot 后自动拉起均已验证。

1. 安装 Alpine rootfs（只需一次）：
   ```
   adb push alpine-minirootfs-3.19-aarch64.tar.gz /data/local/tmp/
   adb shell 'su -c "mkdir -p /data/docker/alpine && tar -xzf /data/local/tmp/alpine-minirootfs-3.19-aarch64.tar.gz -C /data/docker/alpine"'
   ```
2. 在 chroot 内装 docker（需网络）：
   ```
   adb push scripts/apk-install-docker.sh /data/local/tmp/
   adb shell 'su -c "sh /data/local/tmp/apk-install-docker.sh"'
   ```
   该脚本在私有 mount namespace 里挂好 proc/dev/sys、写 resolv.conf，再 `apk add docker docker-cli-compose`（实测约 287MB）。
3. 部署脚本与配置：
   - `scripts/in-chroot.sh` → `/data/docker/bin/in-chroot.sh`
   - `scripts/dockerd-ns.sh` → `/data/docker/bin/dockerd-ns.sh`
   - `scripts/start-dockerd.sh` → `/data/docker/bin/start-dockerd.sh`
   - `scripts/daemon.json` → `/data/docker/alpine/etc/docker/daemon.json`
   - `scripts/99-dockerd.sh` → `/data/adb/service.d/99-dockerd.sh`（Magisk 开机自启）
4. 启动：
   ```
   adb shell 'su -c "sh /data/docker/bin/start-dockerd.sh"'
   adb shell 'su -c "/data/docker/bin/in-chroot.sh \"docker ps\""'
   ```

### 用户态踩过的坑（脚本里都已处理）

| 现象 | 原因 | 处理 |
|---|---|---|
| `Devices cgroup isn't mounted` | 脚本里把 cgroup 设备挂到私有树后，普通 bind 不会带子挂载进 chroot | 在 chroot 的 `/sys/fs/cgroup/` 下直接挂载各控制器 |
| `remount /, flags: 0x84000: invalid argument` | dockerd 解包镜像层时对 chroot 的 `/` 做 `MS_SLAVE|MS_REC`，而 Alpine 目录不是挂载点 | 启动前 `mount $CHROOT $CHROOT` 自 bind |
| `cpuset.cpus: no such file or directory` | Android 的 `/dev/cpuset` 用 `noprefix` 挂载（文件叫 `cpus`），runc 不认 | 不暴露 cpuset 控制器，容器继承 root cpuset（全核） |
| `mqueue ... device or resource busy` | MIUI 无 `/dev/mqueue`，runc 在共享挂载上挂 mqueue 冲突 | 私有 mount namespace 内先挂好 `/dev/mqueue` |
| 私有 mount namespace 污染系统 | Android 所有挂载都是 shared | 用 Termux util-linux 的 `unshare -m`（默认 private propagation） |

### 网络模式：请用 `--network host`

- **不要开 Docker bridge（veth）**：在这台 MIUI 内核上创建/销毁 veth 会触发内核 panic
  （`rmnet_config_notify_cb` 对非 rmnet 设备的 NETDEV_UNREGISTER 返回 NOTIFY_BAD，导致 qtaguid 的
  `iface_stat` 残留已释放的 net_device；随后 MIUI 的 `MiuiNetworkPolicy` 读
  `/proc/net/xt_qtaguid/iface_stat_fmt` 时在 `dev_get_stats` 空指针崩溃，机器直接重启）。
- 因此 `daemon.json` 固定 `bridge: none` + `iptables: false`，容器全部用 `--network host`：
  直接占用手机 Wi-Fi IP（如 `192.168.77.13`）的端口，容器内 DNS 沿用 `/etc/resolv.conf`（223.5.5.5 / 119.29.29.29），
  外网与局域网访问均已验证。
- 每个容器需自行错开端口（nginx 80、gitea 3000 等）；对单机个人服务器足够。
- 同理，**尽量避免在运行中删除 WireGuard `wg0` 等自建 net_device**，存在同类风险。

### 当前状态与常用命令

```
# 看 dockerd 日志
adb shell 'su -c "tail -30 /data/docker/logs/dockerd.log"'
# 进 chroot 敲 docker（PATH 已配好）
adb shell 'su -c "/data/docker/bin/in-chroot.sh \"docker ps -a\""'
# 跑一个服务（示例：nginx 占用手机 80 端口，开机自启）
docker run -d --name web --network host --restart unless-stopped nginx:alpine
# 停/删
docker rm -f web
```

- 开机自启：`/data/adb/service.d/99-dockerd.sh` 等 `sys.boot_completed=1` 且 Termux 二进制可用后拉起 dockerd（约 23 秒）；带 `--restart` 的容器会自动恢复。
- 崩溃恢复提示：若内核 panic 重启，dockerd 尚未落盘的镜像层可能残留为 0 字节文件；执行 `docker rmi <image> && docker system prune -af` 后重新 pull 即可（已实测）。
- 提醒：`cpuset` 限额不可用（`--cpus` 走 cpu quota，仍有效）；`--memory`/`--pids-limit` 正常。
- 安全：对话中曾明文出现过 GitHub token，收尾后请到 GitHub 设置页撤销并重新生成。

### 已知环境限制：`docker exec` 不可用，用 `dx.sh` 代替

在「dockerd 跑在 Alpine chroot + 私有 mount namespace」这套环境里，`docker exec`（以及依赖它的镜像
`HEALTHCHECK`）会出问题：exec 进程进入了容器的 UTS/PID/cgroup 命名空间，但根文件系统仍是 Android 宿主根，
导致 `chdir to cwd ("/ql") failed` / `docker exec` 看不到容器内文件，容器状态也会显示 `unhealthy`。
容器本身运行、端口服务、任务调度都不受影响。处理方式：

- 创建容器时加 `--no-healthcheck`（避免状态被标记 unhealthy）。
- 需要进容器执行命令时用 `scripts/dx.sh <容器名> <命令...>`：它用 Termux 的 util-linux `nsenter --root` 进入容器
  的 mount/UTS/IPC/PID 命名空间并切换根目录，实测可用（如 `dx.sh qinglong ql --help`）。

### 青龙面板（QingLong 2.24.0，Debian 12 镜像，已部署）

镜像选 `whyour/qinglong:debian`（Debian 12 bookworm，Node 24 + Python 3.11，支持 arm64）。容器：

```sh
docker run -d --name qinglong --hostname qinglong --network host --restart unless-stopped --no-healthcheck \
  -e TZ=Asia/Shanghai -e QlBaseUrl=/ -e QlPort=5700 \
  -v /srv/qinglong/data:/ql/data whyour/qinglong:debian
```

- 数据目录（宿主机）：`/data/docker/alpine/srv/qinglong/data`（容器内 `/ql/data`，含 db/config/scripts/log）。
- 访问：`http://192.168.77.13:5700`（host 网络，直接监听 5700；手机本机 `127.0.0.1:5700` 同样可达）。
- 首次使用：`PUT /api/user/init` 设置管理员账号（密码不能是 `admin`），随后用 `/api/user/login` 登录；
  已初始化完成，账号见 `REPORT.md`/聊天记录，登录后请在面板里改密码。
- 注意：挂载空目录到 `/ql/data` 会遮住镜像里预装在 `/ql/data` 的 Python 包，脚本用到 `requests` 等时在面板
  「依赖管理」里安装一次即可。
- 管理任务日志在 `/srv/qinglong/data/log/`，面板里直接看更直观。

## 出问题怎么恢复

开机卡住或驱动失效时，进 TWRP 或重新进系统后把原 boot 刷回去：

```
adb push boot.img /sdcard/     # 原始 boot（含 Magisk）
adb shell 'su -c "dd if=/sdcard/boot.img of=/dev/block/bootdevice/by-name/boot"'
adb reboot
```

## 已验证结论与已知限制

- 真机已运行：内核 `4.4.153-perf+`（gcc 4.9）、MIUI 正常开机、Wi-Fi/热点、vendor 模块、Magisk root、WireGuard、Docker（dockerd 25.0.5）全部正常。
- `CONFIG_LOCALVERSION="-perf"` 必须保持（真机 `uname -r` 的 `+` 由 `.scmversion` 提供）。
- `CONFIG_MODULE_SIG_FORCE` 必须关闭，且需跳过 `check_version()` 的 modversions CRC 校验（小米公开源码与出厂二进制的 CRC 无法对齐），否则 vendor 模块报 `Required key not available` / `disagrees about version of symbol`。
- 限制：不能启用 Docker bridge（创建/销毁 veth 会触发 MIUI 内核 panic），容器统一 `--network host`；`cpuset` 控制器不可用（`--cpus` 走 cpu quota 仍有效）。
