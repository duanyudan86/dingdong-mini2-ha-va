# 第二步：开启持久化 ADB Shell、Root 权限与 Dropbear SSH

本方案的核心原则是**零风险、不动任何签名分区**：

- `UBOOT`、`TEE1`、`BOOTIMG1`、`ROOTFS1` 等签名/只读分区 **100% 保持原厂未动**；
- 所有持久化改造仅落在可写用户分区 **`USRDATA`（`mtd10` / `/data`）** 中。

---

## 1. 工作原理

1. **原厂测试模式入口**：原厂 `dingdong.service`（`/usr/bin/daemon.bin`）启动时会检查 `/data/dingdong/etc/log.txt`。当该文件存在时，系统自动进入测试模式并启动 `android-tools-adbd.service`（以 `root` 身份执行 `/data/usr/bin/android-gadget-setup` 与 `/data/usr/bin/adbd`）。
2. **解耦的独立 systemd 服务**：自定义的 `/data/usr/bin/android-gadget-setup` 开启 USB 复合模式 `rndis,adb`，并在 `/run/systemd/system/` 中动态注册两个脱离 `adbd` cgroup 的服务：
   - `custom-boot.service` → `/data/usr/bin/custom-boot.sh`：自动停用失效的云端与抓包服务（`dingdong`、`upgrade_app`、`tcpdump`、`stp_dump`），保留 Wi-Fi/蓝牙底层服务；绑定持久化 `/home/root` 与 `/etc/shadow`；配置 USB RNDIS (`192.168.7.2/24`)；支持 `/data/etc/wpa_supplicant.conf` 自动连 Wi-Fi 与 `/data/etc/boot.d/*.sh` 自定义启动脚本。
   - `dropbear.service` → `/data/usr/sbin/dropbear`：在 TCP 22 端口提供持久化 SSH / SCP（首次开机自动生成本机独立的 Ed25519 主机密钥）。

> **为什么要分两步（Fastboot 引导 → 设备原生 `ubiformat`）？**  
> 直接通过 `fastboot flash USRDATA` 写入 UBI 镜像时，Fastboot 不会跳过块尾部全 `0xFF` 的空闲页，容易导致 Linux 挂载 UBIFS 后写入新节点时触发 `ECC error -74` 降级只读。因此最稳妥的做法是：
> 1. 先用 RAM-boot Fastboot 刷入临时/引导 `USRDATA` 获得 ADB Shell；
> 2. 进入音箱系统后，使用音箱**原生 Linux 内核的 `/usr/sbin/ubiformat /dev/mtd10`** 写入启用了 `mkfs.ubifs -F`（`--space-fixup`）的最终持久化镜像，实现 **0 ECC 错误**洁净挂载。

---

## 2. 自行获取所需的外部工具

以下第三方/厂商文件不包含在本仓库中，请按需提前准备：

1. **Android SDK Platform-Tools（`adb`、`fastboot`）**：从 [Android 官网](https://developer.android.com/tools/releases/platform-tools) 下载并加入 `PATH`（或在运行脚本时通过 `--adb` / `--fastboot` 指定路径）。
2. **MT8516 RAM-boot Fastboot 镜像（`lk.bin`）**：用于通过 BootROM 加载到内存启动 Fastboot（公版 MT8516 / iFLYOS 刷机包中的 `lk.bin`）。
3. **静态编译 ARM64 `dropbearmulti`**（如需 SSH/SCP，强烈推荐）：使用 `aarch64-linux-gnu-gcc` 静态编译 [Dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html)（启用 `MULTI=1 STATIC=1 PROGRAMS="dropbear dropbearkey scp"`）。若暂不需要 SSH，也可省略该文件，先开启纯 ADB Shell。
4. **Linux / WSL2 构建环境**：需要 `mtd-utils`（提供 `mkfs.ubifs` 和 `ubinize`）以及 `ubi_reader`（用于解包备份中的 `USRDATA` 分区目录树）：
   ```bash
   sudo apt update && sudo apt install -y mtd-utils python3-pip
   pip3 install ubi-reader
   ```

---

## 3. 构建持久化 `USRDATA` UBI 镜像（Linux / WSL2）

1. 从你第一步的备份中提取原厂 `USRDATA` 分区镜像（`mtd10`），并用 `ubireader_extract_files` 解包出原始 `useradata` 目录树（保证保留原厂 `/data/usr/bin/adbd` 及声学资源等必要文件）。
2. 运行本仓库的脱敏构建脚本 `tools/root-bootstrap/build_userdata_persistent.sh`：

```bash
export SRC_TREE="/path/to/extracted/useradata"
export OUT_DIR="/path/to/output"

# 可选：指定静态编译的 ARM64 dropbearmulti（不设置则跳过 SSH 安装）
export DROPBEAR_BIN="/path/to/bin_arm64/dropbearmulti"

# 可选：预置你的 ADB 公钥（通常位于 ~/.android/adbkey.pub）
export ADB_PUBKEY="/path/to/adbkey.pub"

# 可选：预置你的 SSH 公钥到 /home/root/.ssh/authorized_keys
export SSH_PUBKEY="$HOME/.ssh/id_ed25519.pub"

# 可选：从解包的 ROOTFS1 提供初始 /etc/shadow（未提供时设备首次开机自动从 /etc/shadow 复制）
export ROOTFS_TREE="/path/to/extracted/rootfs1"

bash tools/root-bootstrap/build_userdata_persistent.sh
```

构建完成后会在 `$OUT_DIR` 生成：
- `userdata_persistent.ubi`（精确匹配原厂几何参数：`-m 2048 -e 126976 -c 129 -F`，卷名 `useradata`，`vol_flags=autoresize`）
- 终端会输出该镜像的 **SHA-256**，请记录下来供第 5 步校验使用。

---

## 4. 通过 RAM-boot Fastboot 引导写入 `USRDATA`

在 Windows 仓库根目录运行：

```powershell
python tools\root-bootstrap\flash_usrdata_adb.py `
  --ubi path\to\userdata_persistent.ubi `
  --lk path\to\lk.bin `
  --mtkclient .\mtkclient `
  --fastboot fastboot `
  --adb adb
```

操作流程：
1. 脚本会等待音箱进入 BROM（`Vol+` + `Vol-` 上电插 USB）；
2. 将 `lk.bin` 上传到 SRAM `0x201000` 并跳转启动内存版 Fastboot（**不会改写闪存中的 `UBOOT`**）；
3. 自动执行 `fastboot erase USRDATA` 与 `fastboot flash USRDATA` 并重启音箱；
4. 重启约 20~40 秒后，USB 会枚举为 `0E8D:2005`（`rndis,adb` 复合设备），脚本自动探测 `adb devices` 并打印系统状态。

---

## 5. 使用音箱原生内核 `ubiformat` 彻底固化（消除 ECC 风险）

进入 ADB Shell 后，为了彻底避免 Fastboot 刷写 UBI 带来的块尾空白页 ECC `-74` 风险，建议立刻在音箱上用原生内核 `ubiformat` 重新写入一次同一份镜像：

```powershell
# 1. 将镜像和固化脚本推送到音箱内存盘 /tmp/
adb push path\to\userdata_persistent.ubi /tmp/userdata_persistent.ubi
adb push tools\root-bootstrap\reflash_mtd10.sh /tmp/reflash_mtd10.sh

# 2. 通过独立 systemd 临时单元执行（避免停止 adbd 时中断脚本）
adb shell "chmod +x /tmp/reflash_mtd10.sh && systemd-run --unit=reflash-mtd10 /tmp/reflash_mtd10.sh /tmp/userdata_persistent.ubi <你的镜像SHA256>"
```

执行约 10~20 秒后，ADB 会短暂断开再自动重连。重连后检查日志并重启验证：

```powershell
adb shell "cat /tmp/reflash_mtd10.log"
adb shell "reboot"
```

重启后验证 `/data` 为 `rw` 挂载且无 ECC 错误：

```powershell
adb shell "mount | grep /data; ubinfo -d 1 -a; dmesg | grep -iE 'ecc|ubifs' | tail -n 20"
```

---

## 6. 日常连接、安全加固与恢复出厂

### 6.1 ADB / SSH / RNDIS 连接

```powershell
# ADB Root Shell
adb shell

# 通过 ADB 端口转发使用 SSH / SCP
adb forward tcp:2222 tcp:22
ssh -p 2222 root@127.0.0.1
scp -O -P 2222 local_file root@127.0.0.1:/data/
```

- **USB RNDIS 直连**：在 Windows 网络适配器中将 `Remote NDIS Compatible Device` 手动配置 IP 为 `192.168.7.1 / 255.255.255.0`，即可直连 `ssh root@192.168.7.2`。
- **修改 Root 密码**：登录后直接运行 `passwd` 即可持久化保存到 `/data/etc/shadow`。
- **开机自动连接 Wi-Fi**：编辑 `/data/etc/wpa_supplicant.conf`，填入你的 `network={ ssid="..." psk="..." }` 后重启即可自动连接并获取 IP。

### 6.2 恢复出厂 `USRDATA`（救砖）

- **系统仍可连 ADB/SSH 时**：将备份中提取的原厂 `USRDATA.bin` 推送到 `/tmp/USRDATA.bin`，使用同一个 `reflash_mtd10.sh` 刷回：
  ```powershell
  adb push backup\partitions\USRDATA.bin /tmp/USRDATA.bin
  adb push tools\root-bootstrap\reflash_mtd10.sh /tmp/reflash_mtd10.sh
  adb shell "chmod +x /tmp/reflash_mtd10.sh && systemd-run --unit=restore-mtd10 /tmp/reflash_mtd10.sh /tmp/USRDATA.bin"
  ```
- **系统无法进入 ADB 时**：按住 `Vol+` + `Vol-` 上电进入 BROM，重新运行第 4 步的 `flash_usrdata_adb.py` 指向原厂 `USRDATA.bin` 或持久化 UBI 镜像即可恢复。
