# dingdong-mini2-ha-va

一键将**京东叮咚 mini2（`LS-TOP2` / MT8516）**从停服原厂系统解锁为干净的 **2018 出厂基线 + Root ADB + Dropbear SSH + 极致资源释放环境**（无任何业务绑定与单机隐私污染），为接入 Home Assistant 语音卫星与音乐播放打好统一底座。

## 路线图

- [x] **Phase 1**：只读 128 MB NAND 备份、硬件/RSA 门禁、一键对齐 2018 基线、纯净通用 Root/SSH 与极致资源释放
- [ ] **Phase 2**：6 麦阵列 + 2 路硬件参考回采（8ch TDM）与自适应声学校准
- [ ] **Phase 3**：ESPHome Assist 本地语音卫星与 Sendspin / Music Assistant 音乐播放

## 快速开始（3 步完成，无需 WSL2）

> **操作前提**：自备支持数据传输的 Micro-USB 数据线（原装线仅供电）；每次进 BROM 前**先开脚本等待，再按住 `Vol+` + `Vol-` 插线**。

1. **装驱动（仅首次）**：按 [驱动与 BROM 说明](docs/01-brom-and-backup.md) 克隆 `mtkclient` 并用 `wait_brom.py` + Zadig 安装 `WinUSB`；将 `adb` / `fastboot` 加入 `PATH`。
2. **双击 [`start.bat`](start.bat)**（或运行 `python dingdong_setup.py`）：
   - **第 1 次插线**：全片 128 MB 只读备份 → PRBS-15 解扰拆区 → UBOOT/RSA 公钥硬件核验；
   - **拔线后第 2 次插线**：刷入纯净通用 `USRDATA` → 2019 OTA 自动安全降级对齐 2018 Slot A → 校验 0-ECC 健康读写 → 回收 Slot B 存储 → 可选自动配网。
3. **联网与登录**（详看 [使用与救砖指南](docs/02-root-adb-ssh.md)）：
   ```powershell
   adb shell dd-wifi "你的WiFi名称" "你的WiFi密码"
   ssh root@<音箱IP>   # 默认密码 dingdong，登录后请用 passwd 修改
   ```

## 刷机后释放的设备资源（0 业务污染）

| 资源项 | 状态 / 容量 | 说明 |
| :--- | :--- | :--- |
| **可用物理内存** | **~205–210 MiB** / 241.8 MiB | 自动停用京东云端、`appmainprog`、`logupload`、抓包及重复 syslog |
| **ZRAM 压缩交换** | **96 MiB**（`/dev/zram0`） | `lzo` 4 流压缩、0 闪存磨损，附带小内存音频 VM 调优 |
| **`/data` (`mtd10`)** | **~13 MiB**（`noatime,compr=zlib`） | 仅保留 Root ADB、Dropbear SSH、配网工具，保留设备自身原厂 MAC |
| **`/data/opt` (`mtd9`)** | **~36 MiB 有效**（45 MiB 原始） | 回收闲置 Slot B `ROOTFS2`（自动跳过坏块，`noatime,compr=zlib`） |
| **`/data/models` (`mtd3`)** | **~2.5 MiB 有效**（5.75 MiB 原始） | 回收闲置 Slot B `BOOTIMG2`（`noatime,compr=zlib`） |

## 仓库结构

```text
dingdong-mini2-ha-va/
├── start.bat / dingdong_setup.py       # 一键备份、硬件核验、对齐 2018 基线与资源释放向导
├── firmware/2018_baseline/             # 预置 2018 基线、userdata_universal.ubi 与 SHA-256 清单
├── docs/
│   ├── 01-brom-and-backup.md           # BROM WinUSB 驱动配置（首次一次）
│   ├── 02-root-adb-ssh.md              # 向导参数、dd-wifi / SSH / 构建与救砖
│   └── hardware-notes.md               # LS-TOP2 / MT8516 硬件规格与安全边界
└── tools/
    ├── nand-reader/                    # BROM 锁定、只读 NAND 备份与 PRBS-15 解包源码及工具
    └── root-bootstrap/                 # userdata_universal 构建脚本、Fastboot 引导与 mtd_flasher 源码
```

## 外部依赖与免责声明

- 外部依赖：[bkerler/mtkclient](https://github.com/bkerler/mtkclient)、[Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools)、[Zadig](https://zadig.akeo.ie/)。
- 本项目仅供个人学习与旧硬件再利用，**严禁改动 `pgpt`、`UBOOT`、`NVRAM`、`SEC_RO`、`BMT_RSV` 或未合法签名的内核/`ROOTFS`**，刷机前请妥善保存工具生成的全量备份。
