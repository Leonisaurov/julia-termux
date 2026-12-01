#!/usr/bin/env bash
# CI acceptance for Pkg's Bionic artifact/cache sidecar path. It runs from a
# fresh user depot and an isolated view of the shipped Julia base, so factory
# libraries and optional package images cannot be found in the build depot.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEB="${1:-}"
CACHE="${2:-}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
TMPBASE="${TMPDIR:-$PREFIX/tmp}"

[ -s "$DEB" ] && [ -s "$CACHE" ] || {
	echo "usage: $0 PATH/TO/julia_aarch64.deb PATH/TO/factory-cache.tar.gz" >&2
	exit 2
}

WORK="$(mktemp -d "$TMPBASE/bionic-cache-smoke.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/package" "$WORK/user-depot" "$WORK/system-depot" "$WORK/project"
dpkg-deb -x "$DEB" "$WORK/package"
JULIA_DATA="$WORK/package/data/data/com.termux/files/usr/share/julia"
SYSTEM_DEPOT="$WORK/system-depot"
USER_DEPOT="$WORK/user-depot"

compiled="$JULIA_DATA/compiled/v1.12"
[ -d "$compiled/Pkg" ] || { echo "base package is missing compiled/Pkg" >&2; exit 3; }
mkdir -p "$SYSTEM_DEPOT/compiled/v1.12"
# Preserve the base's complete stdlib cache closure while excluding nothing
# implicitly: optional FFTW/oneTBB images must already have been stripped from
# the .deb by the factory packaging step.
cp -a "$compiled/." "$SYSTEM_DEPOT/compiled/v1.12/"
for package in FFTW FFTW_jll oneTBB_jll AbstractFFTs; do
	[ ! -e "$SYSTEM_DEPOT/compiled/v1.12/$package" ] || {
		echo "optional $package cache leaked into the Julia base package" >&2
		exit 3
	}
done
for package in JLLWrappers Preferences; do
	src="$JULIA_DATA/packages/$package"
	[ -d "$src" ] || { echo "base package is missing packages/$package" >&2; exit 3; }
	mkdir -p "$SYSTEM_DEPOT/packages"
	cp -a "$src" "$SYSTEM_DEPOT/packages/"
done
mkdir -p "$SYSTEM_DEPOT/registries"
cp -a "$JULIA_DATA/registries/TermuxRegistry" "$SYSTEM_DEPOT/registries/"

catalog="$SYSTEM_DEPOT/registries/TermuxRegistry/BionicArtifacts.toml"
cache_path="$(realpath "$CACHE")"
cache_url="file://$cache_path"
catalog_tmp="$catalog.tmp"
awk -v url="$cache_url" '
	/^\[cache\]$/ { in_cache=1; print; next }
	/^\[/ { in_cache=0 }
	in_cache && /^url = / { print "url = \"" url "\""; seen=1; next }
	{ print }
	END { if (!seen) exit 1 }
' "$catalog" > "$catalog_tmp" || {
	echo "could not point the isolated registry at the cache sidecar" >&2
	exit 3
}
mv "$catalog_tmp" "$catalog"

echo "== Pkg.add from fresh depots with cache-only precompilation"
export JULIA_DEPOT_PATH="$USER_DEPOT:$SYSTEM_DEPOT"
export JULIA_PKG_PRECOMPILE_AUTO=1 JULIA_CPU_TARGET=generic
export JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
export TMPDIR="$PREFIX/tmp"
export TERMUX_FACTORY_PROJECT="$WORK/project"
timeout --signal=TERM --kill-after=30 900 \
	"$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$PREFIX/bin/julia" --compiled-modules=strict --pkgimages=existing \
		--startup-file=no --project="$WORK/project" -e '
using Pkg
Pkg.activate(ENV["TERMUX_FACTORY_PROJECT"])
Pkg.add([
    Pkg.PackageSpec(name="FFTW", version=v"1.10.0"),
    Pkg.PackageSpec(name="oneTBB_jll", version=v"2023.1.0+0"),
    Pkg.PackageSpec(name="JLLWrappers", version=v"1.8.2"),
])
using FFTW, oneTBB_jll
@assert ifft(fft(ComplexF64[1, 2, 3, 4])) ≈ ComplexF64[1, 2, 3, 4]
@assert oneTBB_jll.libtbb != C_NULL
@assert oneTBB_jll.libtbbmalloc != C_NULL
@assert oneTBB_jll.libtbbmalloc_proxy != C_NULL
println("Bionic FFTW/oneTBB Pkg.add cache-only: PASS")
'

find "$USER_DEPOT/termux/cache" -type f -name '*.installed' -print -quit | grep -q . || {
	echo "Pkg.add did not install a verified Julia cache sidecar" >&2
	exit 4
}
for package in FFTW FFTW_jll oneTBB_jll; do
	for extension in ji so; do
		find "$USER_DEPOT/compiled/v1.12/$package" -type f -name "*.$extension" \
			-print -quit | grep -q . || {
			echo "downloaded cache is missing compiled/$package/*.$extension" >&2
			exit 4
		}
	done
done

echo "BIONIC PKG CACHE: PASS"
