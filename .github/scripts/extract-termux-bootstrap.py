#!/usr/bin/env python3
"""Extract Termux's embedded bootstrap zip and restore its symlinks."""

from pathlib import Path, PurePosixPath
import os
import stat
import sys
import zipfile


def main() -> int:
    if len(sys.argv) != 3:
        print(f"usage: {sys.argv[0]} BOOTSTRAP_SO PREFIX", file=sys.stderr)
        return 2

    archive_path = Path(sys.argv[1])
    prefix = Path(sys.argv[2])
    prefix.mkdir(parents=True, exist_ok=True)

    try:
        with zipfile.ZipFile(archive_path) as archive:
            symlink_text = archive.read("SYMLINKS.txt").decode("utf-8")
            for member in archive.infolist():
                if member.filename == "SYMLINKS.txt":
                    continue
                name = PurePosixPath(member.filename)
                if name.is_absolute() or ".." in name.parts:
                    raise ValueError(f"unsafe bootstrap path: {member.filename}")

                destination = prefix.joinpath(*name.parts)
                if member.is_dir():
                    destination.mkdir(parents=True, exist_ok=True)
                else:
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    mode = (member.external_attr >> 16) & 0o777
                    if stat.S_ISLNK((member.external_attr >> 16) & 0o170000):
                        target = archive.read(member).decode("utf-8")
                        if destination.exists() or destination.is_symlink():
                            destination.unlink()
                        destination.symlink_to(target)
                    else:
                        with archive.open(member) as source, destination.open("wb") as target:
                            while chunk := source.read(1024 * 1024):
                                target.write(chunk)
                        os.chmod(destination, mode or 0o644)

            links = []
            for line in symlink_text.splitlines():
                if not line:
                    continue
                target, link = line.rsplit("←", 1)
                link_name = PurePosixPath(link.removeprefix("./"))
                if link_name.is_absolute() or ".." in link_name.parts:
                    raise ValueError(f"unsafe bootstrap symlink path: {link}")
                links.append((len(link_name.parts), link_name, target))

            # Create deeper entries before any directory aliases in the table.
            for _, link_name, target in sorted(links, reverse=True):
                destination = prefix.joinpath(*link_name.parts)
                destination.parent.mkdir(parents=True, exist_ok=True)
                if destination.is_dir() and not destination.is_symlink():
                    destination.rmdir()
                elif destination.exists() or destination.is_symlink():
                    destination.unlink()
                destination.symlink_to(target)
    except (OSError, UnicodeError, ValueError, zipfile.BadZipFile, KeyError) as error:
        print(f"bootstrap extraction failed: {error}", file=sys.stderr)
        return 1

    print(f"extracted Termux bootstrap to {prefix} ({len(links)} symlinks)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
