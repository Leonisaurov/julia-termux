#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
source "$repo_root/packages/julia/build.sh"

work="${RUNNER_TEMP:-$(mktemp -d)}/julia-host-flisp-smoke"
rm -rf "$work"
mkdir -p "$work"
archive="$work/julia-${TERMUX_PKG_VERSION}.tar.gz"
curl --fail --silent --show-error --location --retry 3 \
	"$TERMUX_PKG_SRCURL" -o "$archive"
printf '%s  %s\n' "$TERMUX_PKG_SHA256" "$archive" | sha256sum --check --status || {
	echo "Julia source archive checksum mismatch" >&2
	exit 2
}
tar -xzf "$archive" -C "$work"
source_dir="$work/julia-${TERMUX_PKG_VERSION}"
bash "$repo_root/packages/julia/ci-host-flisp-config.sh" "$source_dir"

build_root="$work/build"
make -C "$source_dir/src/support" -j2 O="$build_root" \
	"$build_root/src/support/host/Makefile"
make -C "$source_dir/src/flisp" -j2 O="$build_root" \
	"$build_root/src/flisp/host/flisp"
flisp="$build_root/src/flisp/host/flisp"
test -x "$flisp"

boot="$work/julia_flisp.boot"
boot_hex="$work/julia_flisp.boot.inc"
"$flisp" "$source_dir/src/mk_julia_flisp_boot.scm" \
	"$source_dir/src/" jlfrontend.scm "$boot"
test -s "$boot"
"$flisp" "$source_dir/src/bin2hex.scm" < "$boot" > "$boot_hex"
test -s "$boot_hex"
echo "PASS host Flisp executable and Julia boot generation"
