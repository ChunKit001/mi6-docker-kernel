# 小米 6 服务器改造记录

> 日期：2026-12-19　|　设备：小米 6（sagit）　|　状态：内核已刷入、Docker 已跑通并开机自启，青龙面板 2.24.0（Debian 12 镜像）已部署在 5700 端口

一句话结论：保留 MIUI Android 9 与 Magisk，只重编并刷入内核（`4.4.153-perf+`，带 Docker/WireGuard/CIFS/NFS 等能力），再用 Alpine chroot 运行 dockerd 25.0.5；服务一律以 `--network host` 方式部署。验证用镜像已清除，当前只运行青龙面板（`qinglong` 容器，`whyour/qinglong:debian`）。

---

## 1. 设备信息

| 项目 | 值 |
|---|---|
| 机型 / 代号 | 小米 6 / `sagit`（序列号 `359b790`） |
| SoC | 高通骁龙 835（`msm8998`） |
| Bootloader | 已解锁（可 fastboot / TWRP） |
| 系统 | MIUI 稳定版 `PKQ1.190118.001`，Android 9（**未改动**，安全补丁 2019-09-01） |
| 内核（改造前） | `4.4.153-perf+`，小米原厂内核（defconfig 关闭了大部分容器所需选项） |
| 内核（改造后） | `4.4.153-perf+`，源码 `MiCode/Xiaomi_Kernel_OpenSource` 分支 `sagit-p-oss`，gcc 4.9.x 20150123 编译（`#1 SMP PREEMPT Sat Dec 19 14:31:01 UTC 2026`） |
| Root | Magisk 21.1（原 boot.img 已被 Magisk patch，重打包 boot 后 root 自动保留） |
| 恢复环境 | TWRP（刷内核实际走 TWRP，`fastboot flash boot` 写 64MB 会卡死） |
| 内存 / 存储 | 6GB RAM；`/data` 110GB（清理后约 21GB 已用 / 89GB 可用） |
| 网络 | Wi-Fi `wlan0`：`192.168.77.13/24`（SSID `jojo-mix`） |
| 已装工具 | Termux（提供 util-linux `unshare`/`bash`）、ACC 充电控制模块（`capacity=(0 60 70 75 false)`，Magisk 模块） |
| 电脑端 | Windows，adb 连接；工作目录 `C:\Users\sin\WorkBuddy\2026-12-19-19-59-38\` |

---

## 2. 改造内容总览

1. **纠正前提**：Docker 自 0.9（2014）起不再依赖 LXC，只需要内核的 namespaces / cgroups / overlayfs / netfilter 等能力；这些在 Android 上是编译开关（`CONFIG_*`），所以路线是“重编内核打开开关 + 用户态跑 dockerd”。
2. **重编内核**（GitHub Actions，仓库 `ChunKit001/mi6-docker-kernel`）：
   - 在真机 `/proc/config.gz` 导出的 `kernel.config` 基线上，用 `docker.config` 覆盖打开 Docker 必需项与扩展项；
   - gcc 4.9 工具链与真机一致；
   - 通过 `jury-rig.sh` 集成 WireGuard（失败自动降级）；
   - 用 Magisk 自带 `magiskboot` 把编出的 `Image.gz-dtb` 拆成 kernel + dtb，重打包进原厂 boot.img；
   - 解决两处 vendor 模块兼容问题（见第 3 节）。
3. **刷入**：`adb reboot recovery` → TWRP 下 `adb push` 到 `/tmp/` → `dd` 写入 `/dev/block/bootdevice/by-name/boot`（写前写后 md5 校验，`2f9ca77bb95ca37400cf0057924b147a`）。
4. **用户态 Docker**：
   - Alpine 3.19 aarch64 rootfs 解压到 `/data/docker/alpine`；
   - chroot 内 `apk add docker docker-cli-compose`（Docker 25.0.5 / containerd / runc 1.1.12，约 287MB）；
   - 用 Termux `unshare -m` 建私有 mount namespace，在 chroot 下重新挂载 proc/dev/sys、cgroup v1 各控制器、`/dev/mqueue`、`/dev/pts`、`/dev/shm`，对 chroot 根做自 bind，然后 `chroot` 启动 dockerd；
   - `daemon.json`：`overlay2` 存储、`bridge: none`、`iptables: false`、`ip-forward: false`、`userland-proxy: false`；
   - Magisk `service.d/99-dockerd.sh` 开机自启（等待 `sys.boot_completed=1` 后再起，实测约 23 秒拉起）。
5. **验证**：见第 5 节。

---

## 3. 内核改动要点

**打开的配置（`docker.config`，全部内建 `=y`）**

- Namespaces：`NAMESPACES` / `PID_NS` / `NET_NS` / `IPC_NS` / `UTS_NS` / `USER_NS`
- Cgroups：`CGROUPS` / `CGROUP_DEVICE` / `CGROUP_FREEZER` / `CGROUP_SCHED` / `CGROUP_CPUACCT` / `CGROUP_PIDS` / `MEMCG` / `MEMCG_SWAP` / `CPUSETS` / `BLK_CGROUP` / `BLK_DEV_THROTTLING` / `NET_CLS_CGROUP` / `CGROUP_NET_PRIO` / `CFS_BANDWIDTH` / `FAIR_GROUP_SCHED`（关闭 `RT_GROUP_SCHED`）
- 存储：`OVERLAY_FS`
- 网络：`VETH` / `BRIDGE` / `BRIDGE_NETFILTER` / `NETFILTER` / `NF_NAT` / `NF_CONNTRACK` / `IP_NF_IPTABLES` / `FILTER` / `NAT` / `MASQUERADE` / `XT_MATCH_ADDRTYPE` / `XT_MATCH_CONNTRACK` / `XT_MARK` / `XT_TARGET_REDIRECT` / `IP_VS*` / `XT_MATCH_IPVS`
- 安全：`POSIX_MQUEUE` / `SECCOMP` / `SECCOMP_FILTER` / `KEYS`
- 扩展：`CIFS`(+`NLS_UTF8`,`NLS_CODEPAGE_437`)、`NFS_FS` V3/V4/V4.1/V4.2、`FANOTIFY`(+`ACCESS_PERMISSIONS`)、`BPF_SYSCALL` / `KPROBES` / `KPROBE_EVENTS`
- VPN：`WIREGUARD` / `NET_UDP_TUNNEL` / `CRYPTO_CHACHA20POLY1305` 等
- 版本字符串：保持 `CONFIG_LOCALVERSION="-perf"`，`.scmversion` 写 `+`，使 `uname -r` 仍为 `4.4.153-perf+`

**两处必须的兼容处理**

1. **模块签名**：`CONFIG_MODULE_SIG_FORCE=y` 会导致原厂签名的 vendor 模块（Wi-Fi `wlan.ko`、`exfat.ko` 等）加载失败（`Required key not available`）→ 在 `docker.config` 改为 `# CONFIG_MODULE_SIG_FORCE is not set`。
2. **MODVERSIONS CRC**：小米公开源码与出厂内核二进制构建不一致，vendor 模块的 `module_layout` CRC（期望 `0x31db4ef4`）无论怎么调 config 都对不上（原厂 config 编出 `0x78e5d1c3`，docker config 编出 `0x4afc6816`）→ CI 中 `scripts/patch-modversions.py` 在 `kernel/module.c` 的 `check_version()` 开头插入 `return 1;`，跳过 CRC 校验，仅由版本字符串把关。

**编译环境踩坑（均已固化进 `build.yml`）**：绕过高通 `gcc-wrapper.py`（缺 python2）；`HOSTCFLAGS += -fcommon`（dtc 在 GCC 10+ 下 `yylloc` 重复定义）；`scripts/split-gz-dtb.py` 正确拆分 `Image.gz-dtb` 避免 dtb 重复。

---

## 4. 手机上落地的文件与改动

| 路径 | 说明 |
|---|---|
| boot 分区 | 刷入新内核 `boot-docker.img`（原厂备份见下） |
| `/data/docker/alpine/` | Alpine 3.19 aarch64 rootfs + docker 25.0.5 / containerd / runc 1.1.12（约 358MB 含 dockerd 数据） |
| `/data/docker/alpine/etc/docker/daemon.json` | `overlay2`、`bridge: none`、`iptables: false`、`ip-forward: false`、`userland-proxy: false` |
| `/data/docker/bin/dockerd-ns.sh` | 私有 mount namespace 内准备挂载（proc/dev/sys、cgroup 控制器、mqueue/devpts/shm、chroot 根自 bind）并 exec dockerd |
| `/data/docker/bin/start-dockerd.sh` | 在本机拉起 `dockerd-ns.sh`，记录 pid 与日志 |
| `/data/docker/bin/in-chroot.sh` | 带完整 PATH 进入 chroot 执行命令的入口 |
| `/data/adb/service.d/99-dockerd.sh` | Magisk 开机自启：等 `sys.boot_completed=1` 后启动 dockerd |
| `/data/docker/bin/dx.sh` | 容器内执行命令的替代入口（util-linux `nsenter --root`） |
| `/data/docker/alpine/srv/qinglong/data/` | 青龙面板数据目录（容器内 `/ql/data`：db/config/scripts/log） |
| `/data/docker/logs/` | `boot.log`（自启记录）、`dockerd.log`（dockerd 日志） |
| `/data/docker/dockerd.pid` | 运行时 pid 文件 |
| `/sdcard/boot.img` | 原厂 boot 备份（= 电脑端 `mi6_backup/boot.img`，MD5 `44934f4ca4e1a25e4e34617cbba15645`），留在手机便于 TWRP 应急回滚 |
| 容器 / 镜像 | `qinglong`（`whyour/qinglong:debian`，2.24.0，`--network host`，5700 端口；详见第 9 节）；验证用 `hello-world`/`alpine`/`nginx` 已删除 |
| 容器内命令入口 | `/data/docker/bin/dx.sh <容器名> <命令...>`（`docker exec` 在本机不可用，见第 9 节） |

**用户态 Docker 的 5 个坑（脚本中已处理）**：Android 挂载点全部是 shared → 必须用 `unshare -m` 私有命名空间；cgroup 控制器要直接挂到 chroot 的 `/sys/fs/cgroup/` 下（普通 bind 不带子挂载）；chroot 的 `/` 必须自 bind 成挂载点，否则解包层时 `MS_SLAVE|MS_REC` 报 `EINVAL`；Android `cpuset` 用 `noprefix` 挂载（文件叫 `cpus`）runc 不认 → 不暴露 cpuset；`/dev/mqueue` 要在私有命名空间内先挂好避免 `device or resource busy`。

---

## 5. 验证结果

| 项目 | 结果 |
|---|---|
| 开机 / 系统 | ✅ MIUI 正常启动，Magisk root 保留（`uid=0`），内核 `4.4.153-perf+` |
| vendor 模块 | ✅ `wlan.ko`、`exfat.ko`、`msm_vidc` 等加载正常，Wi-Fi 自动重连 `jojo-mix` |
| WireGuard | ✅ `ip link add wg0 type wireguard` 成功 |
| dockerd | ✅ Docker 25.0.5 + overlay2，开机自启约 23s |
| 容器运行 | ✅ `hello-world`、`alpine:3.19`、`nginx:alpine` |
| 网络（host） | ✅ 容器内 DNS/外网 `wget example.com` 正常；`http://192.168.77.13/` 与 `127.0.0.1` 返回 nginx 页面 |
| 资源限额 | ✅ `--memory 256m`（`memory.limit_in_bytes=268435456`）、`--pids-limit 64`、`--cpus 1` 生效 |
| 持久化 | ✅ bind 卷 `/data/docker/volumes/...` 容器写入宿主机可见 |
| 重启恢复 | ✅ 重启后 dockerd 自启，`--restart unless-stopped` 容器自动拉起 |

**已知限制**

- **不能启用 Docker bridge**：创建/销毁 veth 会触发内核 panic 重启（`rmnet_config_notify_cb` 对非 rmnet 设备返回 `NOTIFY_BAD` → qtaguid `iface_stat` 残留已释放的 `net_device` → MIUI `MiuiNetworkPolicy` 读 `/proc/net/xt_qtaguid/iface_stat_fmt` 时在 `dev_get_stats` 空指针崩溃）。缓解：保持 `bridge: none` + `iptables: false`，容器统一 `--network host`；也避免在运行中删除 `wg0` 等自建 net_device。若以后要 bridge 需改内核通知链后重编。
- `cpuset` 控制器不可用（`--cpus` 走 CFS quota 仍有效）。
- Panic 后未落盘的镜像层可能残留 0 字节文件，需 `docker rmi <image> && docker system prune -af` 后重新 pull。
- 电脑（192.168.77.11）此前无法直连手机 192.168.77.13，手机本机访问正常，疑似路由器 AP 隔离，与手机无关。

---

## 6. 清理记录（本次）

### 6.1 GitHub 仓库 `ChunKit001/mi6-docker-kernel`

- **已删除**：`.github/workflows/diag.yml`（CRC 诊断用，已无用）、`scripts/setup.sh`（旧版 vfs 方案，已被 `apk-install-docker.sh` 取代）。
- **已同步为真机最终版**：`README.md`、`scripts/start-dockerd.sh`；新增 `scripts/dockerd-ns.sh`、`scripts/daemon.json`、`scripts/in-chroot.sh`、`scripts/99-dockerd.sh`、`scripts/apk-install-docker.sh`。
- **保留**：`build.yml`（可复现编译）、`boot.img.gz`（CI 打包原料，15MB）、`kernel.config`、`docker.config`、`scripts/split-gz-dtb.py`、`scripts/patch-modversions.py`、`REPORT.md`（本文件）。
- **待你处理**：GitHub 上还残留 7 条 Actions 历史记录与 4 个 artifact（其中 3 个是旧/弃用构建，约 45MB）。当前 GitHub token 没有 `Actions: write` 权限，API 返回 403 无法删除；可在网页 Actions 里逐条 Delete workflow run（保留最终成功的 `50498690484`，产物即当前刷入的镜像）。

### 6.2 本机（`C:\Users\sin\WorkBuddy\2026-12-19-19-59-38\`）

清掉约 270MB 临时文件，保留精简后的 143MB：

- **删除**：CI 日志与诊断抓取 `job_log*.txt`、`diag_log.txt`、`mkbuild.txt`、`module_c.txt`、`module_h.txt`、`genksyms.c.txt`；`ksrc_sparse/`（源码稀疏检出，2MB）；`vendor_ko/`（提取的 `wlan.ko`/`exfat.ko`，9MB）；`mi6_artifact/`、`mi6_artifact_v2/`、`mi6_artifact_v3.zip` 及其余 zip（旧构建）；`mi6_artifact_v3/repack|kernel`（打包日志与 .config）；`mi6_userland/`（探测脚本 `probe1-4.sh`、`test-*.sh`、`check.sh`、`selfcheck.sh` 及 Alpine rootfs 压缩包，最终脚本已入 `mi6_build/scripts/`）；`upload_to_github.py`（一次性上传工具）；`mi6_build/.git`（与远端历史不一致的本地空壳 git，15MB）、`mi6_build/boot.img`（与 `mi6_backup/boot.img` 重复，64MB）；以及操作过程中临时保存的凭据文件。
- **保留**：
  - `mi6_backup/boot.img` — 原厂 boot 备份（64MB，唯一退路，务必保存）
  - `mi6_artifact_v3/boot-docker.img` — 当前刷在手机上的内核（MD5 `2f9ca77bb95ca37400cf0057924b147a`）
  - `mi6_build/` — 与 GitHub 同步的编译包（README / 配置 / workflows / scripts / boot.img.gz）
  - `.workbuddy/memory/` — 项目记录

### 6.3 手机

- **删除**：`/data/local/tmp/` 下本次推送的 15 个文件（`alpine-minirootfs-*.tar.gz`、`apk-install-docker.sh`、`dockerd-ns.sh`、`start-dockerd.sh`、`in-chroot.sh`、`daemon.json`、`99-dockerd.sh`、`probe1-4.sh`、`check.sh`、`selfcheck.sh`、`test-bridge.sh`、`test-limits.sh`）；空目录 `/data/docker/cgroup`、`/data/docker/volumes`；apk 索引缓存 `/data/docker/alpine/var/cache/apk/*`（2MB）。未触碰系统/他人文件（`.studio`、`icons`、`screencap.png`、`shizuku*` 等）。
- **已删除验证用容器与镜像**：`docker rm -f web`、`docker rmi nginx:alpine`、`docker system prune -af`，`docker ps -a` 与 `docker images` 均为空；`/data/docker` 从 358MB 降到 288MB（其中 `/var/lib/docker` 仅 620KB），dockerd 仍在运行，下次 `docker run` 时再按需拉取镜像。
- **保留**：`/data/docker/`（alpine、bin、logs、dockerd.pid）、`/data/adb/service.d/99-dockerd.sh`；`/sdcard/boot.img`（原厂 boot 备份，64MB，建议保留备回滚）。

---

## 7. 日常运维命令

```sh
# 查看容器 / 镜像
adb shell 'su -c "/data/docker/bin/in-chroot.sh \"docker ps -a\""'
# 看 dockerd 日志 / 自启日志
adb shell 'su -c "tail -30 /data/docker/logs/dockerd.log"'
adb shell 'su -c "cat /data/docker/logs/boot.log"'
# 进入 Alpine chroot 交互 shell
adb shell 'su -c "/data/docker/bin/in-chroot.sh \"sh\""'
# 进容器执行命令（替代 docker exec）
adb shell 'su -c "/data/docker/bin/dx.sh qinglong ql --help"'
# 部署新服务（示例；必须 --network host，端口自行错开）
adb shell 'su -c "/data/docker/bin/in-chroot.sh \"docker run -d --name web --network host --restart unless-stopped nginx:alpine\""'
# 手动重启 dockerd
adb shell 'su -c "pkill -9 dockerd; pkill -9 containerd; rm -f /data/docker/dockerd.pid; sh /data/docker/bin/start-dockerd.sh"'
```

**回滚到原厂内核**（TWRP 下）：

```sh
adb reboot recovery
adb push mi6_backup/boot.img /tmp/
adb shell 'dd if=/tmp/boot.img of=/dev/block/bootdevice/by-name/boot bs=4096'
adb reboot
```

**重新编译内核**：GitHub 仓库 Actions →「Build Mi 6 Docker Kernel」→ Run workflow（约 10-20 分钟），下载 artifact 内 `boot-docker.img`，按 README「刷入步骤」用 TWRP dd。

---

## 9. 追加：青龙面板（QingLong）部署

**选型：Docker（`whyour/qinglong:debian`），没有走原生安装。** 理由：

- 本机 Docker 已跑通且有开机自启，`--network host` 直接复用手机 IP，不需要额外网络配置；
- 官方 `debian` 镜像就是 Debian 12 (bookworm)-slim + Node 24 + Python 3.11，自带定时调度（pm2 + 内置 cron）、依赖管理、脚本仓库等，原生装到 Android chroot 里要自己解决进程守护、依赖与升级，且没有 systemd；
- 容器把青龙的运行时与手机系统隔开，重装/升级只动一个容器 + `/srv/qinglong/data` 数据目录。

**部署参数**

```sh
docker run -d --name qinglong --hostname qinglong --network host --restart unless-stopped --no-healthcheck \
  -e TZ=Asia/Shanghai -e QlBaseUrl=/ -e QlPort=5700 \
  -v /srv/qinglong/data:/ql/data whyour/qinglong:debian
```

- 镜像：`whyour/qinglong:debian`（2.24.0，656MB，arm64 原生），数据卷 `/srv/qinglong/data` = 宿主机 `/data/docker/alpine/srv/qinglong/data`。
- 访问地址：`http://192.168.77.13:5700`（手机本机 `http://127.0.0.1:5700` 也可），host 网络直接监听 5700，无需 `-p`。
- 首次初始化：面板 2.24 首次访问需先设置管理员（`PUT /api/user/init`，密码不能为 `admin`）。已初始化为 `admin` / `eZCFbLHMKv69RL`，**登录后请在面板内修改密码**。

**验证结果**

| 项目 | 结果 |
|---|---|
| 容器状态 | ✅ `qinglong` Up，`--restart unless-stopped`，`docker restart` 后自动恢复 |
| 面板页面 / 健康接口 | ✅ `GET /` 200（`HTTP 1.1 200 OK text/html`）；`/api/health` 返回 `status: ok, http: true, grpc: true` |
| 登录 / 鉴权 | ✅ `POST /api/user/login` 返回 token（`code 200`） |
| 任务执行 | ✅ 用 API 建了临时 Shell 任务 `echo qinglong-smoke-ok` 并触发运行：日志 `qinglong-smoke-ok`，`Completed... took 2 seconds`，随后删除任务与日志 |
| 运行环境 | ✅ Debian 12、Node v24.18.1、Python 3.11.14、时区 CST（+0800） |

**本机环境限制：`docker exec` 不可用（与青龙无关，之前就有）**

- 现象：`docker exec`（runc exec）进入了容器的 UTS/PID/cgroup 命名空间，但根目录仍是 Android 宿主根，
  报 `chdir to cwd ("/ql") failed`；镜像自带的 `HEALTHCHECK` 正是 `docker exec curl /api/health`，因此容器会被标成 `unhealthy`。
- 处理：① 启动时加 `--no-healthcheck`（现在 `docker ps` 显示正常 `Up`）；② 新增 `/data/docker/bin/dx.sh <容器名> <命令...>`，
  用 Termux util-linux `nsenter --root` 进入容器并切根，实测可正常操作：`dx.sh qinglong sh -c 'date; node -v'`。
- 影响面：仅影响手工 `docker exec` / 镜像健康检查；容器内进程、端口服务、青龙任务调度均正常（已实测）。

**注意**：挂载空目录到 `/ql/data` 会遮住镜像内预装的 Python 包（官方文档提示）；脚本用到 `requests` 等库时，
在面板「依赖管理」里安装一次即可。

## 8. 待办与提醒

1. 撤销对话中出现过的 GitHub 细粒度 token 并重新生成（建议仅授予该仓库 Contents: Read/Write、Workflows: Read/Write、Actions: Read/Write）。
2. 用具备 Actions 权限的 token 或网页端删除 GitHub 上 6 条旧 run 与 3 个旧 artifact。
3. 登录青龙面板后尽快修改初始密码（当前 `admin / eZCFbLHMKv69RL`）；脚本若用 Python 第三方库，在面板「依赖管理」安装。
4. 想装的其他局域网服务（FileBrowser / SFTP / Samba / Syncthing / WebDAV）确定共享目录后可直接部署，一律 `--network host`。
