# dingdong-mini2-ha-va

京东叮咚 mini2 一键刷机与资源释放工具。

将原厂停服系统重置为纯净 2018 出厂基线，开启 Root ADB 与 Dropbear SSH，释放闲置内存与闪存空间，零业务残留。

- 适用设备：京东叮咚 mini2，型号 `LS-TOP2`，芯片 `MT8516`，东芝 128 MB SLC NAND
- 运行环境：Windows 原生运行，无需 WSL2

## 路线图

- [x] **Phase 1**：128 MB 只读备份、硬件门禁校验、2018 基线对齐、纯净 Root/SSH 与资源释放
- [ ] **Phase 2**：6 麦阵列与 2 路回采声学校准
- [ ] **Phase 3**：Home Assistant 本地语音卫星与音乐播放

## 准备条件

1. 准备一根支持数据传输的 Micro-USB 数据线，原装充电线不支持数据传输。
2. 安装 Python 3、Android Platform-Tools，并将 `adb`、`fastboot` 加入系统 `PATH`。
3. 克隆 [mtkclient](https://github.com/bkerler/mtkclient)，首次使用按 [驱动与 BROM 配置](docs/01-brom-and-backup.md) 用 Zadig 安装 `WinUSB` 驱动。

## 刷机步骤

每次进入 BROM 均遵循同一顺序：先运行脚本等待，再按住机身 `Vol+` 与 `Vol-` 插入数据线，保持 3 秒后松手。

1. 双击根目录 [`start.bat`](start.bat)，或在终端运行 `python dingdong_setup.py`。
2. 脚本提示等待连接时，按住 `Vol+` + `Vol-` 接入音箱，自动完成 128 MB 只读备份、解扰拆区与硬件门禁校验。
3. 备份完成后按提示拔掉数据线，等待 2 秒，再次按住 `Vol+` + `Vol-` 接入音箱。
4. 脚本自动刷入通用提权镜像、对齐 2018 Slot A 基线、校验闪存健康并回收 Slot B 空间。
5. 刷机完成后配置 Wi-Fi 并登录 SSH，默认密码为 `dingdong`，首次登录后用 `passwd` 修改。

```powershell
adb shell dd-wifi "你的WiFi名称" "你的WiFi密码"
ssh root@<音箱IP>
```

进阶参数、USB 转发 SSH 与救砖流程见 [使用与救砖指南](docs/02-root-adb-ssh.md)。

## 释放后的设备资源

| 项目 | 容量 / 规格 | 说明 |
| :--- | :--- | :--- |
| 物理可用内存 | ~205–210 MiB | 停用原厂云端、语音主程序、日志上传与冗余 syslog |
| ZRAM 交换区 | 96 MiB | `/dev/zram0`，4 路 `lzo` 压缩，零闪存写入磨损 |
| `/data` | ~13 MiB | 对应 `mtd10`，开启 `noatime,compr=zlib`，保留原厂 MAC |
| `/data/opt` | ~36 MiB 可用 | 回收闲置 Slot B `mtd9`，自动跳过坏块，开启 zlib 压缩 |
| `/data/models` | ~2.5 MiB 可用 | 回收闲置 Slot B `mtd3`，开启 zlib 压缩 |

## 目录结构

```text
dingdong-mini2-ha-va/
├── start.bat                   # Windows 一键入口
├── dingdong_setup.py           # 备份、校验、刷机与资源释放主程序
├── firmware/2018_baseline/     # 2018 官方基线、通用提权镜像与校验清单
├── docs/
│   ├── 01-brom-and-backup.md   # BROM 与 WinUSB 驱动配置
│   ├── 02-root-adb-ssh.md      # 进阶用法、镜像构建与救砖
│   └── hardware-notes.md       # 硬件规格与安全边界
└── tools/
    ├── nand-reader/            # 只读 NAND 备份与解扰工具
    └── root-bootstrap/         # 通用镜像构建、Fastboot 引导与刷写工具
```

## 依赖与声明

- 外部工具：[mtkclient](https://github.com/bkerler/mtkclient)、[Android Platform-Tools](https://developer.android.com/tools/releases/platform-tools)、[Zadig](https://zadig.akeo.ie/)。
- 本项目仅供个人学习与旧硬件再利用。严禁修改 `pgpt`、`UBOOT`、`NVRAM`、`SEC_RO`、`BMT_RSV` 或刷入未签名内核与系统分区，操作前请妥善保存生成的全量备份。
