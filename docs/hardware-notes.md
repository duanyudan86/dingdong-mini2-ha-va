# 京东叮咚 mini2（LS-TOP2 / MT8516）硬件与分区笔记

## 1. 硬件与系统规格

| 项目 | 实测规格 |
| :--- | :--- |
| **设备型号** | 京东叮咚 mini2（`LS-TOP2`，硬件平台 `aud8516p1v2-consys-slc-128`） |
| **主控 SoC** | MediaTek **MT8516**（四核 ARM Cortex-A35，64 位 `aarch64`，BROM `hwcode=0x8167`） |
| **运行内存** | 256 MB DDR3L（Linux 可用约 `241 MB`，停用云端服务后空闲约 **`207 MB`**） |
| **闪存颗粒** | Toshiba **TC58BVG0S3HTA00** 128 MB SLC NAND（JEDEC ID: `98 F1 80 15 F2 16 08 00`） |
| **NAND 几何参数** | 页大小 `2048 + 64 B`、块大小 `128 KiB`、共 `1,024` 块 / `65,536` 页、12-bit/1024B ECC、PRBS-15 加扰 |
| **操作系统** | Yocto Linux（`Linux 4.4.22 #1 SMP PREEMPT aarch64`，`glibc 2.24`，`systemd 229`，`BusyBox 1.24.1`） |
| **安全启动** | **`SBC = True`**（BootROM 校验 `UBOOT` → `TEE1` / `BOOTIMG1` 签名） |
| **拾音阵列** | 双颗 X-Powers **AC108**（I2C `0-0035` / `0-003b`）→ ALSA `hw:0,1` (`TDM_Capture`)，**8 通道 TDM（6 麦环形阵列 + 2 路扬声器硬件参考回采 Ref）** |
| **音频播放** | TI **TLV320AIC**（I2C `2-0018`）→ ALSA `hw:0,0` (`DL1_Playback`) |
| **无线连接** | MT8516 片上 CONSYS 2.4G Wi-Fi（`wlan0`）+ 蓝牙（`6620_launcher` / `btservice`） |
| **灯环与按键** | LED 灯环：`1-003f` (`linglong,ledarrys`)、`0-002c` (`lp8557-led`)；按键：`event0` (`mtk-kpd`)、`event1` (`gpio-keys`) |
| **离线鉴权芯片** | `/dev/i2c-2` 板载硬件认证芯片 |

---

## 2. 128 MB SLC NAND 分区表与安全边界

> **重要警告**：叮咚 mini2 的 `BOOTIMG1` 大小为 `5.75 MiB`，与公版 iFLYOS（`7 MiB`）不同。**切勿直接套用公版 scatter 文件刷写启动分区**！

| MTD 设备 | 分区名 | 起始偏移 | 大小 | 内核读写标志 | 安全约束 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| — | `pgpt` | `0x0000000` | `768 KiB` | — | GPT 分区表（**禁止修改**） |
| `mtd0` | `UBOOT` | `0x00C0000` | `512 KiB` | 只读 | Little Kernel（**已签名，禁止修改**） |
| `mtd1` | `NVRAM` | `0x0140000` | `1 MiB` | — | 射频 / MAC / 出厂校准参数（**禁止修改**） |
| `mtd2` | `BOOTIMG1` | `0x0240000` | `5.75 MiB` | 只读 | Linux 内核 + DTB（**已签名，禁止修改**） |
| `mtd3` | `BOOTIMG2` | `0x0800000` | `5.75 MiB` | 可写 | B 槽备份（出厂为空） |
| `mtd4` | `SEC_RO` | `0x0DC0000` | `512 KiB` | 只读 | 安全只读区（**禁止修改**） |
| `mtd5` | `MISC` | `0x0E40000` | `512 KiB` | 可写 | 启动控制标志 |
| `mtd6` | `TEE1` | `0x0EC0000` | `1.5 MiB` | 只读 | TrustZone / TEE（**已签名，禁止修改**） |
| `mtd7` | `TEE2` | `0x1040000` | `1.5 MiB` | 可写 | TEE B 槽备份 |
| `mtd8` | `ROOTFS1` | `0x11C0000` | `45 MiB` | 只读 | 活跃根文件系统 `/`（UBI `ubi0`，**建议保持原厂未动**） |
| `mtd9` | `ROOTFS2` | `0x3EC0000` | `45 MiB` | 可写 | B 槽根文件系统（出厂为空，可作扩展空间） |
| `mtd10` | `USRDATA` | `0x6BC0000` | `19.125 MiB` | **可写** | 用户数据区 `/data` & `/var`（UBI `ubi1`，卷名 `useradata`，153 PEBs / 129 LEBs，**本项目持久化改造区域**） |
| — | `BMT_RSV` | `0x7EE0000` | `1.125 MiB` | — | NAND 坏块管理保留池（**禁止修改**） |

---

## 3. UBI / UBIFS 几何参数（`USRDATA / mtd10`）

自行构建 `USRDATA` 镜像时，请严格使用与原厂一致的参数：

- `mkfs.ubifs`：`-m 2048 -e 126976 -c 129 -F`
- `ubinize`：`-m 2048 -p 128KiB -s 2048 -O 2048`
- 卷配置：`vol_id=0`、`vol_size=16379904`、`vol_type=dynamic`、`vol_name=useradata`、`vol_flags=autoresize`
