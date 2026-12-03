#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# install-deps.sh - instala las dependencias declaradas por la receta de Julia
# en el Termux del usuario. En CI, termux-packages instala su propio cierre.

TERMUX_PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
TERMUX_ARCH="${TERMUX_ARCH:-$(dpkg --print-architecture)}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

source "$REPO_ROOT/packages/julia/build.sh"
mapfile -t DEPS < <(
	printf '%s\n%s\n' "$TERMUX_PKG_DEPENDS" "$TERMUX_PKG_BUILD_DEPENDS" |
	tr ',' '\n' |
	sed 's/^ *//; s/ *$//; s/[<>(].*$//; s/\*.*$//' |
	grep -v '^$' |
	sort -u
)

echo "=== Installing Termux dependencies for Julia build ==="
echo "Termux architecture: $TERMUX_ARCH"
if [ "$TERMUX_JULIA_USE_SYSTEM_SUITESPARSE" = 0 ]; then
	echo "SuiteSparse will be built from Julia's pinned sources on this architecture."
fi

command -v pkg >/dev/null 2>&1 || {
  echo "ERROR: pkg no está disponible; ejecute este script dentro de Termux." >&2
  exit 1
}
pkg update
pkg install -y "${DEPS[@]}"

echo "=== Dependencies installed ==="
echo "Termux prefix: $TERMUX_PREFIX"
ls -la "$TERMUX_PREFIX/lib/libLLVM"* 2>/dev/null || echo "No LLVM libs found"
