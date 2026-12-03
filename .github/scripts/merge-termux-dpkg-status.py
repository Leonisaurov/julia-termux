#!/usr/bin/env python3
"""Record extracted Termux .debs as installed in a prepared Bionic rootfs."""

from pathlib import Path
import re
import subprocess
import sys


def package_name(record: str) -> str | None:
    match = re.search(r"^Package: (.+)$", record, re.MULTILINE)
    return match.group(1).strip() if match else None


def main() -> int:
    if len(sys.argv) < 3:
        print(f"usage: {sys.argv[0]} STATUS_FILE DEB...", file=sys.stderr)
        return 2

    status_path = Path(sys.argv[1])
    records: dict[str, str] = {}
    if status_path.exists():
        for block in re.split(r"\n\s*\n", status_path.read_text(errors="replace")):
            name = package_name(block)
            if name:
                records[name] = block.strip()

    for deb in sys.argv[2:]:
        record = subprocess.check_output(["dpkg-deb", "-f", deb], text=True)
        name = package_name(record)
        if not name:
            raise SystemExit(f".deb has no Package field: {deb}")
        fields = [line for line in record.rstrip().splitlines() if not line.startswith("Status: ")]
        fields.append("Status: install ok installed")
        records[name] = "\n".join(fields)

    status_path.parent.mkdir(parents=True, exist_ok=True)
    status_path.write_text("\n\n".join(records.values()).rstrip() + "\n")
    print(f"recorded {len(sys.argv) - 2} extracted Termux dependencies as installed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
