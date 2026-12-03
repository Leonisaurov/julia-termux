#!/usr/bin/env bash
# Resolve every package dependency declared by the Julia recipe against a single
# Termux architecture index. This is a cheap availability check, not an ABI or
# runtime test and not a Julia build.
set -euo pipefail

ARCH="${1:?usage: architecture-dependency-preflight.sh <arch> <Packages index>}"
INDEX="${2:?usage: architecture-dependency-preflight.sh <arch> <Packages index>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RECIPE="$ROOT/packages/julia/build.sh"
case "$ARCH" in
	aarch64|arm|i686|x86_64) ;;
	*) echo "unsupported Termux architecture: $ARCH" >&2; exit 2 ;;
esac
[ -s "$INDEX" ] || { echo "Termux Packages index is empty: $INDEX" >&2; exit 2; }

recipe_deps=$(TERMUX_ARCH="$ARCH" bash -c '
	set -e
	source "$1"
	printf "%s\n%s\n" "${TERMUX_PKG_DEPENDS:-}" "${TERMUX_PKG_BUILD_DEPENDS:-}"
' _ "$RECIPE")
mapfile -t roots < <(printf '%s\n' "$recipe_deps" | tr ',' '\n' |
	sed 's/^ *//; s/ *$//; s/[<>(].*$//; s/\*.*$//' | grep -v '^$' | sort -u)
[ "${#roots[@]}" -gt 0 ] || { echo "recipe declares no package roots" >&2; exit 1; }

printf 'architecture: %s\n' "$ARCH"
printf 'declared roots: %s\n' "${roots[*]}"
lock=$(python3 "$ROOT/.github/scripts/termux-closure-resolver.py" \
	--no-default-roots --with-sha256 "$INDEX" "${roots[@]}")
count=$(printf '%s\n' "$lock" | wc -l | tr -d ' ')
printf 'PASS  %s packages resolve for Termux %s\n' "$count" "$ARCH"
