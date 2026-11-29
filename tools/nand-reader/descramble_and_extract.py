#!/usr/bin/env python3
"""
Descramble MT8516 2K-page SLC NAND raw dump (PRBS-15) and slice GPT partitions.

Reads the 138,412,032-byte raw dump (65,536 pages * 2,112 bytes) produced by
dump_nand_readonly.py, removes the MT8516 NFI PRBS-15 scrambler on each
non-empty page (2 sectors of 1,056 bytes -> 1,024 + 1,024 data bytes), writes
the clean 128 MiB image, parses GPT at LBA 1 to slice partition images, reports
UBI headers, and detects the active A/B slot from MISC.
"""

import argparse
import hashlib
import struct
import sys
from pathlib import Path

PAGE_DATA_SIZE = 2048
PAGE_OOB_SIZE = 64
PAGE_RAW_SIZE = PAGE_DATA_SIZE + PAGE_OOB_SIZE  # 2112
SECTOR_DATA_SIZE = 1024
SECTOR_RAW_SIZE = 1056
PAGES_PER_BLOCK = 64
EXPECTED_RAW_SIZE = 65536 * PAGE_RAW_SIZE  # 138,412,032 bytes

# 15-byte initial state for x^120 + x^8 + 1 byte-parallel Fibonacci LFSR
LFSR_SEED = bytes([
    0xCF, 0x7E, 0xD4, 0x20, 0x5F, 0x58, 0x38, 0x3A,
    0x92, 0x93, 0x2D, 0xAD, 0xDD, 0xBD, 0x99,
])

# Per-page-in-block PRBS-15 byte offsets for MT8516/MT8167 NFI
LFSR_OFFSETS = (
    0,      5693, 28321, 29030,  1711, 28882, 14856, 17359,
    29737, 14491, 23235,  3360, 27462,  6838,  5487, 28646,
    18160,  9441, 15475, 23624, 14445,  1675, 23915,  2149,
    3519,  31403, 20014,  2519, 29862, 23465, 32357, 23505,
    19582, 30006, 16819, 27825, 22778,  8483, 23298,  7454,
    2617,   5488,  6929,  1474,  2840, 29204,  6948, 21183,
    8533,  20129, 23094, 31319, 29802, 32271, 22599, 26911,
    7750,  16472, 29901, 29367, 30245, 16631, 23635,  3500,
)


def build_sector_masks() -> list[int]:
    """Precompute 64 little-endian integer XOR masks (each 1,056 bytes wide)."""
    state = bytearray(LFSR_SEED)
    tail = 0
    cycle_len = 32767
    seq = bytearray(cycle_len + SECTOR_RAW_SIZE)
    for i in range(len(seq)):
        out = state[tail]
        front = tail
        tail = (tail + 1) % 15
        state[front] = out ^ state[tail]
        seq[i] = out

    masks: list[int] = []
    for offs in LFSR_OFFSETS:
        chunk = bytes(seq[offs : offs + SECTOR_RAW_SIZE])
        masks.append(int.from_bytes(chunk, "little"))
    return masks


def descramble_image(input_path: Path, output_path: Path, allow_partial: bool) -> tuple[int, int, str]:
    """Descramble raw NAND dump into output_path and return (total_bytes, pages, sha256)."""
    raw_size = input_path.stat().st_size
    if raw_size != EXPECTED_RAW_SIZE and not allow_partial:
        raise ValueError(
            f"Unexpected raw dump size: {raw_size} bytes "
            f"(expected {EXPECTED_RAW_SIZE} bytes; pass --allow-partial to override)"
        )
    if raw_size < PAGE_RAW_SIZE:
        raise ValueError(f"Input file too small: {raw_size} bytes")

    masks = build_sector_masks()
    empty_raw_page = b"\xff" * PAGE_RAW_SIZE
    empty_data_page = b"\xff" * PAGE_DATA_SIZE

    sha = hashlib.sha256()
    num_pages = raw_size // PAGE_RAW_SIZE
    total_written = 0
    erased_pages = 0

    output_path.parent.mkdir(parents=True, exist_ok=True)
    with input_path.open("rb") as fi, output_path.open("wb") as fo:
        for p in range(num_pages):
            raw_page = fi.read(PAGE_RAW_SIZE)
            if len(raw_page) < PAGE_RAW_SIZE:
                break
            if raw_page == empty_raw_page:
                out_page = empty_data_page
                erased_pages += 1
            else:
                mask = masks[p % PAGES_PER_BLOCK]
                sec0 = int.from_bytes(raw_page[0:SECTOR_RAW_SIZE], "little") ^ mask
                sec1 = int.from_bytes(raw_page[SECTOR_RAW_SIZE:PAGE_RAW_SIZE], "little") ^ mask
                dec0 = sec0.to_bytes(SECTOR_RAW_SIZE, "little")
                dec1 = sec1.to_bytes(SECTOR_RAW_SIZE, "little")
                out_page = dec0[:SECTOR_DATA_SIZE] + dec1[:SECTOR_DATA_SIZE]
            fo.write(out_page)
            sha.update(out_page)
            total_written += len(out_page)

    print(
        f"Descrambled {num_pages} pages ({erased_pages} empty all-0xFF pages skipped) "
        f"-> {output_path} ({total_written:,} bytes)"
    )
    print(f"SHA256: {sha.hexdigest()}")
    return total_written, num_pages, sha.hexdigest()


def count_ubi_pebs(data: bytes) -> int:
    """Count 128 KiB aligned PEBs starting with UBI# magic."""
    peb_size = 0x20000
    count = 0
    for off in range(0, len(data), peb_size):
        if data[off : off + 4] == b"UBI#":
            count += 1
    return count


def detect_active_slot(misc_bytes: bytes) -> str:
    """Detect A/B slot from MISC partition header."""
    if len(misc_bytes) < 16:
        return "UNKNOWN (MISC too small)"
    head16 = misc_bytes[:16]
    val0 = struct.unpack_from("<I", head16, 0)[0]
    hex_str = " ".join(f"{b:02x}" for b in head16)
    if val0 == 1:
        return f"Slot B -> ROOTFS2 (mtd9) [MISC[0:16]={hex_str}]"
    if val0 in (0, 0xFFFFFFFF):
        return f"Slot A -> ROOTFS1 (mtd8) [MISC[0:16]={hex_str}]"
    return f"Unknown flag 0x{val0:08x} [MISC[0:16]={hex_str}]"


def find_gpt_header(data: bytes) -> tuple[int, int]:
    """Locate (header_offset, lba_size) for MT8516 NAND GPT (EFI PART)."""
    # MT8516 SLC NAND stores BROM/NFI header in blocks 0..1 (0x0..0x40000) and
    # GPT starting at 0x40000 with LBA = 2048 bytes (EFI PART at 0x40800).
    for lba_size in (2048, 512):
        for gpt_base in (0x40000, 0x0, 0x20000, 0x60000, 0x80000):
            hdr_off = gpt_base + lba_size
            if hdr_off + 92 <= len(data) and data[hdr_off : hdr_off + 8] == b"EFI PART":
                return hdr_off, lba_size
    raise ValueError("Could not locate GPT header ('EFI PART') in first 1 MiB of descrambled image")


def slice_gpt_partitions(image_path: Path, part_dir: Path) -> None:
    """Verify EFI PART GPT header and slice all partitions into part_dir."""
    data = image_path.read_bytes()
    total_size = len(data)
    if total_size < 0x50000:
        raise ValueError("Descrambled image too small for GPT header")

    hdr_off, lba_size = find_gpt_header(data)
    gpt_base = hdr_off - lba_size
    entries_lba, num_entries, entry_size = struct.unpack_from("<QII", data, hdr_off + 0x48)
    entries_off = gpt_base + entries_lba * lba_size

    entries: list[tuple[str, int, int]] = []
    for i in range(num_entries):
        off = entries_off + i * entry_size
        if off + entry_size > total_size:
            break
        rec = data[off : off + entry_size]
        type_guid = rec[0:16]
        if type_guid == b"\x00" * 16:
            continue
        first_lba, last_lba = struct.unpack_from("<QQ", rec, 32)
        raw_name = rec[56:128].decode("utf-16-le", errors="ignore").rstrip("\x00")
        name = raw_name.strip() or f"part_{i}"
        start = first_lba * lba_size
        end = (last_lba + 1) * lba_size
        entries.append((name, start, end))

    if not entries:
        raise ValueError("No GPT partition entries found")

    entries.sort(key=lambda item: item[1])
    slices: list[tuple[str, int, int]] = []
    first_start = entries[0][1]
    if first_start > 0:
        slices.append(("pgpt", 0, first_start))
    slices.extend(entries)
    last_end = max(end for _, _, end in entries)
    if last_end < total_size:
        slices.append(("BMT_RSV", last_end, total_size))

    part_dir.mkdir(parents=True, exist_ok=True)
    misc_data = b""
    print(f"\nGPT Header OK (EFI PART @ 0x{hdr_off:x}, LBA={lba_size}). Partitions:")
    print(f"{'Name':<12} {'Start':>10} {'End':>10} {'Size':>10}  {'Notes'}")
    print("-" * 64)

    for name, start, end in slices:
        chunk = data[start:end]
        out_file = part_dir / f"{name}.bin"
        out_file.write_bytes(chunk)
        note = ""
        if name in ("ROOTFS1", "ROOTFS2", "USRDATA"):
            ubi_pebs = count_ubi_pebs(chunk)
            total_pebs = len(chunk) // 0x20000
            note = f"UBI# PEBs: {ubi_pebs}/{total_pebs}"
        elif name == "MISC":
            misc_data = chunk
        print(f"{name:<12} 0x{start:08x} 0x{end:08x} {len(chunk):>10,}  {note}")

    if misc_data:
        print(f"\nActive A/B Slot: {detect_active_slot(misc_data)}")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Descramble MT8516 PRBS-15 raw NAND dump and extract GPT partitions."
    )
    parser.add_argument(
        "--input",
        type=Path,
        required=True,
        help="Path to dingdong_mini2_nand_raw_2112.bin (138,412,032 bytes)",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        required=True,
        help="Directory for descrambled 128 MiB image and partitions/",
    )
    parser.add_argument(
        "--no-split",
        action="store_true",
        help="Only write dingdong_mini2_descrambled_128m.bin without slicing partitions",
    )
    parser.add_argument(
        "--allow-partial",
        action="store_true",
        help="Allow input dumps whose size differs from 138,412,032 bytes",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    if not args.input.is_file():
        print(f"ERROR: Input file not found: {args.input}", file=sys.stderr)
        return 1

    descrambled_path = args.out_dir / "dingdong_mini2_descrambled_128m.bin"
    descramble_image(args.input, descrambled_path, allow_partial=args.allow_partial)

    if not args.no_split:
        slice_gpt_partitions(descrambled_path, args.out_dir / "partitions")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
