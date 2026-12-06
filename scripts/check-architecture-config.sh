#!/usr/bin/env bash
# Fast, compile-free check of Julia's target triplets and architecture-dependent
# Termux runtime dependencies. The package build and CI closure preflight share
# packages/julia/build.sh as their source of truth.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RECIPE="$ROOT/packages/julia/build.sh"
fail=0

while IFS=' ' read -r arch triplet suite_mode suite_dep; do
	[ -n "$arch" ] || continue
	props=$(TERMUX_ARCH="$arch" bash -c '
		set -e
		source "$1"
		printf "%s\n%s\n%s\n" "$BUILD_TRIPLET_OVERRIDE" \
			"$TERMUX_JULIA_USE_SYSTEM_SUITESPARSE" "$TERMUX_PKG_DEPENDS"
	' _ "$RECIPE")
	actual_triplet=$(printf '%s\n' "$props" | sed -n '1p')
	actual_suite=$(printf '%s\n' "$props" | sed -n '2p')
	actual_deps=$(printf '%s\n' "$props" | sed -n '3p')
	case ", $actual_deps," in
		*,\ libandroid-utimes,*) ;;
		*)
			printf 'FAIL  %-8s runtime dependencies omit libandroid-utimes\n' "$arch"
			fail=1
			continue
			;;
	esac
	if [ "$actual_triplet" != "BB_TRIPLET_LIBGFORTRAN_CXXABI=$triplet" ]; then
		printf 'FAIL  %-8s triplet is %s\n' "$arch" "$actual_triplet"
		fail=1
	elif [ "$actual_suite" != "$suite_mode" ]; then
		printf 'FAIL  %-8s USE_SYSTEM_LIBSUITESPARSE=%s (expected %s)\n' \
			"$arch" "$actual_suite" "$suite_mode"
		fail=1
	else
		dependency_present=no
		case ", $actual_deps," in
			*", suitesparse,"*) dependency_present=yes ;;
		esac
		if [ "$dependency_present" != "$suite_dep" ]; then
			printf 'FAIL  %-8s SuiteSparse dependency is %s (expected %s)\n' \
				"$arch" "$dependency_present" "$suite_dep"
			fail=1
		else
			if [ "$suite_mode" = 1 ]; then suite_label=Termux; else suite_label=bundled; fi
			printf 'PASS  %-8s %s; SuiteSparse %s; libandroid-utimes runtime present\n' \
				"$arch" "$triplet" "$suite_label"
		fi
	fi
done <<'EOF'
aarch64 aarch64-linux-android-cxx11 1 yes
x86_64 x86_64-linux-android-cxx11 1 yes
i686 i686-linux-android-cxx11 0 no
arm armv7l-linux-androideabi-cxx11 0 no
EOF

if [ "$fail" -ne 0 ]; then
	exit 1
fi
echo 'TERMUX ARCHITECTURE CONFIG: PASS'
