# 第一步：环境准备与 BROM WinUSB 驱动安装（仅首次需要）

> **两项前提**：自备支持数据传输的 Micro-USB 数据线（原装线仅供电）；每次进 BROM 前**先开脚本等待，再按住 `Vol+` + `Vol-` 插线**（进入 BROM 后音箱无灯亮属于正常现象）。

## 1. 准备基础工具

```powershell
git clone https://github.com/bkerler/mtkclient.git
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r mtkclient\requirements.txt
```

下载 [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools) 并将 `adb`、`fastboot` 加入系统 `PATH`（或运行向导时用 `--adb` / `--fastboot` 指定）。

## 2. 使用 `wait_brom.py` + Zadig 安装 WinUSB 驱动

由于 BROM 握手窗口仅约 1~2 秒，直接插线往往来不及在 Zadig 中点击替换。请按以下顺序一次搞定：

1. 音箱断电，先运行握手锁定脚本：
   ```powershell
   python tools\nand-reader\wait_brom.py
   ```
2. 看到监听提示后，按住 `Vol+` + `Vol-` 插入数据 USB 线；终端打印 `BROM 握手成功并已关闭看门狗` 后松手（设备会稳定停留在 `VID_0E8D&PID_0003`）。
3. 打开 [Zadig](https://zadig.akeo.ie/) → 勾选 `Options -> List All Devices` → 选中 **`VID_0E8D&PID_0003`**（`MediaTek USB Port` / `USB 串行设备`）→ 替换为 **`WinUSB`**。
4. 安装完成后拔掉 USB 线断电；重新运行 `python tools\nand-reader\wait_brom.py` 再按组合键插线，看到 **`WinUSB 驱动就绪`** 后拔线，即可直接运行一键向导 [`dingdong_setup.py`](../dingdong_setup.py)。

## 3. 单独手动备份与解包（可选）

只读备份支持东芝 `98 F1` 和三星 `EC F1 00 95 42 C6` 的 128 MiB SLC NAND。芯片 ID 会记录到备份日志中。

一键向导会自动完成以下两步；如需单独运行：

```powershell
python tools\nand-reader\dump_nand_readonly.py --out-dir backup
python tools\nand-reader\descramble_and_extract.py --input backup\dingdong_mini2_nand_raw_2112.bin --out-dir backup\extracted
```

完成后会在 `backup\extracted\partitions\` 生成全部 13 个 GPT 分区镜像并打印活跃槽位。下一步请看 [使用与救砖指南](02-root-adb-ssh.md)。
