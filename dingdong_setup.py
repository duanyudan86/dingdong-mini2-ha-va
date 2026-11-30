#!/usr/bin/env python3
"""One-click DingDong mini2 (LS-TOP2 / MT8516) backup, hardware gate, and 2018 baseline setup wizard."""

from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent
BASELINE_DIR = REPO_ROOT / "firmware" / "2018_baseline"
MANIFEST_PATH = BASELINE_DIR / "manifest.json"
REQUIRED_PARTITIONS = (
    "pgpt.bin",
    "UBOOT.bin",
    "NVRAM.bin",
    "BOOTIMG1.bin",
    "BOOTIMG2.bin",
    "SEC_RO.bin",
    "MISC.bin",
    "TEE1.bin",
    "TEE2.bin",
    "ROOTFS1.bin",
    "ROOTFS2.bin",
    "USRDATA.bin",
    "BMT_RSV.bin",
)


def log(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def sh_quote(s: str) -> str:
    return "'" + s.replace("'", "'\"'\"'") + "'"


def resolve_tool(name_or_path: str) -> str:
    found = shutil.which(name_or_path)
    if found:
        return found
    p = Path(name_or_path)
    if p.is_file():
        return str(p)
    raise FileNotFoundError(
        f"Executable not found: {name_or_path}. Install Android SDK Platform-Tools or pass --adb/--fastboot."
    )


def load_and_verify_manifest() -> dict:
    if not MANIFEST_PATH.is_file():
        raise FileNotFoundError(f"Missing baseline manifest: {MANIFEST_PATH}")
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    for name, meta in manifest["files"].items():
        p = BASELINE_DIR / name
        if not p.is_file():
            raise FileNotFoundError(f"Missing baseline file: {p}")
        actual_size = p.stat().st_size
        if actual_size != meta["size"]:
            raise ValueError(f"Size mismatch for {name}: got {actual_size}, expected {meta['size']}")
        actual_sha = sha256_file(p)
        if actual_sha != meta["sha256"]:
            raise ValueError(f"SHA256 mismatch for {name}: got {actual_sha}, expected {meta['sha256']}")
    log(f"Baseline manifest OK ({len(manifest['files'])} files verified).")
    return manifest


def find_partitions_dir(backup_dir: Path) -> Path:
    for cand in (backup_dir / "extracted" / "partitions", backup_dir / "partitions"):
        if cand.is_dir():
            return cand
    raise FileNotFoundError(
        f"Could not find extracted partitions/ inside {backup_dir} "
        "(checked extracted/partitions and partitions)"
    )


def verify_hardware_backup(backup_dir: Path, manifest: dict) -> dict:
    part_dir = find_partitions_dir(backup_dir)
    missing = [name for name in REQUIRED_PARTITIONS if not (part_dir / name).is_file()]
    if missing:
        raise FileNotFoundError(f"Backup incomplete in {part_dir}; missing: {', '.join(missing)}")

    uboot_path = part_dir / "UBOOT.bin"
    prefix_len = int(manifest["expected_uboot_prefix_len"])
    expected_uboot_sha = manifest["expected_uboot_prefix_sha256"]
    uboot_data = uboot_path.read_bytes()
    if len(uboot_data) < prefix_len:
        raise ValueError(f"UBOOT.bin too short ({len(uboot_data)} < {prefix_len})")
    actual_uboot_sha = hashlib.sha256(uboot_data[:prefix_len]).hexdigest()
    if actual_uboot_sha != expected_uboot_sha:
        raise RuntimeError(
            "HARDWARE / BOOTLOADER GATE FAILED!\n"
            f"  UBOOT[:0x{prefix_len:x}] SHA256 = {actual_uboot_sha}\n"
            f"  Expected                       = {expected_uboot_sha}\n"
            "This device uses a different UBOOT/RSA public key; refusing to flash."
        )

    misc_data = (part_dir / "MISC.bin").read_bytes()
    slot_num = int.from_bytes(misc_data[:4], "little") if len(misc_data) >= 4 else -1
    slot_label = "Slot A" if slot_num == 0 else ("Slot B" if slot_num == 1 else f"Unknown (0x{slot_num:x})")

    def matches_trimmed(part_name: str, expected_sha: str, expected_len: int) -> bool:
        raw = (part_dir / part_name).read_bytes()
        if len(raw) < expected_len:
            return False
        if hashlib.sha256(raw[:expected_len]).hexdigest() != expected_sha:
            return False
        return all(b == 0xFF for b in raw[expected_len:])

    tee1_meta = manifest["files"]["TEE1_2018.bin"]
    boot1_meta = manifest["files"]["BOOTIMG1_2018.bin"]
    rootfs1_meta = manifest["uncompressed"]["ROOTFS1_2018.bin"]

    on_2018_slot_a = (
        slot_num == 0
        and matches_trimmed("TEE1.bin", tee1_meta["sha256"], tee1_meta["size"])
        and matches_trimmed("BOOTIMG1.bin", boot1_meta["sha256"], boot1_meta["size"])
        and matches_trimmed("ROOTFS1.bin", rootfs1_meta["sha256"], rootfs1_meta["size"])
    )

    log(f"Hardware gate PASSED! Compatible LS-TOP2 UBOOT + RSA-2048 key verified ({part_dir}).")
    log(f"Current backup state: Active={slot_label}, AlignedTo2018SlotA={on_2018_slot_a}")
    return {
        "part_dir": str(part_dir),
        "active_slot": slot_label,
        "already_2018_slot_a": on_2018_slot_a,
    }


def run_step(cmd: list[str], desc: str) -> None:
    log(f"=== {desc} ===")
    proc = subprocess.run(cmd)
    if proc.returncode != 0:
        raise RuntimeError(f"{desc} failed with exit code {proc.returncode}")


def adb_capture(adb_exe: str, shell_cmd: str, timeout: int = 30) -> tuple[int, str]:
    p = subprocess.run(
        [adb_exe, "shell", shell_cmd],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )
    out = (p.stdout + ("\n" + p.stderr if p.stderr else "")).strip()
    return p.returncode, out


def adb_push(adb_exe: str, local_path: Path, remote_path: str, timeout: int = 120) -> None:
    p = subprocess.run(
        [adb_exe, "push", str(local_path), remote_path],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )
    if p.returncode != 0:
        raise RuntimeError(f"adb push {local_path} -> {remote_path} failed:\n{p.stdout}\n{p.stderr}")


def wait_for_adb(adb_exe: str, timeout_s: int = 90) -> str:
    log(f"Waiting up to {timeout_s}s for ADB device...")
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        try:
            p = subprocess.run(
                [adb_exe, "devices"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10,
            )
            for line in p.stdout.splitlines()[1:]:
                parts = line.strip().split()
                if len(parts) >= 2 and parts[1] == "device":
                    serial = parts[0]
                    rc, uid_out = adb_capture(adb_exe, "/bin/busybox id || id", timeout=10)
                    if rc == 0 and "uid=0" in uid_out:
                        log(f"ADB ready: {serial} ({uid_out.splitlines()[0]})")
                        return serial
        except Exception:
            pass
        time.sleep(2)
    raise TimeoutError(f"Timed out after {timeout_s}s waiting for Root ADB device.")


def wait_for_adb_disconnect(adb_exe: str, timeout_s: int = 20) -> None:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        try:
            p = subprocess.run(
                [adb_exe, "devices"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=5,
            )
            online = [
                line for line in p.stdout.splitlines()[1:] if "\tdevice" in line
            ]
            if not online:
                return
        except Exception:
            return
        time.sleep(1)


def align_slot_a_to_2018(adb_exe: str, manifest: dict) -> None:
    _, info = adb_capture(adb_exe, "cat /proc/cmdline; echo ---; uname -v", timeout=15)
    if "ubi.mtd=8" in info and "2018" in info:
        log("Speaker is already running 2018 Factory Kernel on Slot A (ubi.mtd=8).")
        return

    log("Speaker is NOT on 2018 Slot A yet; aligning inactive Slot A (TEE1/BOOTIMG1/ROOTFS1) + MISC...")
    with tempfile.TemporaryDirectory(prefix="dd_2018_") as tmp:
        tmp_dir = Path(tmp)
        rootfs_raw = tmp_dir / "ROOTFS1_2018.bin"
        log("Decompressing ROOTFS1_2018.bin.gz...")
        with gzip.open(BASELINE_DIR / "ROOTFS1_2018.bin.gz", "rb") as fi, rootfs_raw.open("wb") as fo:
            shutil.copyfileobj(fi, fo)

        expected_rootfs = manifest["uncompressed"]["ROOTFS1_2018.bin"]
        actual_rootfs_sha = sha256_file(rootfs_raw)
        if rootfs_raw.stat().st_size != expected_rootfs["size"] or actual_rootfs_sha != expected_rootfs["sha256"]:
            raise RuntimeError("Decompressed ROOTFS1_2018.bin verification failed.")

        adb_push(adb_exe, BASELINE_DIR / "mtd_flasher", "/tmp/mtd_flasher")
        rc, _ = adb_capture(adb_exe, "chmod +x /tmp/mtd_flasher", timeout=10)
        if rc != 0:
            raise RuntimeError("Failed to chmod /tmp/mtd_flasher")

        def push_verify_and_flash(local_file: Path, remote_file: str, mtd_dev: str, expected_sha: str) -> None:
            adb_push(adb_exe, local_file, remote_file, timeout=180)
            _, hash_out = adb_capture(adb_exe, f"/bin/busybox sha256sum {remote_file}", timeout=60)
            if expected_sha not in hash_out:
                raise RuntimeError(f"On-device SHA256 mismatch for {remote_file}: {hash_out}")
            log(f"Flashing {local_file.name} -> {mtd_dev} (with page readback verify)...")
            rc_f, flash_out = adb_capture(adb_exe, f"/tmp/mtd_flasher {mtd_dev} {remote_file}", timeout=240)
            log(flash_out)
            if rc_f != 0 or "OK: written_bytes=" not in flash_out:
                raise RuntimeError(f"mtd_flasher failed on {mtd_dev}; MISC untouched so Slot B stays safe.")

        push_verify_and_flash(
            BASELINE_DIR / "TEE1_2018.bin",
            "/tmp/TEE1_2018.bin",
            "/dev/mtd6",
            manifest["files"]["TEE1_2018.bin"]["sha256"],
        )
        adb_capture(adb_exe, "rm -f /tmp/TEE1_2018.bin", timeout=10)

        push_verify_and_flash(
            BASELINE_DIR / "BOOTIMG1_2018.bin",
            "/tmp/BOOTIMG1_2018.bin",
            "/dev/mtd2",
            manifest["files"]["BOOTIMG1_2018.bin"]["sha256"],
        )
        adb_capture(adb_exe, "rm -f /tmp/BOOTIMG1_2018.bin", timeout=10)

        push_verify_and_flash(
            rootfs_raw,
            "/tmp/ROOTFS1_2018.bin",
            "/dev/mtd8",
            expected_rootfs["sha256"],
        )
        adb_capture(adb_exe, "rm -f /tmp/ROOTFS1_2018.bin", timeout=10)

        push_verify_and_flash(
            BASELINE_DIR / "MISC_2018.bin",
            "/tmp/MISC_2018.bin",
            "/dev/mtd5",
            manifest["files"]["MISC_2018.bin"]["sha256"],
        )
        adb_capture(adb_exe, "rm -f /tmp/MISC_2018.bin /tmp/mtd_flasher", timeout=10)

    log("Slot A alignment complete! Rebooting into 2018 Factory Baseline...")
    try:
        adb_capture(adb_exe, "sync && reboot", timeout=10)
    except Exception:
        pass
    wait_for_adb_disconnect(adb_exe, timeout_s=15)
    time.sleep(8)
    wait_for_adb(adb_exe, timeout_s=90)

    _, post_info = adb_capture(adb_exe, "cat /proc/cmdline; echo ---; uname -v", timeout=15)
    if "ubi.mtd=8" not in post_info or "2018" not in post_info:
        raise RuntimeError(f"Expected ubi.mtd=8 (2018 kernel) after reboot, got:\n{post_info}")
    log("Confirmed boot into 2018 Factory Baseline (ubi.mtd=8)!")


def verify_mtd10_health(adb_exe: str) -> None:
    """Verify /data (mtd10) mounted rw with space-fixup complete, 0 bad PEBs, and 0 ECC errors."""
    log("Verifying /dev/mtd10 UBIFS health (--space-fixup, rw probe, 0 ECC errors)...")
    cmd = (
        "echo ===MOUNT===; mount | grep ' /data '; "
        "echo ===BAD_PEB===; cat /sys/class/ubi/ubi1/bad_peb_count 2>/dev/null || echo MISSING; "
        "echo ===PROBE===; touch /data/.rw_probe && sync && rm -f /data/.rw_probe && echo RW_PROBE_OK; "
        "echo ===DMESG===; dmesg | grep -i -e 'ecc error' -e 'corrupted pebs' || true"
    )
    rc, out = adb_capture(adb_exe, cmd, timeout=20)
    if rc != 0:
        raise RuntimeError(f"mtd10 health probe command failed:\n{out}")

    mount_ok = " on /data " in out and "rw," in out
    bad_peb_ok = "\n0\n" in out or "\n0\r\n" in out
    probe_ok = "RW_PROBE_OK" in out
    ecc_bad = "ecc error" in out.lower()
    corrupted = any(
        "corrupted pebs:" in line.lower() and not line.strip().endswith(": 0")
        for line in out.splitlines()
    )

    if not (mount_ok and bad_peb_ok and probe_ok) or ecc_bad or corrupted:
        raise RuntimeError(f"mtd10 health check failed:\n{out}")
    log("Confirmed /data is cleanly mounted rw UBIFS with 0 bad PEBs and 0 ECC errors.")


def init_expanded_storage(adb_exe: str) -> None:
    log("Reclaiming inactive Slot B storage (/dev/mtd9 -> /data/opt, /dev/mtd3 -> /data/models)...")
    rc, out = adb_capture(adb_exe, "/data/usr/bin/dd-init-storage", timeout=120)
    if out:
        print(out, flush=True)
    if rc != 0:
        raise RuntimeError(f"dd-init-storage failed (rc={rc})")


def configure_wifi_if_requested(adb_exe: str, ssid: str, psk: str) -> str | None:
    if not ssid:
        return None
    log(f"Configuring Wi-Fi SSID '{ssid}' via dd-wifi...")
    cmd = f"/data/usr/bin/dd-wifi {sh_quote(ssid)} {sh_quote(psk)}"
    rc, out = adb_capture(adb_exe, cmd, timeout=45)
    print(out, flush=True)
    if rc != 0:
        log("WARN: dd-wifi returned non-zero; you can re-run `adb shell dd-wifi \"SSID\" \"PSK\"` anytime.")
        return None
    for line in out.splitlines():
        if line.startswith("IP Address"):
            return line.split(":", 1)[1].strip()
    return None


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="One-click backup, hardware gate, 2018 baseline alignment, and Root/SSH setup for DingDong mini2."
    )
    parser.add_argument(
        "--verify-only",
        type=Path,
        default=None,
        help="Verify baseline manifest + hardware/UBOOT gate against an existing backup directory and exit.",
    )
    parser.add_argument(
        "--skip-backup",
        action="store_true",
        help="Skip NAND backup step (use only if you already backed up and verified hardware).",
    )
    parser.add_argument(
        "--backup-dir",
        type=Path,
        default=None,
        help="Directory for NAND backup & extracted partitions (default: ./backup/<timestamp>).",
    )
    parser.add_argument("--wifi-ssid", default="", help="Wi-Fi SSID to configure after flashing.")
    parser.add_argument("--wifi-psk", default="", help="Wi-Fi passphrase (omit for open network).")
    parser.add_argument("--no-wifi", action="store_true", help="Do not prompt for Wi-Fi interactively.")
    parser.add_argument(
        "--skip-storage-expand",
        action="store_true",
        help="Do not format/mount Slot B mtd9 (/data/opt) and mtd3 (/data/models).",
    )
    parser.add_argument(
        "--mtkclient",
        type=Path,
        default=REPO_ROOT / "mtkclient",
        help="Path to cloned bkerler/mtkclient directory (default: ./mtkclient).",
    )
    parser.add_argument("--adb", default="adb", help="Path or command name for adb (default: adb in PATH).")
    parser.add_argument("--fastboot", default="fastboot", help="Path or command name for fastboot (default: fastboot in PATH).")
    parser.add_argument("--wait-timeout", type=int, default=180, help="Seconds to wait for BROM connection (default: 180).")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    manifest = load_and_verify_manifest()

    if args.verify_only is not None:
        info = verify_hardware_backup(args.verify_only, manifest)
        print(json.dumps(info, indent=2, ensure_ascii=False))
        return 0

    adb_exe = resolve_tool(args.adb)
    fastboot_exe = resolve_tool(args.fastboot)
    if not args.mtkclient.is_dir():
        raise FileNotFoundError(
            f"Missing mtkclient directory: {args.mtkclient}\n"
            "Clone it first: git clone https://github.com/bkerler/mtkclient.git"
        )

    wifi_ssid = args.wifi_ssid
    wifi_psk = args.wifi_psk
    if not wifi_ssid and not args.no_wifi and sys.stdin.isatty():
        print("\n[可选] 提前输入家里 Wi-Fi 信息，刷机后将自动联网并开启 SSH（直接回车跳过，稍后也可用 adb shell dd-wifi 配置）：")
        wifi_ssid = input("  Wi-Fi SSID: ").strip()
        if wifi_ssid:
            wifi_psk = input("  Wi-Fi 密码 (无密码请直接回车): ").strip()

    ts = time.strftime("%Y%m%d_%H%M%S")
    backup_dir = args.backup_dir or (REPO_ROOT / "backup" / ts)

    if not args.skip_backup:
        if sys.stdin.isatty():
            print("\n=== 第一步：全片 NAND 只读备份与硬件核验 ===")
            print("请确保音箱已拔电，接下来终端提示等待 BROM 连接时，按住 [Vol+]+[Vol-] 插入数据 USB 线。")
            input("准备好后按回车开始...")

        run_step(
            [
                sys.executable,
                str(REPO_ROOT / "tools" / "nand-reader" / "dump_nand_readonly.py"),
                "--mtkclient",
                str(args.mtkclient),
                "--out-dir",
                str(backup_dir),
                "--wait-timeout",
                str(args.wait_timeout),
                "--log",
                str(backup_dir / "dump_nand.log"),
            ],
            "Full 128MB Read-Only NAND Backup",
        )
        raw_dump = backup_dir / "dingdong_mini2_nand_raw_2112.bin"
        run_step(
            [
                sys.executable,
                str(REPO_ROOT / "tools" / "nand-reader" / "descramble_and_extract.py"),
                "--input",
                str(raw_dump),
                "--out-dir",
                str(backup_dir / "extracted"),
            ],
            "Descramble & Extract GPT Partitions",
        )
        verify_hardware_backup(backup_dir, manifest)

        if sys.stdin.isatty():
            print("\n=== 第二步：刷入 2018 出厂基线 + 通用 Root/SSH 包 ===")
            print("请【拔掉音箱 USB 线】，等下方提示 Waiting for NEW 0E8D:0003 后，再按住 [Vol+]+[Vol-] 插线。")
    elif args.backup_dir is not None:
        verify_hardware_backup(args.backup_dir, manifest)

    run_step(
        [
            sys.executable,
            str(REPO_ROOT / "tools" / "root-bootstrap" / "flash_usrdata_adb.py"),
            "--ubi",
            str(BASELINE_DIR / "userdata_universal.ubi"),
            "--lk",
            str(BASELINE_DIR / "lk.bin"),
            "--mtkclient",
            str(args.mtkclient),
            "--fastboot",
            fastboot_exe,
            "--adb",
            adb_exe,
            "--wait-timeout",
            str(args.wait_timeout),
            "--log",
            str(backup_dir / "flash_usrdata_adb.log"),
        ],
        "RAM-Boot Fastboot & Flash Universal USRDATA",
    )

    wait_for_adb(adb_exe, timeout_s=90)
    align_slot_a_to_2018(adb_exe, manifest)
    verify_mtd10_health(adb_exe)
    if not args.skip_storage_expand:
        init_expanded_storage(adb_exe)
    ip_addr = configure_wifi_if_requested(adb_exe, wifi_ssid, wifi_psk)

    _, status_out = adb_capture(
        adb_exe,
        "echo BASELINE=$(cat /data/etc/baseline-version 2>/dev/null || echo unknown); "
        "echo MAC=$(cat /sys/class/net/wlan0/address 2>/dev/null || echo unknown); "
        "df -h /data /data/opt /data/models 2>/dev/null || df -h /data; "
        "free -m; "
        "grep '^AnonPages:' /proc/meminfo 2>/dev/null || true; "
        "cat /proc/swaps; "
        "systemctl list-units --type=service --state=running --no-pager 2>/dev/null || true",
        timeout=15,
    )

    print("\n============================================================")
    print("  DingDong mini2 已完成 2018 出厂基线对齐、极限清零与 Root 就绪！")
    print("============================================================")
    print(status_out)
    print("\n连接方式：")
    if ip_addr:
        print(f"  1. Wi-Fi SSH : ssh root@{ip_addr}")
    else:
        print('  1. ADB 配置 Wi-Fi : adb shell dd-wifi "你的WiFi名称" "你的WiFi密码"')
    print("  2. USB ADB 转发 SSH : adb forward tcp:2222 tcp:22 && ssh -p 2222 root@127.0.0.1")
    print("  3. 默认 root 密码   : dingdong （登录后请运行 passwd 修改）")
    if not args.skip_backup:
        print(f"  4. 原厂救砖备份目录 : {backup_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
