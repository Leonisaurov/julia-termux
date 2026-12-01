#!/usr/bin/env bash
# Refresh the compiled cache for the Pkg stdlib after factory injection patches
# its source. The factory package is built before that patch is applied, so its
# original Pkg cache is stale and would otherwise be regenerated on the phone.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEB="${1:-}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
PKG_PREFIX_REL=data/data/com.termux/files/usr
TMPBASE="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
[ -d "$TMPBASE" ] && [ -w "$TMPBASE" ] || TMPBASE=/tmp

[ -n "$DEB" ] && [ -f "$DEB" ] || {
	echo "usage: $0 PATH/TO/julia_aarch64.deb" >&2
	exit 2
}
[ -x "$PREFIX/bin/julia" ] && [ -x "$PREFIX/bin/bash" ] || {
	echo "Termux Julia runtime is not installed under $PREFIX" >&2
	exit 3
}
for tool in dpkg-deb find; do
	command -v "$tool" >/dev/null 2>&1 || {
		echo "required command not found: $tool" >&2
		exit 3
	}
done

WORK="$(mktemp -d "$TMPBASE/precompile-patched-pkg.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# The CI prefix is assembled from .debs and lacks the bootstrap's libm alias.
# Match the device paths before even starting Julia to determine the stdlib path.
for dir in "$PREFIX/lib/julia" "$PREFIX/lib"; do
	mkdir -p "$dir"
	[ -e "$dir/libm.so" ] || ln -sfn /system/lib64/libm.so "$dir/libm.so"
done

JULIA_MM="$("$PREFIX/bin/julia" --startup-file=no -e 'print(VERSION.major, ".", VERSION.minor)')"
STDLIB_VERSION="v$JULIA_MM"
JULIA_DATA_REL="$PKG_PREFIX_REL/share/julia"
STDLIB_REL="$JULIA_DATA_REL/stdlib/$STDLIB_VERSION"
PKG_SOURCE_REL="$STDLIB_REL/Pkg"

dpkg-deb -x "$DEB" "$WORK/package"
STAGED_PKG="$WORK/package/$PKG_SOURCE_REL"
[ -f "$STAGED_PKG/src/Pkg.jl" ] || {
	echo "Pkg source is missing from the injected package: $STAGED_PKG" >&2
	exit 4
}
grep -Fq 'installed_uuids = map(reg -> reg.uuid, installed_registries)' \
	"$STAGED_PKG/src/Registry/Registry.jl" || {
	echo "the factory Pkg registry patch is not present in the package" >&2
	exit 4
}
grep -Fq 'has_termux_registry = UUID("70019412-ac2a-4944-9467-8a4b5a4e6500") in installed_uuids' \
	"$STAGED_PKG/src/Registry/Registry.jl" || {
	echo "the factory Pkg registry patch does not guard the Termux registry UUID" >&2
	exit 4
}
grep -Fq 'termux_install_bionic_resources(pkg_root, pkg_uuid, platform)' \
	"$STAGED_PKG/src/Operations.jl" || {
	echo "the Termux Bionic package-cache hook is missing from Pkg" >&2
	exit 4
}
[ -s "$STAGED_PKG/src/TermuxBionicArtifacts.jl" ] || {
	echo "the Termux Bionic package-cache helper is missing from Pkg" >&2
	exit 4
}

# The Julia executable uses this absolute prefix at runtime. Copy only the
# patched stdlib source into the live Termux prefix; the final package is still
# assembled from the .deb below, never from the mutable build tree.
LIVE_STDLIB="$PREFIX/share/julia/stdlib/$STDLIB_VERSION"
mkdir -p "$LIVE_STDLIB" "$PREFIX/tmp"
rm -rf "$LIVE_STDLIB/Pkg"
cp -a "$STAGED_PKG" "$LIVE_STDLIB/Pkg"

unset JULIA_COMPILED_CACHE_PATH

echo "== precompiling the factory-patched Pkg stdlib (Julia $JULIA_MM)"
# Keep this cache generation low priority and bounded. It replaces the compile
# the first `using Pkg` would otherwise perform on the user's phone.
timeout --signal=TERM --kill-after=30 900 \
	env PATH="$PREFIX/bin:$PATH" PREFIX="$PREFIX" TMPDIR="$PREFIX/tmp" \
		JULIA_DEPOT_PATH="$PREFIX/share/julia" JULIA_PKG_OFFLINE=true \
		JULIA_CPU_TARGET=generic JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
	"$PREFIX/bin/bash" "$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$PREFIX/bin/julia" --startup-file=no -e \
	'using Pkg; println("factory Pkg cache built for Pkg ", Pkg.VERSION)'

COMPILED_PKG="$PREFIX/share/julia/compiled/$STDLIB_VERSION/Pkg"
[ -d "$COMPILED_PKG" ] && find "$COMPILED_PKG" -type f -name '*.ji' -print -quit | grep -q . || {
	echo "Pkg precompile did not create a compiled cache under $COMPILED_PKG" >&2
	exit 5
}

echo "== checking that the cache loads without compiling"
timeout --signal=TERM --kill-after=30 120 \
	env PATH="$PREFIX/bin:$PATH" PREFIX="$PREFIX" TMPDIR="$PREFIX/tmp" \
		JULIA_DEPOT_PATH="$PREFIX/share/julia" JULIA_PKG_OFFLINE=true \
		JULIA_CPU_TARGET=generic JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
	"$PREFIX/bin/bash" "$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$PREFIX/bin/julia" --compiled-modules=existing --startup-file=no -e \
	'using Pkg; println("factory Pkg cache load: PASS")'

# Put the freshly generated cache into the package, not only the CI prefix.
dpkg-deb -R "$DEB" "$WORK/root"
DEB_PKG_CACHE="$WORK/root/$PKG_PREFIX_REL/share/julia/compiled/$STDLIB_VERSION/Pkg"
rm -rf "$DEB_PKG_CACHE"
mkdir -p "$(dirname "$DEB_PKG_CACHE")"
cp -a "$COMPILED_PKG" "$DEB_PKG_CACHE"

INSTALLED_SIZE="$(du -sk "$WORK/root/data" | awk '{print $1}')"
sed -i "s/^Installed-Size: .*/Installed-Size: $INSTALLED_SIZE/" \
	"$WORK/root/DEBIAN/control" || {
	echo "could not update Installed-Size in $DEB" >&2
	exit 7
}
dpkg-deb --build --root-owner-group "$WORK/root" "$WORK/precompiled.deb" >/dev/null
mv "$WORK/precompiled.deb" "$DEB"

echo "factory-patched Pkg cache added to $DEB"
dpkg-deb --field "$DEB" Package Version Installed-Size
