# 第一步：进入 BROM 模式与 128 MB NAND 只读全量备份

在做任何固件修改之前，**强烈建议先使用纯只读方式备份整颗 128 MB SLC NAND**。  
本仓库提供的 `tools/nand-reader/` 是一个在 MT8516 片上 SRAM 中运行的极简 AArch64 只读读取器，源码中**不包含任何擦除或编程指令**，通过 BootROM 内存加载运行，不会改动闪存中的任何 1 个字节。

---

## 1. 准备工作

### 1.1 克隆 `mtkclient`（作为 BootROM USB 通信库）

在仓库根目录下拉取上游 [bkerler/mtkclient](https://github.com/bkerler/mtkclient) 并安装 Python 依赖（推荐 Python 3.10+ 虚拟环境）：

```powershell
git clone https://github.com/bkerler/mtkclient.git
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r mtkclient\requirements.txt
```

> 注：本流程已在 `bkerler/mtkclient` commit `a1e1b4d8c68ea6d711e789678f98a256ce848eab` 上验证通过，无需对 `mtkclient` 做任何源码修改。

### 1.2 安装 Windows USB 驱动（Zadig）

1. 从官网下载 [Zadig](https://zadig.akeo.ie/)。
2. 按下文第 2 节方式让音箱进入 BROM 模式并连接电脑。
3. 打开 Zadig，勾选 `Options -> List All Devices`，选中 `MediaTek USB Port`（硬件 ID 为 `VID_0E8D&PID_0003`）。
4. 将驱动替换为 **`WinUSB`**（`mtkclient` 的 `pyusb` 需要 WinUSB 驱动才能正常握手）。

---

## 2. 进入 MT8516 BROM 模式

1. **断开**叮咚 mini2 的电源线与 USB 线。
2. **同时按住**音箱顶部的 **`Vol+`（音量加）** 和 **`Vol-`（音量减）** 两个按键不松手。
3. 保持按住状态，使用**自备的支持数据传输的 Micro-USB 数据线**将音箱连接到电脑（音箱通过 USB 上电即可；注意**原装自带的 Micro-USB 线仅供电、不支持数据传输**）。
4. **成功进入 BROM 状态时，音箱不会有任何灯光亮起**（属于正常现象）；此时在 Windows 设备管理器中应能看到硬件 ID 为 **`VID_0E8D&PID_0003`** 的设备，随后松开按键。

> 如果设备停留几秒后自动退出 BROM，请先运行脚本等待连接，再按住 `Vol+` + `Vol-` 插入 USB 线。

---

## 3. 执行 128 MB 全量只读备份

在仓库根目录运行：

```powershell
python tools\nand-reader\dump_nand_readonly.py --out-dir backup
```

常用可选参数：

| 参数 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `--mtkclient` | `./mtkclient` | `mtkclient` 仓库路径 |
| `--payload` | `tools/nand-reader/prebuilt/mt8516_nand_reader.bin` | 只读 SRAM 读取器镜像路径 |
| `--out-dir` | `./backup` | 备份输出目录 |
| `--log` | `./dump_nand.log` | 日志输出路径 |

### 正常执行流程说明

脚本会自动完成以下检查与备份：

1. 等待检测到 `VID_0E8D&PID_0003` BROM 设备并完成握手；
2. 将 `mt8516_nand_reader.bin`（5,606 B）上传至 SRAM `0x201000` 并以 AArch64 跳转执行；
3. 校验 `MT8516OK` 启动握手与 `PING` 双向通信；
4. 初始化 NFI 控制器并读取 NAND JEDEC ID，确认是 Toshiba 128 MB SLC NAND（`98 F1 ...`，`TC58BVG0S3HTA00`）；
5. 连续两次读取 Page 0 确认确定性一致；
6. 以每页 `2048 + 64 = 2112 B` 逐批读取全部 `65,536` 页，**每一页均进行片上 CRC32 + 主机端 CRC32 双重校验**；
7. 完成后自动对 `0`、`1024`、`32768`、`65535` 四个分散页进行二次独立复读比对。

---

## 4. 验证备份完整性

备份完成后，`backup/` 目录下会生成三个文件：

| 文件 | 预期字节大小 | 说明 |
| :--- | :--- | :--- |
| `dingdong_mini2_nand_raw_2112.bin` | `138,412,032 B` | 完整原始页备份（含 64 B OOB/ECC，65,536 × 2,112 B） |
| `dingdong_mini2_nand_data_2048.bin` | `134,217,728 B` | 128 MiB 主数据区备份（65,536 × 2,048 B） |
| `checksums.sha256` | — | 以上两个文件的 SHA-256 校验和 |

确认日志末尾出现 `Spot-check ... MATCH OK!` 和 `ALL DONE! Safe to unplug speaker.`，并将 `backup/` 目录妥善异地保存（建议设为只读归档，切勿覆盖）。

完成备份后，可继续阅读 [开启持久化 ADB Shell、Root 权限与 Dropbear SSH](02-root-adb-ssh.md)。
