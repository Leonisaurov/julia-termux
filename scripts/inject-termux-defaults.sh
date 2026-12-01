#!/usr/bin/env bash
# Add the bionic package defaults to the distributable .deb without changing
# the expensive Julia build artifact or its cache key.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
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

# Termux already ships the same oneTBB ABI in its libtbb package. Keep the JLL's
# expected sonames as tiny path adapters; the actual ELF files are installed by
# Termux's package manager and are declared below as a runtime dependency.
if [ -e "$ONETBB_ARTIFACT" ] || [ -L "$ONETBB_ARTIFACT" ]; then
	rm -rf "$ONETBB_ARTIFACT"
fi
mkdir -p "$ONETBB_ARTIFACT/lib"
for pair in \
	libtbb.so:libtbb.so \
	libtbb.so.12:libtbb.so \
	libtbbmalloc.so:libtbbmalloc.so \
	libtbbmalloc.so.2:libtbbmalloc.so \
	libtbbmalloc_proxy.so:libtbbmalloc_proxy.so \
	libtbbmalloc_proxy.so.2:libtbbmalloc_proxy.so; do
	product="${pair%%:*}"
	termux_lib="${pair#*:}"
	ln -s "$TERMUX_PREFIX/lib/$termux_lib" "$ONETBB_ARTIFACT/lib/$product"
	[ -L "$ONETBB_ARTIFACT/lib/$product" ] || {
		echo "could not create oneTBB adapter for $product" >&2
		exit 5
	}
done

# `TERMUX_PKG_DEPENDS` is intentionally not changed here: this factory-only
# dependency is added after the expensive Julia build, so it doesn't invalidate
# the compiled package cache. Keep it in the final .deb metadata and therefore
# in the pacman conversion too.
if ! dpkg-deb --field "$DEB" Depends | tr ',' '\n' | sed 's/^[[:space:]]*//' | \
	grep -Eq '^libtbb([[:space:]()]|$)'; then
	if grep -q '^Depends:' "$CONTROL"; then
		sed -i 's/^Depends:[[:space:]]*/Depends: libtbb, /' "$CONTROL" || {
			echo "could not add the libtbb runtime dependency" >&2
			exit 7
		}
	else
		printf 'Depends: libtbb\n' >> "$CONTROL"
	fi
fi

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

mkdir -p "$PKG_PREFIX/share/julia/termux"
cat > "$PKG_PREFIX/share/julia/termux/factory-support-v1" <<EOF
TermuxRegistry: bundled bionic JLLWrappers fallback
Pkg: fetch General automatically when only TermuxRegistry is installed
FFTW: $FFTW_SHA256
oneTBB: Termux libtbb package, with JLL product and soname adapters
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
