#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
JULIA_BIN="${JULIA:-$PREFIX/bin/julia}"
FACTORY_DEPOT="$PREFIX/share/julia"
FACTORY_ENV="$FACTORY_DEPOT/environments/termux-factory"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

for path in \
	"$JULIA_BIN" \
	"$FACTORY_ENV/Project.toml" \
	"$FACTORY_ENV/Manifest.toml"; do
	[ -e "$path" ] || {
		echo "missing r6 factory file: $path" >&2
		exit 2
	}
done

mkdir -p "$PREFIX/tmp"
WORK="$(mktemp -d "$PREFIX/tmp/factory-libraries.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/project" "$WORK/empty-depot"
cp "$FACTORY_ENV/Project.toml" "$FACTORY_ENV/Manifest.toml" "$WORK/project/"

echo "== Julia factory libraries: strict cache-only run"
env \
	JULIA_DEPOT_PATH="$WORK/empty-depot:$FACTORY_DEPOT" \
	JULIA_PKG_OFFLINE=true \
	JULIA_PKG_PRECOMPILE_AUTO=0 \
	JULIA_CPU_TARGET=generic \
	JULIA_NUM_THREADS=1 \
	OPENBLAS_NUM_THREADS=1 \
	TMPDIR="$PREFIX/tmp" \
	"$JULIA_BIN" \
		--startup-file=no \
		--project="$WORK/project" \
		--compiled-modules=strict \
		--pkgimages=existing \
		"$SCRIPT_DIR/acceptance.jl"

if find "$WORK/empty-depot/compiled" -type f \
	\( -name '*.ji' -o -name '*.so' \) -print -quit 2>/dev/null | grep -q .; then
	echo "FAIL: Julia wrote a compiled package image into the fresh depot" >&2
	exit 1
fi

echo "PASS: no compiled package images were generated in the fresh depot"
