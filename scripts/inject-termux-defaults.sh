#!/usr/bin/env bash
# Add the bionic package defaults to the distributable .deb without changing
# the expensive Julia build artifact or its cache key.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/support/termux/zlib-bionic.sh"
DEB="${1:-}"
[ -n "$DEB" ] && [ -f "$DEB" ] || {
	echo "usage: $0 PATH/TO/julia_aarch64.deb" >&2
	exit 2
}

for tool in curl dpkg-deb patch sha256sum tar; do
	command -v "$tool" >/dev/null 2>&1 || {
		echo "required command not found: $tool" >&2
		exit 3
	}
done

FFTW_URL="https://github.com/Leonisaurov/julia-termux/releases/download/fftw-bionic/fftw-bionic-3.3.11-aarch64.tar.gz"
FFTW_SHA256="3c3e8f5081a111befb7f68d46e9aa1f8dd8168cde43d35f64bb62a4918907ec0"
ONETBB_URL="https://github.com/Leonisaurov/julia-termux/releases/download/onetbb-bionic/onetbb-bionic-2023.1.0-aarch64.tar.gz"
ONETBB_SHA256="2cd5da3d91cac690a05bb15cb431df80ec988c436aef91506978fa3234cbc2f0"
PREFIX_REL="data/data/com.termux/files/usr"
TMPBASE="${TMPDIR:-/tmp}"
[ -d "$TMPBASE" ] && [ -w "$TMPBASE" ] || TMPBASE=/tmp
WORK="$(mktemp -d "$TMPBASE/julia-termux-defaults.XXXXXX")"
trap 'rm -r "$WORK"' EXIT

dpkg-deb -R "$DEB" "$WORK/root"
PKG_PREFIX="$WORK/root/$PREFIX_REL"
TERMUX_PREFIX="/data/data/com.termux/files/usr"
REGISTRY="$PKG_PREFIX/share/julia/registries/TermuxRegistry"
STDLIB="$PKG_PREFIX/share/julia/stdlib/v1.12"
ARTIFACT="$PKG_PREFIX/share/julia/termux/artifacts/fftw-bionic"
INSTALLED_ARTIFACT="$TERMUX_PREFIX/share/julia/termux/artifacts/fftw-bionic"
ONETBB_ARTIFACT="$PKG_PREFIX/share/julia/termux/artifacts/onetbb-bionic"
INSTALLED_ONETBB="$TERMUX_PREFIX/share/julia/termux/artifacts/onetbb-bionic"
ZLIB_ARTIFACT="$PKG_PREFIX/share/julia/termux/artifacts/$ZLIB_BIONIC_ARTIFACT_DIR"
INSTALLED_ZLIB="$TERMUX_PREFIX/share/julia/termux/artifacts/$ZLIB_BIONIC_ARTIFACT_DIR"
OVERRIDES="$PKG_PREFIX/share/julia/artifacts/Overrides.toml"
CONTROL="$WORK/root/DEBIAN/control"

[ -d "$STDLIB/Pkg/src/Registry" ] || {
	echo "Pkg 1.12 sources are missing from the package" >&2
	exit 4
}
grep -Fq 'pkg_uuid' "$STDLIB/Pkg/src/Operations.jl" || {
	echo "Pkg artifact UUID patch is missing from the package" >&2
	exit 4
}

mkdir -p "$(dirname "$REGISTRY")"
mkdir -p "$REGISTRY"
cp -a "$ROOT/support/termux/TermuxRegistry/." "$REGISTRY/"
[ -s "$REGISTRY/BionicArtifacts.toml" ] || {
	echo "Termux Bionic artifact catalog is missing from the source registry" >&2
	exit 4
}

PKG_OPERATIONS="$STDLIB/Pkg/src/Operations.jl"
PKG_BIONIC_HELPER="$STDLIB/Pkg/src/TermuxBionicArtifacts.jl"
cp "$ROOT/support/termux/TermuxBionicArtifacts.jl" "$PKG_BIONIC_HELPER"
[ -s "$PKG_BIONIC_HELPER" ] || {
	echo "Termux Bionic Pkg helper could not be staged into the package" >&2
	exit 4
}
if ! grep -Fq 'termux_install_bionic_resources(pkg_root, pkg_uuid, platform)' "$PKG_OPERATIONS"; then
	patch -p1 -d "$STDLIB" --dry-run \
		-i "$ROOT/support/termux/Pkg-BionicArtifacts.jl.patch" >/dev/null
	patch -p1 -d "$STDLIB" \
		-i "$ROOT/support/termux/Pkg-BionicArtifacts.jl.patch" >/dev/null
fi
grep -Fq 'include("TermuxBionicArtifacts.jl")' "$PKG_OPERATIONS" || {
	echo "Termux Bionic Pkg hook was not installed" >&2
	exit 4
}

REGISTRY_SOURCE="$STDLIB/Pkg/src/Registry/Registry.jl"
if ! grep -Fq 'has_termux_registry = UUID("70019412-ac2a-4944-9467-8a4b5a4e6500") in installed_uuids' "$REGISTRY_SOURCE"; then
	patch -p1 -d "$STDLIB" --dry-run \
		-i "$ROOT/support/termux/Pkg-Registry.jl.patch" >/dev/null
	patch -p1 -d "$STDLIB" \
		-i "$ROOT/support/termux/Pkg-Registry.jl.patch" >/dev/null
fi

mkdir -p "$(dirname "$ARTIFACT")"
if [ ! -f "$ARTIFACT/lib/libfftw3.so" ]; then
	curl --fail --location --retry 3 --output "$WORK/fftw-bionic.tar.gz" "$FFTW_URL"
	echo "$FFTW_SHA256  $WORK/fftw-bionic.tar.gz" | sha256sum -c -
	tar -xzf "$WORK/fftw-bionic.tar.gz" -C "$(dirname "$ARTIFACT")" --no-same-owner
fi
[ -f "$ARTIFACT/lib/libfftw3.so" ] && [ -f "$ARTIFACT/lib/libfftw3f.so" ] || {
	echo "FFTW bionic artifact did not unpack to the expected layout" >&2
	exit 5
}

# Use the already-published Bionic oneTBB build while the factory caches are
# created. The binary and cache are removed from the Julia base after CI has
# produced their Pkg-downloadable sidecars.
mkdir -p "$(dirname "$ONETBB_ARTIFACT")"
if [ ! -f "$ONETBB_ARTIFACT/lib/libtbb.so" ]; then
	curl --fail --location --retry 3 --output "$WORK/onetbb-bionic.tar.gz" "$ONETBB_URL"
	echo "$ONETBB_SHA256  $WORK/onetbb-bionic.tar.gz" | sha256sum -c -
	tar -xzf "$WORK/onetbb-bionic.tar.gz" -C "$(dirname "$ONETBB_ARTIFACT")" --no-same-owner
fi
for product in libtbb.so libtbbmalloc.so libtbbmalloc_proxy.so; do
	[ -s "$ONETBB_ARTIFACT/lib/$product" ] || {
		echo "oneTBB Bionic artifact is missing $product" >&2
		exit 5
	}
done

# Zlib_jll has no Android artifact in General. Julia's Termux runtime already
# depends on zlib, so expose the installed Termux products through a tiny
# artifact-shaped directory instead of building or bundling another copy.
mkdir -p "$ZLIB_ARTIFACT/lib"
for product in libz.so libz.so.1; do
	[ -e "$TERMUX_PREFIX/lib/$product" ] || {
		echo "Termux zlib is missing $TERMUX_PREFIX/lib/$product" >&2
		exit 5
	}
	ln -sfn "$TERMUX_PREFIX/lib/$product" "$ZLIB_ARTIFACT/lib/$product"
done

mkdir -p "$(dirname "$OVERRIDES")"
if [ -f "$OVERRIDES" ]; then
	if grep -Fq '[f5851436-0d7a-5f13-b9de-f02708fd171a]' "$OVERRIDES"; then
		grep -Fq "FFTW = \"$INSTALLED_ARTIFACT\"" "$OVERRIDES" || {
			echo "conflicting FFTW_jll override already exists in $OVERRIDES" >&2
			exit 6
		}
	else
		cat >> "$OVERRIDES" <<EOF

[f5851436-0d7a-5f13-b9de-f02708fd171a]
FFTW = "$INSTALLED_ARTIFACT"
EOF
	fi
else
	cat > "$OVERRIDES" <<EOF
[f5851436-0d7a-5f13-b9de-f02708fd171a]
FFTW = "$INSTALLED_ARTIFACT"
EOF
fi

if grep -Fq '[1317d2d5-d96f-522e-a858-c73665f53c3e]' "$OVERRIDES"; then
	grep -Fq "oneTBB = \"$INSTALLED_ONETBB\"" "$OVERRIDES" || {
		echo "conflicting oneTBB_jll override already exists in $OVERRIDES" >&2
		exit 6
	}
else
	cat >> "$OVERRIDES" <<EOF

[1317d2d5-d96f-522e-a858-c73665f53c3e]
oneTBB = "$INSTALLED_ONETBB"
EOF
fi

if grep -Fq '[83775a58-1f1d-513f-b197-d71354ab007a]' "$OVERRIDES"; then
	grep -Fq "Zlib = \"$INSTALLED_ZLIB\"" "$OVERRIDES" || {
		echo "conflicting Zlib_jll override already exists in $OVERRIDES" >&2
		exit 6
	}
else
	cat >> "$OVERRIDES" <<EOF

[83775a58-1f1d-513f-b197-d71354ab007a]
Zlib = "$INSTALLED_ZLIB"
EOF
fi

# The Android host does not match Zlib_jll's upstream glibc artifact selector.
# The Bionic JLLWrappers fallback uses the aarch64-linux-gnu wrapper, whose
# artifact tree hash is pinned here; a hash-level redirect works even if that
# wrapper does not pass Zlib_jll's UUID into the artifact lookup.
if grep -Fq "$ZLIB_BIONIC_TREE_SHA1 = \"$INSTALLED_ZLIB\"" "$OVERRIDES"; then
	:
elif grep -Fq "$ZLIB_BIONIC_TREE_SHA1 = " "$OVERRIDES"; then
	echo "conflicting Zlib_jll artifact hash override already exists in $OVERRIDES" >&2
	exit 6
else
	{
		printf '%s = "%s"\n\n' "$ZLIB_BIONIC_TREE_SHA1" "$INSTALLED_ZLIB"
		cat "$OVERRIDES"
	} > "$WORK/Overrides.toml"
	mv "$WORK/Overrides.toml" "$OVERRIDES"
fi

mkdir -p "$PKG_PREFIX/share/julia/termux"
cat > "$PKG_PREFIX/share/julia/termux/factory-support-v1" <<EOF
TermuxRegistry: bundled bionic JLLWrappers fallback
Pkg: fetch General automatically when only TermuxRegistry is installed
FFTW: $FFTW_SHA256
oneTBB: $ONETBB_SHA256
Zlib_jll: Termux zlib through $INSTALLED_ZLIB
EOF

INSTALLED_SIZE="$(du -sk "$WORK/root/data" | awk '{print $1}')"
grep -q '^Installed-Size:' "$WORK/root/DEBIAN/control" || {
	echo "package control file has no Installed-Size field" >&2
	exit 7
}
sed -i "s/^Installed-Size: .*/Installed-Size: $INSTALLED_SIZE/" \
	"$WORK/root/DEBIAN/control" || {
	echo "could not update Installed-Size in the package control file" >&2
	exit 7
}
dpkg-deb --build --root-owner-group "$WORK/root" "$WORK/factory.deb" >/dev/null
mv "$WORK/factory.deb" "$DEB"

echo "factory defaults injected into $DEB"
dpkg-deb --field "$DEB" Package Version Installed-Size
