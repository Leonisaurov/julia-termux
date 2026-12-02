#!/usr/bin/env bash
# Build the Julia package-cache sidecar on the Bionic ARM64 runner. The resulting
# Julia images are released separately and fetched by normal Pkg.add; only the
# small Pkg/JLLWrappers bootstrap stays in the Julia base package.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/support/termux/zlib-bionic.sh"
DEB="${1:-}"
CACHE_OUT="${2:-}"
CACHE_RELEASE_TAG="${3:-julia-bionic-factory-preview-20261202-r9}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
PKG_PREFIX_REL=data/data/com.termux/files/usr
TMPBASE="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
[ -d "$TMPBASE" ] && [ -w "$TMPBASE" ] || TMPBASE=/tmp

[ -n "$DEB" ] && [ -f "$DEB" ] || {
	echo "usage: $0 PATH/TO/julia_aarch64.deb [PATH/TO/cache.tar.gz] [release-tag]" >&2
	exit 2
}
[ -n "$CACHE_OUT" ] || CACHE_OUT="${DEB%.deb}-factory-cache-v1.12.6.tar.gz"
[[ "$CACHE_RELEASE_TAG" =~ ^[A-Za-z0-9._-]+$ ]] || {
	echo "invalid cache release tag: $CACHE_RELEASE_TAG" >&2
	exit 2
}
[ -x "$PREFIX/bin/julia" ] && [ -x "$PREFIX/bin/bash" ] || {
	echo "Termux Julia runtime is not installed under $PREFIX" >&2
	exit 3
}
for tool in dpkg-deb find sha256sum tar; do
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
cp "$ROOT/smoke/factory-libraries/Project.toml" "$FACTORY_ENV/Project.toml"

for dir in "$PREFIX/lib/julia" "$PREFIX/lib"; do
	mkdir -p "$dir"
	[ -e "$dir/libm.so" ] || ln -sfn /system/lib64/libm.so "$dir/libm.so"
done

JULIA_MM="$(TMPDIR="$PREFIX/tmp" "$JULIA_BIN" --startup-file=no \
	-e 'print(VERSION.major, ".", VERSION.minor)')"
JULIA_VERSION="$(TMPDIR="$PREFIX/tmp" "$JULIA_BIN" --startup-file=no -e 'print(VERSION)')"
[ "$JULIA_VERSION" = "1.12.6" ] || {
	echo "factory cache is pinned to Julia 1.12.6, found $JULIA_VERSION" >&2
	exit 4
}

# Extract the injected package once. The runner is still using the pre-injection
# install, so mirror the bundle's registry, native artifacts, and overrides into
# its live system depot before Julia resolves or loads the JLL packages.
WORK_ROOT="$WORK/root"
dpkg-deb -R "$DEB" "$WORK_ROOT"
BUNDLED_JULIA="$WORK_ROOT/$PKG_PREFIX_REL/share/julia"
for bundled_path in \
	"$BUNDLED_JULIA/registries/TermuxRegistry/Registry.toml" \
	"$BUNDLED_JULIA/registries/TermuxRegistry/BionicArtifacts.toml" \
	"$BUNDLED_JULIA/artifacts/Overrides.toml" \
	"$BUNDLED_JULIA/termux/artifacts/fftw-bionic/lib/libfftw3.so" \
	"$BUNDLED_JULIA/termux/artifacts/onetbb-bionic/lib/libtbb.so" \
	"$BUNDLED_JULIA/termux/artifacts/$ZLIB_BIONIC_ARTIFACT_DIR/lib/libz.so" \
	"$BUNDLED_JULIA/termux/artifacts/$ZLIB_BIONIC_ARTIFACT_DIR/lib/libz.so.1"; do
	[ -e "$bundled_path" ] || {
		echo "injected factory support is missing from $DEB: $bundled_path" >&2
		exit 4
	}
done
mkdir -p "$FACTORY_DEPOT/artifacts" "$FACTORY_DEPOT/termux/artifacts"
cp -a "$BUNDLED_JULIA/artifacts/Overrides.toml" "$FACTORY_DEPOT/artifacts/Overrides.toml"
cp -a "$BUNDLED_JULIA/termux/artifacts/fftw-bionic" "$FACTORY_DEPOT/termux/artifacts/"
cp -a "$BUNDLED_JULIA/termux/artifacts/onetbb-bionic" "$FACTORY_DEPOT/termux/artifacts/"
cp -a "$BUNDLED_JULIA/termux/artifacts/$ZLIB_BIONIC_ARTIFACT_DIR" "$FACTORY_DEPOT/termux/artifacts/"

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
	JULIA_NUM_THREADS=1 JULIA_NUM_PRECOMPILE_TASKS=1 OPENBLAS_NUM_THREADS=1 \
	"$PREFIX/bin/bash" "$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$JULIA_BIN" --startup-file=no -e '
using Pkg
Pkg.Registry.add("General")
println("temporary General registry: PASS")
'

echo "== precompile the pinned Julia factory package set in the system depot"
timeout --signal=TERM --kill-after=30 900 \
	env JULIA_DEPOT_PATH="$FACTORY_DEPOT:$REGISTRY_DEPOT:$TERMUX_REGISTRY_DEPOT" \
		TMPDIR="$PREFIX/tmp" \
		TERMUX_BIONIC_CACHE_BUILD=1 \
		TERMUX_FACTORY_PACKAGE_SET="$ROOT/smoke/factory-libraries/FactorySet.jl" \
		JULIA_PKG_PRECOMPILE_AUTO=0 JULIA_CPU_TARGET=generic \
		JULIA_NUM_THREADS=1 JULIA_NUM_PRECOMPILE_TASKS=1 OPENBLAS_NUM_THREADS=1 \
	"$PREFIX/bin/bash" "$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$JULIA_BIN" --startup-file=no -e '
using Pkg
include(ENV["TERMUX_FACTORY_PACKAGE_SET"])
factory_env = joinpath(DEPOT_PATH[1], "environments", "termux-factory")
Pkg.activate(factory_env)
Pkg.Registry.status()
FactoryLibrarySet.assert_project(joinpath(factory_env, "Project.toml"))
FactoryLibrarySet.add!()
FactoryLibrarySet.assert_versions()
Pkg.precompile()
println("factory Julia packages precompiled: PASS")
'

echo "== require existing package caches in the factory environment"
timeout --signal=TERM --kill-after=30 180 \
	env JULIA_DEPOT_PATH="$FACTORY_DEPOT:$REGISTRY_DEPOT:$TERMUX_REGISTRY_DEPOT" \
		TMPDIR="$PREFIX/tmp" \
		TERMUX_FACTORY_ACCEPTANCE="$ROOT/smoke/factory-libraries/acceptance.jl" \
		TERMUX_FACTORY_PACKAGE_SET="$ROOT/smoke/factory-libraries/FactorySet.jl" \
		JULIA_CPU_TARGET=generic JULIA_NUM_THREADS=1 JULIA_NUM_PRECOMPILE_TASKS=1 OPENBLAS_NUM_THREADS=1 \
	"$PREFIX/bin/bash" "$ROOT/scripts/tcr" -n 19 -j 1 -m 2560 -r 512 -- \
	"$JULIA_BIN" --compiled-modules=strict --pkgimages=existing \
		--startup-file=no --project="$FACTORY_ENV" -e '
include(ENV["TERMUX_FACTORY_ACCEPTANCE"])
'

for pkg in FFTW FFTW_jll oneTBB_jll JLLWrappers JSON StaticArrays StatsBase Unitful DataFrames Roots CSV Tables CategoricalArrays DataStructures Distances FiniteDiff Graphs Interpolations PrettyTables QuadGK StableRNGs BenchmarkTools; do
	cache_dir="$FACTORY_DEPOT/compiled/v$JULIA_MM/$pkg"
	[ -d "$cache_dir" ] && find "$cache_dir" -type f -name '*.ji' -print -quit | grep -q . || {
		echo "missing precompiled cache for $pkg under $cache_dir" >&2
		exit 4
	}
	case "$pkg" in
		FFTW|FFTW_jll|oneTBB_jll|JLLWrappers) ;;
		*) continue ;;
	esac
	find "$cache_dir" -type f -name '*.so' -print -quit | grep -q . || {
		echo "missing native package image for $pkg under $cache_dir" >&2
		exit 4
	}
done

echo "== package the Julia images for on-demand Pkg downloads"
CACHE_ROOT="$WORK/cache-root"
CACHE_PACKAGES=()
mkdir -p "$CACHE_ROOT/compiled/v$JULIA_MM"
while IFS= read -r package; do
	case "$package" in
		JLLWrappers|Preferences) continue ;;
	esac
	source="$FACTORY_DEPOT/compiled/v$JULIA_MM/$package"
	[ -d "$source" ] && find "$source" -type f -name '*.ji' -print -quit | grep -q . || {
		echo "missing precompiled cache for $package under $source" >&2
		exit 4
	}
	cp -a "$source" "$CACHE_ROOT/compiled/v$JULIA_MM/"
	CACHE_PACKAGES+=("$package")
done < <(find "$FACTORY_DEPOT/packages" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
for required in FFTW FFTW_jll oneTBB_jll JSON StaticArrays StatsBase Unitful DataFrames Roots CSV Tables CategoricalArrays DataStructures Distances FiniteDiff Graphs Interpolations PrettyTables QuadGK StableRNGs BenchmarkTools; do
	[[ " ${CACHE_PACKAGES[*]} " == *" $required "* ]] || {
		echo "factory cache sidecar is missing $required" >&2
		exit 4
	}
done
(( ${#CACHE_PACKAGES[@]} > 0 )) || {
	echo "factory cache sidecar has no Julia package images" >&2
	exit 4
}
{
	printf 'julia_version = "%s"\n' "$JULIA_VERSION"
	printf 'cpu_target = "generic"\n'
	printf 'arch = "aarch64"\n'
	printf 'packages = ['
	separator=""
	for package in "${CACHE_PACKAGES[@]}"; do
		printf '%s"%s"' "$separator" "$package"
		separator=", "
	done
	printf ']\n'
} > "$CACHE_ROOT/TermuxCache.toml"
mkdir -p "$(dirname "$CACHE_OUT")"
tar --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner \
	-czf "$CACHE_OUT" -C "$CACHE_ROOT" .
mkdir -p "$(dirname "$CACHE_OUT")"
CACHE_NAME="$(basename "$CACHE_OUT")"
( cd "$(dirname "$CACHE_OUT")" && sha256sum "$CACHE_NAME" > "$CACHE_NAME.sha256" )
CACHE_SHA256="$(sha256sum "$CACHE_OUT" | cut -d' ' -f1)"
CACHE_URL="https://github.com/Leonisaurov/julia-termux/releases/download/$CACHE_RELEASE_TAG/$CACHE_NAME"
echo "factory Julia cache sidecar: $CACHE_OUT ($CACHE_SHA256)"

# The CI installation uses FFTW/oneTBB overrides only while creating the cache;
# those artifacts move to the sidecar releases. Zlib remains a symlink to the
# Termux runtime dependency, so CSV/CodecZlib can use Zlib_jll without another
# bundled copy of the native library.
ARTIFACTS="$FACTORY_DEPOT/artifacts"
if [ -d "$ARTIFACTS" ]; then
	find "$ARTIFACTS" -mindepth 1 -maxdepth 1 -type d -exec rm -rf {} +
fi

DEST="$BUNDLED_JULIA"
mkdir -p "$DEST/packages" "$DEST/compiled/v$JULIA_MM" "$DEST/environments"
cp -a "$FACTORY_DEPOT/packages/." "$DEST/packages/"
cp -a "$FACTORY_DEPOT/compiled/v$JULIA_MM/." "$DEST/compiled/v$JULIA_MM/"
cp -a "$FACTORY_ENV" "$DEST/environments/"

CATALOG="$DEST/registries/TermuxRegistry/BionicArtifacts.toml"
[ -s "$CATALOG" ] || {
	echo "Bionic artifact catalog is missing from the staged package" >&2
	exit 4
}
CATALOG_TMP="$CATALOG.tmp"
awk -v url="$CACHE_URL" -v sha="$CACHE_SHA256" '
	/^\[cache\]$/ { in_cache=1; print; next }
	/^\[/ { in_cache=0 }
	in_cache && /^url = ""$/ { print "url = \"" url "\""; url_seen=1; next }
	in_cache && /^sha256 = ""$/ { print "sha256 = \"" sha "\""; sha_seen=1; next }
	{ print }
	END { if (!url_seen || !sha_seen) exit 1 }
' "$CATALOG" > "$CATALOG_TMP" || {
	echo "could not pin the factory cache release in BionicArtifacts.toml" >&2
	exit 4
}
mv "$CATALOG_TMP" "$CATALOG"
grep -Fq "url = \"$CACHE_URL\"" "$CATALOG" || {
	echo "Bionic artifact catalog does not point to the generated cache release" >&2
	exit 4
}
grep -Fq "sha256 = \"$CACHE_SHA256\"" "$CATALOG" || {
	echo "Bionic artifact catalog does not pin the generated cache SHA256" >&2
	exit 4
}

# Keep the JLLWrappers Bionic fallback and its Preferences dependency in the
# base. All optional factory packages and their cache images move to the sidecar.
for package_dir in "$DEST/packages"/*; do
	[ -d "$package_dir" ] || continue
	case "$(basename "$package_dir")" in
		JLLWrappers|Preferences) ;;
		*) rm -rf "$package_dir" ;;
	esac
done
for package in "${CACHE_PACKAGES[@]}"; do
	rm -rf "$DEST/compiled/v$JULIA_MM/$package"
done
rm -rf "$DEST/environments/termux-factory"
cat > "$DEST/artifacts/Overrides.toml" <<EOF
${ZLIB_BIONIC_TREE_SHA1} = "/data/data/com.termux/files/usr/share/julia/termux/artifacts/${ZLIB_BIONIC_ARTIFACT_DIR}"

[83775a58-1f1d-513f-b197-d71354ab007a]
Zlib = "/data/data/com.termux/files/usr/share/julia/termux/artifacts/${ZLIB_BIONIC_ARTIFACT_DIR}"
EOF
rm -rf "$DEST/termux/artifacts/fftw-bionic" "$DEST/termux/artifacts/onetbb-bionic"
rmdir "$DEST/termux/artifacts" 2>/dev/null || true
rm -f "$DEST/termux/factory-support-v1"
cat > "$DEST/termux/factory-support-v2" <<EOF
TermuxRegistry: Bionic JLL artifact and Julia cache catalog
Pkg: downloads pinned Bionic artifacts and strict Julia cache sidecars before auto-precompile
Julia: $JULIA_VERSION, aarch64, JULIA_CPU_TARGET=generic
Factory cache: $CACHE_URL
Factory cache SHA256: $CACHE_SHA256
Zlib_jll aarch64-linux-gnu hash redirect: $ZLIB_BIONIC_TREE_SHA1
EOF

CONTROL="$WORK_ROOT/DEBIAN/control"
sed -i -E 's/^Depends: libtbb,[[:space:]]*/Depends: /; s/,[[:space:]]*libtbb([[:space:]]|$)/\1/' \
	"$CONTROL" || {
	echo "could not remove the factory-only libtbb dependency" >&2
	exit 5
}
if grep -q '^Depends:.*libtbb' "$CONTROL"; then
	echo "factory-only libtbb dependency remains in the Julia base package" >&2
	exit 5
fi

# Termux installs as the app user. dpkg extracts each file as *.dpkg-new, applies
# its archived mode, then reopens it for fsync. Read-only Julia cache files make
# that reopen fail with EACCES in a rootless install, so preserve owner write on
# files and directories inside the bundled depot.
find "$DEST" -type d -exec chmod u+rwx {} +
find "$DEST" -type f -exec chmod u+w {} +

INSTALLED_SIZE="$(du -sk "$WORK_ROOT/data" | awk '{print $1}')"
sed -i "s/^Installed-Size: .*/Installed-Size: $INSTALLED_SIZE/" \
	"$WORK_ROOT/DEBIAN/control" || {
	echo "could not update Installed-Size in $DEB" >&2
	exit 5
}
dpkg-deb --build --root-owner-group "$WORK_ROOT" "$WORK/precompiled.deb" >/dev/null
mv "$WORK/precompiled.deb" "$DEB"

echo "factory Julia cache sidecar created at $CACHE_OUT"
echo "factory Julia package images moved out of $DEB"
dpkg-deb --field "$DEB" Package Version Installed-Size
