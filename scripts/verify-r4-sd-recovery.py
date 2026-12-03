#!/usr/bin/env python3
"""Check the recovery boot chain in the BPI-R4 SD release artifact."""

import gzip
import hashlib
import stat
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path


def require(condition, message):
    if not condition:
        sys.exit(f"SD recovery check failed: {message}")


def read_partitions(sd):
    sd.seek(512)
    header = bytearray(sd.read(512))
    require(header[:8] == b"EFI PART", "missing primary GPT")
    size, checksum = struct.unpack_from("<II", header, 12)
    header[16:20] = bytes(4)
    require(92 <= size <= 512 and zlib.crc32(header[:size]) == checksum, "GPT header CRC")
    table_lba, count, stride, checksum = struct.unpack_from("<QIII", header, 72)
    require(0 < count <= 4096 and 128 <= stride <= 512, "invalid GPT entry dimensions")
    sd.seek(table_lba * 512)
    table = sd.read(count * stride)
    require(len(table) == count * stride and zlib.crc32(table) == checksum, "GPT entries CRC")
    parts = {}
    for pos in range(0, len(table), stride):
        if not any(table[pos:pos + 16]):
            continue
        name = table[pos + 56:pos + 128].decode("utf-16-le").rstrip("\0")
        first, last = struct.unpack_from("<QQ", table, pos + 32)
        require(name not in parts and first <= last, f"invalid GPT entry {name}")
        parts[name] = (first * 512, (last + 1) * 512)
    return parts


def verify_sd(card, fit):
    mib = 1024 * 1024
    with gzip.open(card, "rb") as sd:
        parts = read_partitions(sd)
        require(parts.get("recovery") == (12 * mib, 44 * mib), "unexpected recovery partition")
        require(parts.get("production", (0,))[0] == 64 * mib, "unexpected production offset")
        start, end = parts["fip"]
        sd.seek(start)
        env = sd.read(end - start).split(b"\0")
        require(any(line.startswith(b"boot_recovery=") and
                    b"sdmmc_read_recovery && bootm $loadaddr#$bootconf#$bootconf_sd " in line
                    for line in env), "SD U-Boot does not select the SD overlay for local recovery")
        size = fit.stat().st_size
        require(0 < size <= 32 * mib, "recovery FIT does not fit")
        sd.seek(parts["recovery"][0])
        embedded = sd.read(size)
        require(embedded == fit.read_bytes(), "embedded recovery differs from the published FIT")
        # mmc_read_vol reads 0x100 sectors before imszb walks the FIT tree.
        require(len(embedded) >= 40 and embedded[:4] == b"\xd0\x0d\xfe\xed", "recovery FIT header")
        tree_size = struct.unpack_from(">I", embedded, 4)[0]
        require(40 <= tree_size <= min(size, 0x100 * 512),
                "recovery FIT tree exceeds U-Boot's initial SD read")
        sd.seek(parts["production"][0])
        require(sd.read(4) == b"\xd0\x0d\xfe\xed", "production FIT magic")


def check_cpio(blob):
    directories = {"etc", "lib", "proc", "sbin", "sys", "tmp", "usr"}
    programs = {"init", "bin/sh", "bin/busybox", "sbin/init", "sbin/procd",
                "sbin/sysupgrade", "usr/sbin/fitblk"}
    expected = directories | programs | {"dev/console", "dev/null", "lib/upgrade/fit.sh",
                                         "lib/upgrade/platform.sh", "lib/upgrade/bpi-r4-sd-recovery"}
    entries = {}
    pos = 0
    while True:
        require(blob[pos:pos + 6] == b"070701", "invalid newc archive")
        fields = [int(blob[i:i + 8], 16) for i in range(pos + 6, pos + 110, 8)]
        mode, size, major, minor, namesize = (fields[i] for i in (1, 6, 9, 10, 11))
        pos += 110
        require(0 < namesize <= len(blob) - pos and blob[pos + namesize - 1] == 0, "invalid cpio name")
        name = blob[pos:pos + namesize - 1].decode().removeprefix("./")
        pos = (pos + namesize + 3) & ~3
        require(pos + size <= len(blob), "truncated cpio payload")
        if name == "TRAILER!!!":
            break
        if name in expected:
            entries[name] = (mode, major, minor)
        pos = (pos + size + 3) & ~3
    require(expected <= entries.keys(), f"missing from recovery: {sorted(expected - entries.keys())}")
    for name, device in (("dev/console", (5, 1)), ("dev/null", (1, 3))):
        mode, major, minor = entries[name]
        require(stat.S_ISCHR(mode) and (major, minor) == device, name)
    for name in directories:
        mode = entries[name][0]
        require(stat.S_ISDIR(mode) and mode & 0o001, f"{name} is not traversable")
    for name in programs:
        require(entries[name][0] & 0o111, f"{name} is not executable")


def fdt(*args):
    return subprocess.check_output(["fdtget", *args], text=True).strip()


def verify_fit(fit, work):
    board = "mt7988a-bananapi-bpi-r4"
    config = f"/configurations/config-{board}"
    images = fdt("-l", fit, "/images").splitlines()
    for prop, node, kind in (("kernel", config, "kernel"), ("ramdisk", config, "ramdisk"),
                              ("fdt", config, "flat_dt"), ("fdt", f"/configurations/{board}-sd", "flat_dt")):
        image = fdt(fit, node, prop)
        require(fdt(fit, "/images/" + image, "type") == kind, f"wrong {prop} type")
        require(fdt(fit, "/images/" + image, "arch") == "arm64", f"wrong {prop} architecture")
        dest = work / (prop if node == config else "sd.dtbo")
        subprocess.run(["dumpimage", "-T", "flat_dt", "-p", str(images.index(image)),
                        "-o", dest, fit], check=True, stdout=subprocess.DEVNULL)
        data = dest.read_bytes()
        hashes = [n for n in fdt("-l", fit, "/images/" + image).splitlines() if n.startswith("hash")]
        require(hashes, f"missing FIT hash for {image}")
        for name in hashes:
            path = f"/images/{image}/{name}"
            algo = fdt(fit, path, "algo")
            digest = (struct.pack(">I", zlib.crc32(data)) if algo == "crc32"
                      else hashlib.new(algo, data).digest())
            stored = bytes(int(n, 16) for n in fdt("-t", "bx", fit, path, "value").split())
            require(digest == stored, f"{image} {algo} hash")
    combined = work / "combined.dtb"
    subprocess.run(["fdtoverlay", "-i", work / "fdt", "-o", combined, work / "sd.dtbo"], check=True)
    require(int(fdt("-t", "x", combined, "/chosen", "rootdisk-sd"), 16) > 0, "missing SD rootdisk")
    check_cpio(gzip.decompress((work / "ramdisk").read_bytes()))


def main():
    card = Path(sys.argv[1])
    suffix = "-sdcard.img.gz"
    require(card.name.endswith(suffix), f"unexpected image name {card.name}")
    fit = card.with_name(card.name.removesuffix(suffix) + "-initramfs-recovery.itb")
    verify_sd(card, fit)
    with tempfile.TemporaryDirectory() as work:
        verify_fit(fit, Path(work))
    print(f"{card.name}: SD U-Boot, GPT, recovery image, SD overlay and recovery tools verified")


if __name__ == "__main__":
    main()
