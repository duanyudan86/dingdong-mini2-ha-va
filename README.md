# mt8516-speaker-firmware

面向 **MediaTek MT8516** 平台智能音箱的开源底层固件与工具集，聚焦**进入 BROM、严格只读 NAND 全量备份、免改签名分区的持久化提权（Root / ADB / SSH / RNDIS）、硬件资源释放**以及**多款 MT8516 机型的持续兼容**，让停服或受限的 MT8516 音箱恢复为可自由开发的标准 Linux 硬件平台。

> **仓库定位说明**  
> 本仓库仅负责底层刷机、备份、提权、硬件外设资源利用与 MT8516 平台适配。上层语音助手、自适应声学校准、Sendspin / Music Assistant 播放等应用层实现将在独立仓库中维护，以便不同应用自由复用同一底层底座。

---

## 支持设备矩阵

| 设备型号 | 主控 / 闪存 | 拾音与音频硬件 | 当前状态 |
| :--- | :--- | :--- | :--- |
| **京东叮咚 mini2（`LS-TOP2`）** | MT8516（4×A35 `aarch64`）/ 256 MB RAM / 128 MB SLC NAND | 双 AC108（**6 麦环形阵列 + 2 路硬件回采，8ch TDM**）+ TI TLV320AIC | ✅ 已完成只读全量备份、持久化 Root / ADB / SSH / RNDIS 与云端停用 |
| **更多 MT8516 智能音箱** | MT8516 平台（SLC/SPI NAND / eMMC） | 视具体机型而定 | 🚧 持续适配中（欢迎 PR / Issue 提交分区与硬件信息） |

---

## 项目路线图（Roadmap）

- [x] **Phase 1（叮咚 mini2）**：进入 BROM 模式、自研只读 SRAM NAND 全量备份工具、持久化 Root / ADB / Dropbear SSH / USB RNDIS、自动停用失效云端服务
- [ ] **Phase 2（硬件资源利用）**：整理 6 麦环形阵列（ALSA `TDM_Capture`）、DAC 播放、LED 灯环、按键事件及原厂离线声学前端等底层硬件调用文档与基础工具
- [ ] **Phase 3（多机型兼容）**：扩展支持更多基于 MT8516 的智能音箱（不同 NAND 颗粒/分区表/开机触发机制适配）

---

## 硬件亮点（以叮咚 mini2 为例）

- **主控**：MediaTek **MT8516**（四核 ARM Cortex-A35，64 位 `aarch64`），256 MB DDR3L（停用原厂云端服务后可用内存约 `207 MB`）
- **拾音硬件**：双颗 X-Powers **AC108** 组成 **6 麦环形阵列 + 2 路扬声器硬件参考回采（8ch TDM）**
- **音频输出**：TI **TLV320AIC** DAC
- **系统**：Yocto Linux（Kernel `4.4.22`，`systemd` + `BusyBox`），**无需修改任何签名启动分区**即可在 `USRDATA (mtd10)` 上实现持久化 Root

更多参数与分区详情请查看 [硬件规格与分区笔记](docs/hardware-notes.md)。

---

## 仓库目录结构

```text
mt8516-speaker-firmware/
├── README.md                                 # 项目总览、支持设备与路线图
├── LICENSE                                   # MIT 协议
├── .gitignore
├── .gitattributes
├── docs/
│   ├── 01-brom-and-backup.md                 # 第一步：进入 BROM 模式与 128MB NAND 只读全量备份
│   ├── 02-root-adb-ssh.md                    # 第二步：构建持久化 USRDATA、开启 ADB Shell / Root / SSH
│   └── hardware-notes.md                     # LS-TOP2 / MT8516 硬件规格、分区表与安全边界
└── tools/
    ├── nand-reader/                          # 自研 AArch64 纯只读 SRAM NAND 备份工具
    │   ├── dump_nand_readonly.py             #   主控脚本（通过 BootROM 加载并校验备份）
    │   ├── connect_live_dump.py              #   连接已在 SRAM 运行的读取器（可选诊断）
    │   ├── src/                              #   C / 汇编 / 链接脚本源码
    │   └── prebuilt/
    │       └── mt8516_nand_reader.bin        #   预编译只读 SRAM payload（5.6 KB）
    └── root-bootstrap/                       # Root / ADB / SSH 持久化脚本
        ├── build_userdata_persistent.sh      #   在 Linux/WSL 中构建脱敏持久化 USRDATA UBI 镜像
        ├── flash_usrdata_adb.py              #   BROM -> RAM 启动 Fastboot -> 刷写 USRDATA 引导
        └── reflash_mtd10.sh                  #   音箱原生内核 ubiformat 刷写/恢复 mtd10 脚本
```

---

## 快速开始

> **线材注意事项**：设备原装自带的 **Micro-USB 线仅用于供电，不具备数据传输能力**。进入 BROM、备份固件或连接 ADB/RNDIS 时，请务必**自备支持数据传输的 Micro-USB 数据线**。

请严格按以下顺序操作，**务必先完成只读全量备份再进行任何刷写**：

1. 阅读 [安全边界与硬件信息](docs/hardware-notes.md)
2. [进入 BROM 模式并完成 128 MB NAND 全量只读备份](docs/01-brom-and-backup.md)
3. [构建并刷入持久化 USRDATA，开启 ADB Shell / Root / SSH / RNDIS](docs/02-root-adb-ssh.md)

---

## 外部依赖说明

为保持仓库轻量与合规，本仓库**仅内置**自研的 `mt8516_nand_reader.bin`（5.6 KB）。其余第三方工具请按文档指引从官方渠道自行获取：

- [bkerler/mtkclient](https://github.com/bkerler/mtkclient)（用于 BootROM USB 握手通信）
- [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools)（`adb`、`fastboot`）
- [Zadig](https://zadig.akeo.ie/)（Windows 下为 BROM 设备安装 WinUSB 驱动）
- MT8516 RAM-boot Fastboot 所需的 `lk.bin` 与（可选）静态编译 ARM64 `dropbearmulti`

---

## 免责声明

- 本项目仅供硬件学习、研究与个人旧设备再利用，与 MediaTek、京东、灵隆科技或任何音箱厂商无关联。
- MT8516 量产设备普遍启用安全启动（如叮咚 mini2 `SBC = True`），**严禁修改 `pgpt`、`UBOOT`、`NVRAM`、`BOOTIMG1`、`SEC_RO`、`TEE1`、`ROOTFS1`、`BMT_RSV` 等签名或关键系统分区**，否则可能导致设备永久无法启动。
- 刷机存在风险，请在充分理解每一步操作并完成黄金备份后自行承担操作风险。
