#!/usr/bin/env bash
# Build reusable Julia package caches for the factory's first supported packages.
# These caches are generated on the Bionic ARM64 runner and shipped in the .deb;
# device-side Pkg.add can then reuse them instead of precompiling the wrappers.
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

WORK="$(mktemp -d "$TMPBASE/precompile-factory-packages.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FACTORY_DEPOT="$PREFIX/share/julia"
REGISTRY_DEPOT="$WORK/registry-depot"
TERMUX_REGISTRY_DEPOT="$WORK/termux-registry-depot"
FACTORY_ENV="$FACTORY_DEPOT/environments/termux-factory"
JULIA_BIN="$PREFIX/bin/julia"
# Julia on Android defaults tempdir() to /data/local/tmp; the CI rootfs has no
# device bootstrap to create it, so route every Julia subprocess into the prefix.
mkdir -p "$PREFIX/tmp"
mkdir -p "$FACTORY_ENV"

for dir in "$PREFIX/lib/julia" "$PREFIX/lib"; do
	mkdir -p "$dir"
	[ -e "$dir/libm.so" ] || ln -sfn /system/lib64/libm.so "$dir/libm.so"
done

JULIA_MM="$(TMPDIR="$PREFIX/tmp" "$JULIA_BIN" --startup-file=no \
	-e 'print(VERSION.major, ".", VERSION.minor)')"

# Extract the injected package once. The runner is still using the pre-injection
# install, so mirror the bundle's registry, native artifacts, and overrides into
# its live system depot before Julia resolves or loads the JLL packages.
WORK_ROOT="$WORK/root"
dpkg-deb -R "$DEB" "$WORK_ROOT"
BUNDLED_JULIA="$WORK_ROOT/$PKG_PREFIX_REL/share/julia"
for bundled_path in \
	"$BUNDLED_JULIA/registries/TermuxRegistry/Registry.toml" \
	"$BUNDLED_JULIA/artifacts/Overrides.toml" \
	"$BUNDLED_JULIA/termux/artifacts/fftw-bionic/lib/libfftw3.so" \
	"$BUNDLED_JULIA/termux/artifacts/onetbb-bionic/lib/libtbb.so"; do
	[ -e "$bundled_path" ] || {
		echo "injected factory support is missing from $DEB: $bundled_path" >&2
		exit 4
	}
done
mkdir -p "$FACTORY_DEPOT/artifacts" "$FACTORY_DEPOT/termux/artifacts"
cp -a "$BUNDLED_JULIA/artifacts/Overrides.toml" "$FACTORY_DEPOT/artifacts/Overrides.toml"
cp -a "$BUNDLED_JULIA/termux/artifacts/fftw-bionic" "$FACTORY_DEPOT/termux/artifacts/"
cp -a "$BUNDLED_JULIA/termux/artifacts/onetbb-bionic" "$FACTORY_DEPOT/termux/artifacts/"

# Keep General outside the package's system depot. Package sources and compiled
# caches go into the system depot; registries remain temporary. The defaults
# are injected into the .deb, not installed into the already-running CI prefix,
# so stage that exact bundled registry for package resolution here.
mkdir -p "$REGISTRY_DEPOT"
mkdir -p "$TERMUX_REGISTRY_DEPOT/registries"
cp -a "$BUNDLED_JULIA/registries/TermuxRegistry" "$TERMUX_REGISTRY_DEPOT/registries/"
echo "== seed General in the temporary build depot"
env JULIA_DEPOT_PATH="$REGISTRY_DEPOT:$FACTORY_DEPOT:$TERMUX_REGISTRY_DEPOT" \
	TMPDIR="$PREFIX/tmp" \
	JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
	"$PREFIX/bin/bash" "$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$JULIA_BIN" --startup-file=no -e '
using Pkg
Pkg.Registry.add("General")
println("temporary General registry: PASS")
'

echo "== precompile pinned FFTW and oneTBB Julia packages in the system depot"
timeout --signal=TERM --kill-after=30 900 \
	env JULIA_DEPOT_PATH="$FACTORY_DEPOT:$REGISTRY_DEPOT:$TERMUX_REGISTRY_DEPOT" \
		TMPDIR="$PREFIX/tmp" \
		JULIA_PKG_PRECOMPILE_AUTO=1 JULIA_CPU_TARGET=generic \
		JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
	"$PREFIX/bin/bash" "$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$JULIA_BIN" --startup-file=no -e '
using Pkg
factory_env = joinpath(DEPOT_PATH[1], "environments", "termux-factory")
Pkg.activate(factory_env)
Pkg.Registry.status()
Pkg.add([
    Pkg.PackageSpec(name="FFTW", version=v"1.10.0"),
    Pkg.PackageSpec(name="oneTBB_jll", version=v"2023.1.0+0"),
    # General version 1.8.0 does not define JLL products on Bionic. Pin the
    # Bionic-aware TermuxRegistry fork into the shipped cache environment.
    Pkg.PackageSpec(name="JLLWrappers", version=v"1.8.2"),
])
wrappers = only([pkg for pkg in values(Pkg.dependencies()) if pkg.name == "JLLWrappers"])
@assert wrappers.version == v"1.8.2" "factory resolved JLLWrappers $(wrappers.version), expected Termux 1.8.2"
Pkg.precompile()
println("factory Julia packages precompiled: PASS")
'

echo "== require existing package caches in the factory environment"
timeout --signal=TERM --kill-after=30 180 \
	env JULIA_DEPOT_PATH="$FACTORY_DEPOT:$REGISTRY_DEPOT:$TERMUX_REGISTRY_DEPOT" \
		TMPDIR="$PREFIX/tmp" \
		JULIA_CPU_TARGET=generic JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
	"$PREFIX/bin/bash" "$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$JULIA_BIN" --compiled-modules=strict --pkgimages=existing \
		--startup-file=no --project="$FACTORY_ENV" -e '
using FFTW, oneTBB_jll
@assert oneTBB_jll.libtbb != C_NULL
@assert oneTBB_jll.libtbbmalloc != C_NULL
@assert oneTBB_jll.libtbbmalloc_proxy != C_NULL
x = ComplexF64[1, 2, 3, 4]
@assert ifft(fft(x)) ≈ x
println("factory FFTW/oneTBB existing caches: PASS")
'

for pkg in FFTW FFTW_jll oneTBB_jll JLLWrappers; do
	cache_dir="$FACTORY_DEPOT/compiled/v$JULIA_MM/$pkg"
	[ -d "$cache_dir" ] && find "$cache_dir" -type f -name '*.ji' -print -quit | grep -q . || {
		echo "missing precompiled cache for $pkg under $cache_dir" >&2
		exit 4
	}
	find "$cache_dir" -type f -name '*.so' -print -quit | grep -q . || {
		echo "missing native package image for $pkg under $cache_dir" >&2
		exit 4
	}
done

# The package server's native artifacts are downloaded by Pkg.add as binaries.
# Keep the bundle lean: ship Julia package sources, manifests and precompiled
# module/package images, while preserving the factory's explicit Bionic overrides.
ARTIFACTS="$FACTORY_DEPOT/artifacts"
if [ -d "$ARTIFACTS" ]; then
	find "$ARTIFACTS" -mindepth 1 -maxdepth 1 -type d -exec rm -rf {} +
fi

DEST="$BUNDLED_JULIA"
mkdir -p "$DEST/packages" "$DEST/compiled/v$JULIA_MM" "$DEST/environments"
cp -a "$FACTORY_DEPOT/packages/." "$DEST/packages/"
cp -a "$FACTORY_DEPOT/compiled/v$JULIA_MM/." "$DEST/compiled/v$JULIA_MM/"
cp -a "$FACTORY_ENV" "$DEST/environments/"

# Julia's content-addressed package trees are commonly read-only. Termux installs
# as the app user, while the .deb records files as root:root; dpkg writes each
# file through a sibling *.dpkg-new, so every package user needs directory write
# access. These paths live below Termux's app-private prefix (the parent is not
# traversable by other Android apps).
find "$DEST" -type d -exec chmod a+rwx {} +

INSTALLED_SIZE="$(du -sk "$WORK_ROOT/data" | awk '{print $1}')"
sed -i "s/^Installed-Size: .*/Installed-Size: $INSTALLED_SIZE/" \
	"$WORK_ROOT/DEBIAN/control" || {
	echo "could not update Installed-Size in $DEB" >&2
	exit 5
}
dpkg-deb --build --root-owner-group "$WORK_ROOT" "$WORK/precompiled.deb" >/dev/null
mv "$WORK/precompiled.deb" "$DEB"

echo "factory Julia package caches added to $DEB"
dpkg-deb --field "$DEB" Package Version Installed-Size
