# 第二步：一键刷机、配网使用与救砖

无论原机是 2018 出厂还是 2019 OTA，[`dingdong_setup.py`](../dingdong_setup.py) 都会先完成全片只读备份与硬件核验，再统一对齐至官方签名 2018 出厂 `Slot A`（保留各自原厂 `NVRAM`/MAC，0 单机隐私污染）并回收 Slot B 闲置存储。

## 1. 运行一键向导

Windows 直接双击根目录 `start.bat`，或命令行执行：

```powershell
python dingdong_setup.py
```

按提示完成两次 `Vol+` + `Vol-` 插线（第 1 次：128 MB 只读备份 + PRBS-15 解包 + RSA 硬件门禁；第 2 次：RAM-boot Fastboot 写入通用 `USRDATA` → 自动对齐 2018 Slot A → 校验 0-ECC 健康读写 → 自动格式化挂载 `/data/opt` 与 `/data/models`）。

常用参数：

| 参数 | 说明 |
| :--- | :--- |
| `--wifi-ssid` / `--wifi-psk` / `--no-wifi` | 命令行预设 Wi-Fi 或跳过交互询问 |
| `--verify-only <backup_dir>` | 仅核验已有备份完整性与芯片/UBOOT 硬件门禁 |
| `--skip-backup --backup-dir <dir>` | 跳过备份阶段（需已自行备份） |
| `--skip-storage-expand` | 不格式化回收 Slot B（保留原 Slot B 不动） |

## 2. 联网、SSH 与常用命令

刷机完成后断网开机即有 Root ADB 与 Dropbear SSH（默认开启 96 MiB ZRAM、`noatime,compr=zlib` 与三区压缩挂载）：

```powershell
# 1. ADB 一条命令配网并立即连接（永久保存并在每次开机自动重连）
adb shell dd-wifi "你的WiFi名称" "你的WiFi密码"

# 2. 通过 Wi-Fi 或 USB 转发登录 SSH / SCP（默认 root 密码: dingdong，登录后请用 passwd 修改）
ssh root@<音箱IP>
adb forward tcp:2222 tcp:22 && ssh -p 2222 root@127.0.0.1
scp -O -P 2222 local_file root@127.0.0.1:/data/opt/

# 3. 核验系统资源、基线版本与服务状态（v2.0 极限清零基线）
adb shell "cat /data/etc/baseline-version; df -h /data /data/opt /data/models; free -m; cat /proc/swaps"
adb shell "grep '^AnonPages:' /proc/meminfo; systemctl list-units --type=service --state=running --no-pager"
```

- USB RNDIS 网卡静态 IP 为 `192.168.7.2/24`（PC 端配 `192.168.7.1/24` 可直连 `ssh root@192.168.7.2`）。
- 基线版本与目录契约：`/data/etc/baseline-version` 为 `2018-v2.0.0-minimal`；开机扩展入口为 `/data/etc/boot.d/*.sh`（可执行权限），应用可独占使用 `/data/opt` 与 `/data/models`。
- 极限清零默认状态：仅保留 `android-tools-adbd`、`dropbear`、`launcher_6627`（+ PID 1 `systemd`）三项常驻服务；`6627_btservice`、`ntpd`、`busybox-klogd/syslog`、`getty`、`systemd-logind`、`dbus`、`systemd-udevd`（冷插拔就绪后停止）、`systemd-journald` 与 `systemd-coredump.socket` 均已自动停止。应用层可通过 `/dev/stpbt`（读取 `/data/BT_Addr`）直连原生 H4 HCI BLE，并通过 `nl80211` 直连 Wi-Fi。
- 调试逃生开关（需要时在 `/data/etc/` 创建对应空文件并重启即可保留）：
  - `keep_btservice`：保留 `6627_btservice.service`（兼容旧版 `dingdong_prov`）
  - `keep_tty`：保留 `serial-getty@ttyS0` 与 `getty@tty1`
  - `keep_debug_daemons`：保留全部调试/日志服务（`dbus`、`udevd`、`journald`、`logind`、`ntpd`、`btservice`、`getty`、`coredump.socket`）

## 3. 自行复现构建通用镜像（Linux / WSL2，可选）

仓库预置镜像由 [`tools/root-bootstrap/build_userdata_universal.sh`](../tools/root-bootstrap/build_userdata_universal.sh) 生成：

```bash
sudo apt install -y mtd-utils
ADBD_BIN=/path/to/adbd DROPBEAR_BIN=/path/to/dropbearmulti bash tools/root-bootstrap/build_userdata_universal.sh
```

## 4. 恢复出厂 `USRDATA`（救砖）

音箱断电，先运行恢复命令，再按住 `Vol+` + `Vol-` 插线进 BROM 即可将备份的 `USRDATA.bin` 写回：

```powershell
python tools\root-bootstrap\flash_usrdata_adb.py --ubi backup\<时间戳>\extracted\partitions\USRDATA.bin --lk firmware\2018_baseline\lk.bin
```
