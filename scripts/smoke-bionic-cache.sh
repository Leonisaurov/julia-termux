#!/usr/bin/env bash
# CI acceptance for Pkg's Bionic artifact/cache sidecar path. It keeps Julia's
# real system depot path (compiled images can be path-sensitive), while moving
# build-only factory sources, images, artifacts, and overrides out of the way.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/support/termux/zlib-bionic.sh"
DEB="${1:-}"
CACHE="${2:-}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
TMPBASE="${TMPDIR:-$PREFIX/tmp}"

[ -s "$DEB" ] && [ -s "$CACHE" ] || {
	echo "usage: $0 PATH/TO/julia_aarch64.deb PATH/TO/factory-cache.tar.gz" >&2
	exit 2
}

WORK="$(mktemp -d "$TMPBASE/bionic-cache-smoke.XXXXXX")"
declare -a HIDDEN_ORIGINALS=() HIDDEN_STASHES=()
restore_hidden() {
	local index original stash
	for ((index=${#HIDDEN_ORIGINALS[@]} - 1; index >= 0; index--)); do
		original="${HIDDEN_ORIGINALS[$index]}"
		stash="${HIDDEN_STASHES[$index]}"
		if [ -e "$stash" ] || [ -L "$stash" ]; then
			mkdir -p "$(dirname "$original")"
			mv "$stash" "$original"
		fi
	done
}
cleanup() {
	restore_hidden
	rm -rf "$WORK"
}
trap cleanup EXIT
hide_path() {
	local original="$1" stash="$2"
	if [ -e "$original" ] || [ -L "$original" ]; then
		mkdir -p "$(dirname "$stash")"
		mv "$original" "$stash"
		HIDDEN_ORIGINALS+=("$original")
		HIDDEN_STASHES+=("$stash")
	fi
}

mkdir -p "$WORK/package" "$WORK/user-depot" "$WORK/project" "$WORK/bootstrap"
cp "$ROOT/smoke/factory-libraries/Project.toml" "$WORK/project/Project.toml"
cat > "$WORK/bootstrap/Project.toml" <<'EOF'
[deps]
Tables = "bd369af6-aec1-5ad0-b16a-f7cc5008161c"

[compat]
julia = "1.12"
EOF
dpkg-deb -x "$DEB" "$WORK/package"
JULIA_DATA="$WORK/package/data/data/com.termux/files/usr/share/julia"
SYSTEM_DEPOT="$PREFIX/share/julia"
USER_DEPOT="$WORK/user-depot"
mkdir -p "$USER_DEPOT/artifacts"
for product in libz.so libz.so.1; do
	[ -e "$PREFIX/share/julia/termux/artifacts/$ZLIB_BIONIC_ARTIFACT_DIR/lib/$product" ] || {
		echo "Julia base package is missing the Termux zlib alias $product" >&2
		exit 3
	}
done
cat > "$USER_DEPOT/artifacts/Overrides.toml" <<EOF
${ZLIB_BIONIC_TREE_SHA1} = "$PREFIX/share/julia/termux/artifacts/${ZLIB_BIONIC_ARTIFACT_DIR}"

["83775a58-1f1d-513f-b197-d71354ab007a"]
Zlib = "$PREFIX/share/julia/termux/artifacts/${ZLIB_BIONIC_ARTIFACT_DIR}"
EOF

compiled="$JULIA_DATA/compiled/v1.12"
[ -d "$compiled/Pkg" ] || { echo "base package is missing compiled/Pkg" >&2; exit 3; }
for package in FFTW FFTW_jll oneTBB_jll AbstractFFTs JSON StaticArrays StatsBase Unitful DataFrames Roots CSV Tables CategoricalArrays DataStructures Distances FiniteDiff Graphs Interpolations PrettyTables QuadGK StableRNGs BenchmarkTools; do
	[ ! -e "$compiled/$package" ] || {
		echo "optional $package cache leaked into the Julia base package" >&2
		exit 3
	}
done
for package in JLLWrappers Preferences; do
	src="$JULIA_DATA/packages/$package"
	[ -d "$src" ] || { echo "base package is missing packages/$package" >&2; exit 3; }
done
mkdir -p "$USER_DEPOT/registries"
cp -a "$JULIA_DATA/registries/TermuxRegistry" "$USER_DEPOT/registries/"

catalog="$USER_DEPOT/registries/TermuxRegistry/BionicArtifacts.toml"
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

# Keep the actual Julia system depot path so its stdlib caches load with the
# same cache identity as on a device. Hide every optional package image/source
# listed by the sidecar, plus the build-time Bionic artifacts and overrides.
mapfile -t FACTORY_PACKAGES < <(
	tar -tzf "$CACHE" |
		sed -nE 's#^\./compiled/v1\.12/([^/]+)/.*#\1#p' | sort -u
)
[ "${#FACTORY_PACKAGES[@]}" -gt 0 ] || {
	echo "factory cache sidecar has no compiled package directories" >&2
	exit 4
}
for package in "${FACTORY_PACKAGES[@]}"; do
	case "$package" in JLLWrappers|Preferences) continue ;; esac
	hide_path "$SYSTEM_DEPOT/packages/$package" "$WORK/hidden/packages/$package"
	hide_path "$SYSTEM_DEPOT/compiled/v1.12/$package" "$WORK/hidden/compiled/v1.12/$package"
done
hide_path "$SYSTEM_DEPOT/environments/termux-factory" "$WORK/hidden/environments/termux-factory"
hide_path "$SYSTEM_DEPOT/artifacts/Overrides.toml" "$WORK/hidden/artifacts/Overrides.toml"
hide_path "$SYSTEM_DEPOT/termux/artifacts/fftw-bionic" "$WORK/hidden/termux/artifacts/fftw-bionic"
hide_path "$SYSTEM_DEPOT/termux/artifacts/onetbb-bionic" "$WORK/hidden/termux/artifacts/onetbb-bionic"
for package in FFTW FFTW_jll oneTBB_jll AbstractFFTs JSON StaticArrays StatsBase Unitful DataFrames Roots CSV Tables CategoricalArrays DataStructures Distances FiniteDiff Graphs Interpolations PrettyTables QuadGK StableRNGs BenchmarkTools; do
	[ ! -e "$SYSTEM_DEPOT/packages/$package" ] || {
		echo "optional $package source leaked into the system depot view" >&2
		exit 4
	}
	[ ! -e "$SYSTEM_DEPOT/compiled/v1.12/$package" ] || {
		echo "optional $package cache leaked into the system depot view" >&2
		exit 4
	}
done

echo "== Pkg.add from fresh depots with cache-only precompilation"
export JULIA_DEPOT_PATH="$USER_DEPOT:$SYSTEM_DEPOT"
export JULIA_PKG_PRECOMPILE_AUTO=1 JULIA_CPU_TARGET=generic
export JULIA_NUM_THREADS=1 JULIA_NUM_PRECOMPILE_TASKS=1 OPENBLAS_NUM_THREADS=1
export TMPDIR="$PREFIX/tmp"
export TERMUX_FACTORY_PROJECT="$WORK/project"
export TERMUX_FACTORY_BOOTSTRAP_PROJECT="$WORK/bootstrap"
export TERMUX_FACTORY_ACCEPTANCE="$ROOT/smoke/factory-libraries/acceptance.jl"
export TERMUX_FACTORY_PACKAGE_SET="$ROOT/smoke/factory-libraries/FactorySet.jl"
timeout --signal=TERM --kill-after=30 900 \
	"$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$PREFIX/bin/julia" --compiled-modules=strict --pkgimages=existing \
		--startup-file=no --project="$WORK/project" -e '
using Pkg
include(ENV["TERMUX_FACTORY_PACKAGE_SET"])
Pkg.activate(ENV["TERMUX_FACTORY_BOOTSTRAP_PROJECT"])
FactoryLibrarySet.add!(names=["Tables"])
using Tables
@assert Tables.istable(typeof((a=1, b=2)))
Pkg.activate(ENV["TERMUX_FACTORY_PROJECT"])
FactoryLibrarySet.assert_project()
FactoryLibrarySet.add!()
FactoryLibrarySet.assert_versions()
include(ENV["TERMUX_FACTORY_ACCEPTANCE"])
'

find "$USER_DEPOT/termux/cache" -type f -name '*.installed' -print -quit | grep -q . || {
	echo "Pkg.add did not install a verified Julia cache sidecar" >&2
	exit 4
}
for package in FFTW FFTW_jll oneTBB_jll JSON StaticArrays StatsBase Unitful DataFrames Roots CSV Tables CategoricalArrays DataStructures Distances FiniteDiff Graphs Interpolations PrettyTables QuadGK StableRNGs BenchmarkTools; do
	for extension in ji so; do
		case "$package:$extension" in
			FFTW:ji|FFTW:so|FFTW_jll:ji|FFTW_jll:so|oneTBB_jll:ji|oneTBB_jll:so) ;;
			*:so) continue ;;
		esac
		find "$USER_DEPOT/compiled/v1.12/$package" -type f -name "*.$extension" \
			-print -quit | grep -q . || {
			echo "downloaded cache is missing compiled/$package/*.$extension" >&2
			exit 4
		}
	done
done

echo "BIONIC PKG CACHE: PASS"
