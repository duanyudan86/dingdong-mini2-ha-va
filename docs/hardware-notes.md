# 硬件规格与分区边界（`LS-TOP2` / MT8516）

## 1. 核心硬件参数

| 项目 | 实测规格 |
| :--- | :--- |
| **型号 / SoC** | 京东叮咚 mini2（`LS-TOP2`），MediaTek **MT8516**（4×Cortex-A35 `aarch64`，BROM `hwcode=0x8167`） |
| **内存** | 256 MB DDR3L（Linux 可用 `241.8 MiB`，清理云端与 `appmainprog` 后空闲 **`~205–210 MiB`** + **96 MiB ZRAM**） |
| **闪存** | 128 MiB SLC NAND，实测有东芝 **TC58BVG0S3HTA00**（`98 F1 80 15 …`，12-bit/1024 B ECC）和三星（`EC F1 00 95 42 C6 …`）。两种颗粒均使用 `2048+64 B` 页和 `128 KiB` 擦除块，原始备份可用 PRBS-15 解扰。 |
| **音频链路** | 2×X-Powers **AC108** → ALSA `hw:0,1`（**8 通道 TDM：6 麦阵列 + 2 路扬声器硬件回采 Ref**）；TI **TLV320AIC** DAC → `hw:0,0` |
| **无线 / 外设** | MT8516 CONSYS Wi-Fi (`wlan0`) + 蓝牙（`6620_launcher` / `btservice`）；灯环 `1-003f` / `0-002c`；按键 `event0`/`event1` |

东芝（`98 F1`）与三星（`EC F1 00 95 42 C6`）颗粒均已验证只读备份、分区解包与 2018 基线读写刷机。

## 2. 安全启动链与 128 MB 分区规划

- **安全边界**：BootROM 熔断 `SBC = True`，`UBOOT` 验证 `TEE`/`BOOTIMG` 的 RSA-2048 FIT 签名，内核验证 `ROOTFS` 尾部 `UBIC` RSA 校验块。**严禁刷入未官方签名的 `UBOOT`、`TEE`、`BOOTIMG` 或自改 `ROOTFS`，也不得修改 `pgpt`、`NVRAM`、`SEC_RO`、`BMT_RSV`。**
- **2018 出厂基线统一**：已验证的东芝与三星版本在不同年份固件中共享同一 RSA-2048 公钥（`UBOOT[:0x2e1fc]` 一致），可对齐至官方签名的 2018 `Slot A`（开机通过 `/data/usr/bin/android-gadget-setup` 离线自启，不依赖 Wi-Fi/云端）。

| MTD 设备 | 分区名 | 偏移 | 大小 | 刷机后用途 |
| :--- | :--- | :--- | ---: | :--- |
| — | `pgpt` | `0x0000000` | `768 KiB` | GPT 分区表（`EFI PART @ 0x40800`，**只读保护**） |
| `mtd0` | `UBOOT` | `0x00C0000` | `512 KiB` | 签名 Little Kernel（**只读保护**） |
| `mtd1` | `NVRAM` | `0x0140000` | `1 MiB` | 原厂 MAC / 射频校准（**只读保护**） |
| `mtd2` | `BOOTIMG1` | `0x0240000` | `5.75 MiB` | 对齐为 2018 官方签名内核 + DTB（Slot A） |
| `mtd3` | `BOOTIMG2` | `0x0800000` | `5.75 MiB` | **回收为 `ubi3:models` → `/data/models`**（`noatime,compr=zlib`） |
| `mtd4` | `SEC_RO` | `0x0DC0000` | `512 KiB` | 安全只读区（**只读保护**） |
| `mtd5` | `MISC` | `0x0E40000` | `512 KiB` | A/B 引导槽位标志（固定指向 Slot A） |
| `mtd6` | `TEE1` | `0x0EC0000` | `1.5 MiB` | 对齐为 2018 官方签名 TrustZone（Slot A） |
| `mtd7` | `TEE2` | `0x1040000` | `1.5 MiB` | 闲置 B 槽 TEE（未动） |
| `mtd8` | `ROOTFS1` | `0x11C0000` | `45 MiB` | 对齐为 2018 官方签名只读根文件系统（Slot A） |
| `mtd9` | `ROOTFS2` | `0x3EC0000` | `45 MiB` | **回收为 `ubi2:opt` → `/data/opt`**（`noatime,compr=zlib`） |
| `mtd10` | `USRDATA` | `0x6BC0000` | `19.125 MiB` | **通用纯净 `ubi1:useradata` → `/data`**（`noatime,compr=zlib`） |
| — | `BMT_RSV` | `0x7EE0000` | `1.125 MiB` | NAND 坏块保留池（**只读保护**） |

## 3. UBIFS 几何参数（`USRDATA / mtd10`）

- `mkfs.ubifs -m 2048 -e 126976 -c 129 -F`
- `ubinize -m 2048 -p 128KiB -s 2048 -O 2048`（`vol_id=0`，`vol_size=16379904`，`vol_name=useradata`，`vol_flags=autoresize`）
