#!/usr/bin/env python3
"""Extract the minimal Android system runtime used by Termux Bionic binaries.

The Android SDK system image is read directly; this does not boot an emulator.
The output archive contains only the linker and Bionic libraries needed to run
Termux packages under QEMU user mode or on a matching Linux kernel.
"""

from __future__ import annotations

import os
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path


ARCH_LAYOUT = {
    "aarch64": ("bin/linker64", "lib64"),
    "arm": ("bin/linker", "lib"),
    "i686": ("bin/linker", "lib"),
    "x86_64": ("bin/linker64", "lib64"),
}
SPARSE_MAGIC = 0xED26FF3A
CHUNK_RAW = 0xCAC1
CHUNK_FILL = 0xCAC2
CHUNK_DONT_CARE = 0xCAC3
CHUNK_CRC32 = 0xCAC4


def sparse_to_raw(source: Path, destination: Path) -> Path:
    """Convert an Android sparse ext4 image to a sparse raw file if needed."""
    with source.open("rb") as stream:
        first = stream.read(4)
        if len(first) != 4 or struct.unpack("<I", first)[0] != SPARSE_MAGIC:
            return source
        stream.seek(0)
        header = stream.read(28)
        if len(header) != 28:
            raise ValueError("truncated Android sparse image header")
        (
            magic,
            major,
            _minor,
            file_header_size,
            chunk_header_size,
            block_size,
            total_blocks,
            total_chunks,
            _checksum,
        ) = struct.unpack("<IHHHHIIII", header)
        if magic != SPARSE_MAGIC or major != 1 or file_header_size < 28 or chunk_header_size < 12:
            raise ValueError("unsupported Android sparse image header")
        stream.seek(file_header_size)

        with destination.open("wb") as output:
            output.truncate(total_blocks * block_size)
            output_offset = 0
            for _ in range(total_chunks):
                chunk_header = stream.read(chunk_header_size)
                if len(chunk_header) != chunk_header_size:
                    raise ValueError("truncated Android sparse image chunk header")
                chunk_type, _reserved, chunk_blocks, total_size = struct.unpack(
                    "<HHII", chunk_header[:12]
                )
                payload_size = total_size - chunk_header_size
                if payload_size < 0:
                    raise ValueError("invalid Android sparse image chunk size")
                output.seek(output_offset)
                if chunk_type == CHUNK_RAW:
                    expected = chunk_blocks * block_size
                    if payload_size != expected:
                        raise ValueError("raw sparse chunk has an invalid size")
                    remaining = expected
                    while remaining:
                        data = stream.read(min(1024 * 1024, remaining))
                        if not data:
                            raise ValueError("truncated raw sparse chunk")
                        output.write(data)
                        remaining -= len(data)
                elif chunk_type == CHUNK_FILL:
                    if payload_size != 4:
                        raise ValueError("fill sparse chunk has an invalid size")
                    fill = stream.read(4)
                    if len(fill) != 4:
                        raise ValueError("truncated fill sparse chunk")
                    remaining = chunk_blocks * block_size
                    repeated = fill * (1024 * 1024 // 4)
                    while remaining:
                        size = min(len(repeated), remaining)
                        output.write(repeated[:size])
                        remaining -= size
                elif chunk_type == CHUNK_DONT_CARE:
                    if payload_size != 0:
                        raise ValueError("don't-care sparse chunk has an invalid size")
                    output.seek(output_offset + chunk_blocks * block_size)
                elif chunk_type == CHUNK_CRC32:
                    if payload_size != 4 or chunk_blocks != 0:
                        raise ValueError("CRC sparse chunk has an invalid size")
                    stream.seek(payload_size, os.SEEK_CUR)
                else:
                    raise ValueError(f"unknown Android sparse image chunk 0x{chunk_type:04x}")
                output_offset += chunk_blocks * block_size
                if output_offset > total_blocks * block_size:
                    raise ValueError("Android sparse image has more blocks than declared")
            if output_offset != total_blocks * block_size:
                raise ValueError("Android sparse image block count does not match its header")
    return destination


def image_path(root: Path, relative: str) -> Path:
    """Resolve a system-image symlink without escaping the mounted image."""
    current = root / relative
    for _ in range(40):
        if not current.is_symlink():
            if current.is_file():
                return current
            raise FileNotFoundError(f"required Android system file is missing: {relative}")
        target = os.readlink(current)
        if target.startswith("/system/"):
            current = root / target[len("/system/") :]
        elif target.startswith("/"):
            current = root / target.lstrip("/")
        else:
            current = current.parent / target
        current = Path(os.path.normpath(current))
        if os.path.commonpath((str(root), str(current))) != str(root):
            raise ValueError(f"Android system symlink escapes its image: {relative}")
    raise ValueError(f"too many symlinks resolving Android system file: {relative}")


def mount_system_image(raw_image: Path, mountpoint: Path) -> tuple[bool, str | None]:
    """Mount a raw ext4 image or the ext4 partition inside an Android GPT image."""
    with raw_image.open("rb") as stream:
        stream.seek(1024 + 0x38)
        ext4_magic = stream.read(2)
    print(f"system image: {raw_image.stat().st_size} bytes; ext4 magic at 1080: {ext4_magic.hex() or 'missing'}")
    subprocess.run(["file", str(raw_image)], check=False)

    mount_options = "ro,nosuid,nodev"
    if ext4_magic == b"\x53\xef":
        subprocess.run(
            ["sudo", "mount", "-o", f"loop,{mount_options}", str(raw_image), str(mountpoint)],
            check=True,
        )
        return True, None

    # Current Google emulator SDK images are GPT disk images. The system ext4
    # filesystem lives in a partition, so mounting the whole image reports a
    # bad superblock even though the downloaded image is sound.
    loop_device = subprocess.check_output(
        ["sudo", "losetup", "--find", "--show", "--read-only", "--partscan", str(raw_image)],
        text=True,
    ).strip()
    try:
        subprocess.run(["sudo", "udevadm", "settle"], check=False, stdout=subprocess.DEVNULL)
        block_devices = subprocess.check_output(
            ["lsblk", "--noheadings", "--raw", "--paths", "--output", "NAME,TYPE", loop_device],
            text=True,
        )
        partitions = [
            line.split()[0]
            for line in block_devices.splitlines()
            if len(line.split()) == 2 and line.split()[1] == "part"
        ]
        for partition in partitions:
            filesystem = subprocess.run(
                ["sudo", "blkid", "-p", "-s", "TYPE", "-o", "value", partition],
                check=False,
                capture_output=True,
                text=True,
            ).stdout.strip()
            if filesystem != "ext4":
                continue
            subprocess.run(
                ["sudo", "mount", "-o", mount_options, partition, str(mountpoint)],
                check=True,
            )
            print(f"mounted Android system partition: {partition}")
            return True, loop_device
        raise ValueError(f"no ext4 partition found in Android disk image {raw_image}")
    except Exception:
        subprocess.run(["sudo", "losetup", "--detach", loop_device], check=False)
        raise


def main() -> int:
    if len(sys.argv) != 4:
        print(f"usage: {sys.argv[0]} <system.img> <termux-arch> <rootfs.tar.gz>", file=sys.stderr)
        return 2

    image = Path(sys.argv[1]).resolve()
    arch = sys.argv[2]
    output_archive = Path(sys.argv[3]).resolve()
    if arch not in ARCH_LAYOUT:
        print(f"unsupported Termux architecture: {arch}", file=sys.stderr)
        return 2
    if not image.is_file() or not output_archive.parent.is_dir():
        print("system.img or output directory does not exist", file=sys.stderr)
        return 2

    linker, library_directory = ARCH_LAYOUT[arch]
    image_paths = [f"system/{linker}"] + [
        f"system/{library_directory}/{name}"
        for name in ("libc.so", "libdl.so", "libm.so", "liblog.so", "libc++.so")
    ]

    with tempfile.TemporaryDirectory(prefix="termux-bionic-rootfs-") as temporary:
        work = Path(temporary)
        raw_image = sparse_to_raw(image, work / "system.raw")
        mountpoint = work / "mounted-system"
        rootfs = work / "rootfs"
        mountpoint.mkdir()
        (rootfs / "system/bin").mkdir(parents=True)
        (rootfs / f"system/{library_directory}").mkdir(parents=True)
        mounted = False
        loop_device = None
        try:
            mounted, loop_device = mount_system_image(raw_image, mountpoint)
            for relative in image_paths:
                source_relative = relative.removeprefix("system/")
                source = image_path(mountpoint, source_relative)
                destination = rootfs / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, destination)

            # termux-packages uses this marker to select its on-device build path.
            app_process = rootfs / "system/bin/app_process"
            app_process.touch()
            app_process.chmod(0o755)
            with tarfile.open(output_archive, "w:gz", compresslevel=6) as archive:
                for entry in sorted(rootfs.rglob("*")):
                    archive.add(entry, arcname=entry.relative_to(rootfs), recursive=False)
        finally:
            if mounted:
                subprocess.run(["sudo", "umount", str(mountpoint)], check=True)
            if loop_device:
                subprocess.run(["sudo", "losetup", "--detach", loop_device], check=True)

    print(f"PASS  extracted {arch} Bionic system runtime: {output_archive}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
