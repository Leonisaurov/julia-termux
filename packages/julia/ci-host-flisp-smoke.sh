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

# The normal Julia build generates this linker version map from LLVM's config
# before building Flisp. The isolated host-tool smoke has no LLVM yet, so derive
# the same symbol-version labels from the pinned source metadata.
julia_version=$(tr -d '[:space:]' < "$source_dir/VERSION")
julia_version=${julia_version%%-*}
julia_abi=$(awk -F. '{ print $1 "." $2 }' <<< "$julia_version")
llvm_version=$(awk -F':=' '/^[[:space:]]*LLVM_VER[[:space:]]*:=/ {
	gsub(/[[:space:]]/, "", $2); print $2; exit
}' "$source_dir/deps/llvm.version")
[[ "$julia_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && \
	"$llvm_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
	echo "could not derive Julia/LLVM symbol versions for host Flisp" >&2
	exit 2
}
llvm_abi=$(awk -F. '{ print $1 "." $2 }' <<< "$llvm_version")
sed \
	-e "s/@JULIA_SHLIB_SYMBOL_VERSION@/JL_LIBJULIA_${julia_abi}/" \
	-e "s/@LLVM_SHLIB_SYMBOL_VERSION@/JL_LLVM_${llvm_abi}/" \
	"$source_dir/src/julia.expmap.in" > "$source_dir/src/julia.expmap" || {
	echo "could not generate Julia's host linker symbol map" >&2
	exit 2
}

# Julia's build is in-tree. Use the extracted source as O= so nested make keeps
# absolute paths rooted in that same tree and resolves src/support as it does
# in the package build. All generated files stay in this temporary source.

# The Termux package builder exports Bionic sysroot flags to recursive make.
# Poison include paths make this smoke fail immediately if Make.host.user stops
# scrubbing those target-only flags from the host Flisp compilation.
poison_include="$work/termux-prefix/include"
mkdir -p "$poison_include"
printf '#error Termux target CFLAGS leaked into host Flisp\n' \
	> "$poison_include/stdio.h"

env \
	CFLAGS="-I$poison_include" \
	CPPFLAGS="-isystem $poison_include" \
	CXXFLAGS="-I$poison_include" \
	LDFLAGS="-L$work/termux-prefix/lib" \
	CXXLDFLAGS="-L$work/termux-prefix/lib" \
	make -C "$source_dir/src/flisp" -j2 O="$source_dir" \
	"$source_dir/src/flisp/host/flisp"
flisp="$source_dir/src/flisp/host/flisp"
test -x "$flisp"

boot="$work/julia_flisp.boot"
boot_hex="$work/julia_flisp.boot.inc"
"$flisp" "$source_dir/src/mk_julia_flisp_boot.scm" \
	"$source_dir/src/" jlfrontend.scm "$boot"
test -s "$boot"
"$flisp" "$source_dir/src/bin2hex.scm" < "$boot" > "$boot_hex"
test -s "$boot_hex"
echo "PASS host Flisp executable and Julia boot generation"
