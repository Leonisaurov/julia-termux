#!/data/data/com.termux/files/usr/bin/bash
# Static gate for packages/<pkg>/build.sh: replays the patch stage, the
# endianness decision the patched tree makes, the configure stage, Julia's own
# Make.inc parse and the library lookups base/Makefile will ask the loader to
# do - against the real upstream tarball WITHOUT compiling anything.
#
# Why this exists: a *.patch that no longer matches upstream silently produces a
# `.rej` and a half-patched tree, a USE_SYSTEM_* flag pointing at a library
# Termux does not ship only fails ~70 minutes into a CI build, and a loader that
# cannot resolve a soname fails inside julia-base after LLVM is already built.
# All of it is answerable in seconds from the tarball and $PREFIX, so CI is not
# allowed to start until it is.
#
# Usage: bash scripts/rehearse-recipe.sh [package]      (default: julia)
#   REHEARSAL_KEEP=1  leave the workdir in place for inspection
#   REHEARSAL_CACHE=...  where the source tarball is cached
#                     (default $PREFIX/tmp/<pkg>-rehearse-cache)
#   REHEARSAL_SKIP_DOWNLOAD=1  fail instead of fetching the tarball
#   REHEARSAL_LIBS_OUT=file  also write the sonames base/Makefile will ask the
#                     loader for, one per line (the build job probes that list)
set -uo pipefail

PKG="${1:-julia}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REHEARSAL_ARCH="${REHEARSAL_ARCH:-aarch64}"
RECIPE="$REPO_ROOT/packages/$PKG/build.sh"
[ -f "$RECIPE" ] || { echo "no recipe at $RECIPE" >&2; exit 2; }

case "$REHEARSAL_ARCH" in
	aarch64) REHEARSAL_ARCH_BITS=64; REHEARSAL_HOST_PLATFORM=aarch64-linux-android ;;
	x86_64) REHEARSAL_ARCH_BITS=64; REHEARSAL_HOST_PLATFORM=x86_64-linux-android ;;
	i686) REHEARSAL_ARCH_BITS=32; REHEARSAL_HOST_PLATFORM=i686-linux-android ;;
	arm) REHEARSAL_ARCH_BITS=32; REHEARSAL_HOST_PLATFORM=armv7l-linux-androideabi ;;
	*) echo "unsupported rehearsal architecture: $REHEARSAL_ARCH" >&2; exit 2 ;;
esac

CACHE_DIR="${REHEARSAL_CACHE:-$PREFIX/tmp/$PKG-rehearse-cache}"
KEEP="${REHEARSAL_KEEP:-0}"
WORK="$(mktemp -d "$PREFIX/tmp/$PKG-rehearse.XXXXXX")"
cleanup() {
	if [ "$KEEP" = 1 ]; then
		echo "# workdir kept at $WORK"
	else
		rm -rf "$WORK"
	fi
}
trap cleanup EXIT

mkdir -p "$CACHE_DIR"

recipe_var() { grep -m1 "^$1=" "$RECIPE" | cut -d= -f2- | tr -d '\r'; }
VERSION="$(recipe_var TERMUX_PKG_VERSION)"
SRCURL="$(recipe_var TERMUX_PKG_SRCURL)"
SHA256="$(recipe_var TERMUX_PKG_SHA256)"
[ -n "$VERSION" ] && [ -n "$SRCURL" ] || { echo "cannot read TERMUX_PKG_VERSION/TERMUX_PKG_SRCURL" >&2; exit 2; }
SRCURL="${SRCURL//\$\{TERMUX_PKG_VERSION\}/$VERSION}"
TARBALL="$CACHE_DIR/$(basename "${SRCURL%%\?*}")"

echo "== package=$PKG version=$VERSION arch=$REHEARSAL_ARCH"
echo "== srcurl=$SRCURL"

if [ ! -f "$TARBALL" ]; then
	if [ "${REHEARSAL_SKIP_DOWNLOAD:-0}" = 1 ]; then
		echo "FAIL  no cached tarball at $TARBALL and REHEARSAL_SKIP_DOWNLOAD=1"
		exit 3
	fi
	echo "== downloading source tarball (sources only, no compilation)"
	curl --fail --location --retry 3 -o "$TARBALL.part" "$SRCURL" || { echo "download failed" >&2; exit 3; }
	mv "$TARBALL.part" "$TARBALL"
fi
if [ -n "$SHA256" ]; then
	if sha256sum "$TARBALL" | grep -q "^$SHA256 "; then
		echo "PASS  sha256 matches the recipe pin"
	else
		echo "FAIL  sha256 mismatch: expected $SHA256, got $(sha256sum "$TARBALL" | cut -d' ' -f1)"
		exit 4
	fi
else
	echo "WARN  TERMUX_PKG_SHA256 empty in the recipe"
fi

SRCDIR="$WORK/src"
mkdir -p "$SRCDIR"
tar -xf "$TARBALL" -C "$SRCDIR" || { echo "extract failed" >&2; exit 3; }
SRCDIR="$(find "$SRCDIR" -mindepth 1 -maxdepth 1 -type d | head -1)"
echo "== source tree: $(basename "$SRCDIR")"

# ---- replay termux_step_patch_package() ----
# Same file selection (maxdepth 1, *.patch), same @TOKEN@ substitution, same
# `patch -p1`.  Deliberately NOT --silent: a patch that fails must be named.
# Values mirror the on-device Termux environment; a recipe whose patches use a
# token we do not substitute would apply garbage, so the token list is checked.
TOKENS="TERMUX_APP_PACKAGE TERMUX_BASE_DIR TERMUX_CACHE_DIR TERMUX_HOME TERMUX_PREFIX TERMUX_PREFIX_CLASSICAL TERMUX_ENV__S_TERMUX TERMUX_ENV__S_TERMUX_APP TERMUX_ENV__S_TERMUX_API_APP TERMUX_ENV__S_TERMUX_ROOTFS TERMUX_ENV__S_TERMUX_EXEC"
# TERMUX_PREFIX resolves to the real prefix: the point of the rehearsal is to
# catch a substituted patch text that no longer matches upstream.
sed_cmd=""
for tok in $TOKENS; do
	case "$tok" in
		TERMUX_APP_PACKAGE) val=com.termux ;;
		TERMUX_BASE_DIR|TERMUX_PREFIX|TERMUX_PREFIX_CLASSICAL) val="$PREFIX" ;;
		TERMUX_CACHE_DIR) val="$PREFIX/lib" ;;
		TERMUX_HOME) val="${TERMUX_ANDROID_HOME:-$HOME}" ;;
		*) val="" ;;
	esac
	sed_cmd="$sed_cmd -e s%@$tok@%$val%g"
done

echo
echo "===== patch stage report ====="
patch_fail=0
applied_count=0
for patch in $(find "$REPO_ROOT/packages/$PKG" -mindepth 1 -maxdepth 1 \
	-name '*.patch' -o -name '*.patch'"$REHEARSAL_ARCH_BITS" | sort); do
	name="$(basename "$patch")"
	if grep -q '@TERMUX[A-Z_]*@' "$patch"; then
		subst_note=" (tokens substituted)"
	else
		subst_note=""
	fi
	if (cd "$SRCDIR" && eval "sed $sed_cmd" "\"$patch\"" | patch -p1 -f --dry-run > "$WORK/dry.txt" 2>&1); then
		if (cd "$SRCDIR" && eval "sed $sed_cmd" "\"$patch\"" | patch -p1 -f > "$WORK/apply.txt" 2>&1); then
			printf 'APPLY %-46s ok%s\n' "$name" "$subst_note"
			applied_count=$((applied_count + 1))
		else
			printf 'FAIL  %-46s applied cleanly in dry-run but not for real\n' "$name"
			sed 's/^/        /' "$WORK/apply.txt"
			patch_fail=$((patch_fail + 1))
		fi
	else
		printf 'FAIL  %-46s does not apply\n' "$name"
		grep -E 'hunk|Reversed|does not apply|malformed|can.t find|No such file' "$WORK/dry.txt" \
			| head -6 | sed 's/^/        /'
		patch_fail=$((patch_fail + 1))
	fi
done
echo "-- $applied_count patch file(s) applied against $(basename "$SRCDIR") --"

# libdl.dllist() is used by BinaryPlatforms to detect compiler runtimes during
# Base sysimage construction. Android Bionic permits dlpi_name == NULL for the
# main executable; Julia 1.12.6's upstream callback passed that pointer straight
# to unsafe_string(), which aborts bootstrap with "cannot convert NULL to string".
echo
echo "===== Bionic dl_iterate_phdr null-name handling ====="
if grep -Eq 'di\.name[[:space:]]*==[[:space:]]*C_NULL.*unsafe_string\(di\.name\)' \
	"$SRCDIR/base/libdl.jl"; then
	echo "PASS  libdl callback handles a NULL dlpi_name before unsafe_string"
else
	echo "FAIL  libdl callback still passes a possibly NULL dlpi_name to unsafe_string"
	patch_fail=$((patch_fail + 1))
fi

if [ "${REHEARSAL_ARCH:-}" = arm ]; then
	echo
	echo "===== ARMv7 IEEE and fast min/max lowering ====="
	arm_compiler_arch=$("$PREFIX/bin/clang" -dumpmachine 2>/dev/null | cut -d- -f1)
	if [ "$arm_compiler_arch" = armv7a ] && \
		grep -Fq '@static if Sys.ARCH !== :armv7a && Sys.ARCH !== :armv7l' "$SRCDIR/base/math.jl" && \
		grep -Fq 'min(x::T, y::T) where {T<:AbstractFloat}' "$SRCDIR/base/math.jl" && \
		grep -Fq 'max(x::T, y::T) where {T<:AbstractFloat}' "$SRCDIR/base/math.jl" && \
		grep -Fq 'return min_float(x, y)' "$SRCDIR/base/math.jl" && \
		grep -Fq 'return max_float(x, y)' "$SRCDIR/base/math.jl" && \
		grep -Fq '@static if Sys.ARCH !== :armv7a && Sys.ARCH !== :armv7l' "$SRCDIR/base/fastmath.jl" && \
		grep -Fq 'max_fast(x::T, y::T) where {T<:FloatTypes} = Base.max(x, y)' "$SRCDIR/base/fastmath.jl" && \
		grep -Fq 'min_fast(x::T, y::T) where {T<:FloatTypes} = Base.min(x, y)' "$SRCDIR/base/fastmath.jl"; then
		echo "PASS  ARMv7 clang tag $arm_compiler_arch uses IEEE-correct comparison fallbacks for min/max and FastMath"
	else
		echo "FAIL  ARMv7 clang tag '$arm_compiler_arch' is not covered by both IEEE and FastMath comparison fallbacks"
		patch_fail=$((patch_fail + 1))
	fi
fi

if [ "$REHEARSAL_ARCH" = i686 ]; then
	echo
	echo "===== i686 CRC32C register pressure ====="
	if awk '
		/^#ifdef _CPU_X86_64_$/ { guarded = 1; next }
		/^#endif$/ && guarded { guarded = 0; next }
		/while \(len >= LONG \* 3\)/ && guarded { long_loop = 1 }
		/while \(len >= SHORT \* 3\)/ && guarded { short_loop = 1 }
		END { exit !(long_loop && short_loop) }
	' "$SRCDIR/src/crc32c.c"; then
		echo "PASS  i686 avoids the register-heavy three-way CRC32C loops"
	else
		echo "FAIL  i686 still compiles the three-way CRC32C inline assembly"
		patch_fail=$((patch_fail + 1))
	fi

	echo
	echo "===== i686 64-bit GC atomic alignment ====="
	if grep -Fq 'extern jl_gc_num_t gc_num JL_ALIGNED_ATTR(8);' "$SRCDIR/src/gc-common.h" && \
		grep -Fq 'jl_gc_num_t gc_num JL_ALIGNED_ATTR(8) = {0};' "$SRCDIR/src/gc-common.c"; then
		cat > "$WORK/i686-gc-atomic-probe.cpp" <<'EOF'
#include <atomic>
#include <cstdint>

struct gc_metrics { uint64_t allocd, deferred_alloc, freed; };
gc_metrics gc_num __attribute__((aligned(8))) = {};

extern "C" uint64_t add_freed(uint64_t amount)
{
    auto *metric = reinterpret_cast<std::atomic<uint64_t>*>(&gc_num.freed);
    return metric->fetch_add(amount, std::memory_order_relaxed);
}
EOF
		if "$PREFIX/bin/clang++" -march=i686 -msse3 -mstackrealign -mfpmath=sse \
			-std=c++17 -O2 -fPIC -shared -nostdlib -Wl,-z,defs \
			-o "$WORK/i686-gc-atomic-probe.so" "$WORK/i686-gc-atomic-probe.cpp" \
			2> "$WORK/i686-gc-atomic-probe.err"; then
			echo "PASS  the Termux i686 compiler links 64-bit GC atomics without libatomic helpers"
		else
			echo "FAIL  the Termux i686 compiler still needs an unresolved atomic runtime helper"
			sed 's/^/        /' "$WORK/i686-gc-atomic-probe.err" | head -10
			patch_fail=$((patch_fail + 1))
		fi
	else
		echo "FAIL  the i686 global GC metric is not declared and defined at 8-byte alignment"
		patch_fail=$((patch_fail + 1))
	fi
fi

# ---- what the recipe asks make to build, and what that asks for ----
# Run 37891178350 compiled everything, precompiled every stdlib, and then died
# one target later: the recipe's `make install` pulls Julia's HTML docs, whose
# rule recurses to `docs` and instantiates an environment of its own from the
# General registry (doc/Makefile's html target runs doc/make.jl, which needs
# network and pins nothing this recipe controls).  An hour of build bought a
# download.  So the gate asks two things and copies neither answer: which goals
# the recipe hands to make, and - in the *patched* Makefile - what those goals
# depend on.  A goal that depends on documentation is a goal that depends on the
# network, and the copy of documentation install makes must then tolerate its
# absence.
echo
echo "===== goals and their prerequisites ====="
goal_fail=0
goals=$(sed -nE 's/^[[:space:]]*make[[:space:]]+/ /p' "$RECIPE" | \
	tr ' \t' '\n\n' | grep -vE '^-|[A-Za-z0-9_]+=' | grep -E '^[a-z][a-z-]*$' | sort -u)
printf 'goals      %s\n' "${goals:-none}"
for goal in $goals; do
	# Prerequisites: the goal's rule, joined across backslash continuations.
	prereqs=$(awk -v g="$goal" '
		$0 ~ "^"g":" { line = $0; sub("^"g":[[:space:]]*", "", line)
			while (line ~ /\\$/) { if ((getline nextline) <= 0) break
				line = substr(line, 1, length(line) - 1) " " nextline }
			print line; exit }' "$SRCDIR/Makefile")
	for prereq in $prereqs; do
		[ -n "$prereq" ] || continue
		# The rule this prerequisite runs, if the patched Makefile has one.
		rule=$(awk -v p="$prereq" '
			index($0, p":") == 1 { found = 1; next }
			found && /^\t/ { print }
			found && !/^\t/ { exit }' "$SRCDIR/Makefile")
		if printf '%s\n' "$rule" | grep -q '$(MAKE) docs'; then
			printf 'FAIL  %s is built by `make docs`, so %s would need the network\n' \
				"$prereq" "$goal"
			goal_fail=$((goal_fail + 1))
		else
			printf 'OK    %s (prerequisite of %s) is not built by the docs rule\n' \
				"$prereq" "$goal"
		fi
	done
done
# Whatever install copies out of the docs tree has to survive it not being there.
tab=$(printf '\t')
while IFS= read -r hit; do
	[ -n "$hit" ] || continue
	num="${hit%%:*}"
	body="${hit#*:}"
	if [ "${body#"$tab-"}" != "$body" ]; then
		printf 'OK    Makefile:%s copies the docs tree tolerantly\n' "$num"
	else
		printf 'FAIL  Makefile:%s copies the docs tree without tolerating its absence: %s\n' \
			"$num" "${body#"$tab"}"
		goal_fail=$((goal_fail + 1))
	fi
done < <(grep -nE "^$tab-?cp .*doc/_build" "$SRCDIR/Makefile" || true)
[ "$goal_fail" -eq 0 ] || echo "FAIL  a goal of the recipe would need network or absent documentation"

# ---- a pipe into `grep -q`, under the pipefail the shell really has ----
# build-package.sh:21 runs every recipe hook under `set -euo pipefail`, and there
# `producer | grep -q PAT` stops being a test of the producer's output and becomes
# a race with it: `grep -q` exits at the first match, the producer is still
# writing, takes SIGPIPE, pipefail reports 141, and `||` reads that as "no match".
# Run 37904805726 measured it: the recipe's LLVM symbol-version assertion killed
# the first `make install` this port ever completed, on a libLLVM that *does*
# carry JL_LLVM_18.1, because readelf was still printing 35 000 version entries.
# In an `if` the same shape fails the other way round - the condition reads as
# "absent" - so a genuine defect would pass silently.  Both must test output
# already captured in a variable.  Producers that are shell builtins writing one
# buffered block are outside this: nothing is left to interrupt.
echo
echo "===== pipes into grep -q ====="
pipe_fail=0
for shellfile in "$RECIPE" "$REPO_ROOT"/.github/workflows/*.yml; do
	[ -f "$shellfile" ] || continue
	# Join backslash continuations first: the offending pipe can straddle them.
	# A comment is not a command, even when it quotes one (this gate caught
	# itself explaining the defect).
	hits=$(awk '
		/^[ \t]*#/ { next }
		{ line = $0; n = NR
			while (line ~ /\\[ \t]*$/ && (getline nxt) > 0) {
				sub(/\\[ \t]*$/, " ", line); line = line nxt
			}
			if (line ~ /\|[ \t]*grep -q/) printf "%s:%s: %s\n", FILENAME, n, line
		}' "$shellfile")
	if [ -n "$hits" ]; then
		printf '%s\n' "$hits"
		printf 'FAIL  %s: a pipe into grep -q is a race under pipefail\n' "$shellfile"
		pipe_fail=$((pipe_fail + 1))
	else
		printf 'OK    no pipe into grep -q in %s\n' "$shellfile"
	fi
done
[ "$pipe_fail" -eq 0 ] || echo "FAIL  an assertion in the recipe or the workflow can be decided by a SIGPIPE"

# ---- the endianness decision the patched tree actually makes ----
# flisp's `#if BYTE_ORDER == BIG_ENDIAN` guards a branch upstream never
# compiles and that does not even parse (src/flisp/flisp.c:990 is a #define
# without its line continuation), so when <sys/endian.h> and dtypes.h form a
# macro cycle the build dies there instead of at a #error (run 37803324627).
# Preprocessing one header answers the question for free; compiling flisp.c
# costs a runner minute to learn the same thing.
echo
echo "===== endianness macros ====="
endian_fail=0
cat > "$WORK/endian-probe.c" <<'EOF'
#include "src/support/dtypes.h"
#if BYTE_ORDER == BIG_ENDIAN
#error "the big-endian branch would be compiled"
#endif
int probe_byte_order_is_little[BYTE_ORDER == LITTLE_ENDIAN ? 1 : -1];
EOF
if clang -std=gnu11 -fsyntax-only -I "$SRCDIR" "$WORK/endian-probe.c" 2> "$WORK/endian.txt"; then
	echo "OK    BYTE_ORDER resolves to a value; flisp's big-endian branch stays dead"
else
	echo "FAIL  the patched tree does not settle BYTE_ORDER"
	grep -E 'error|is not defined|expanded from' "$WORK/endian.txt" | head -8 | sed 's/^/        /'
	endian_fail=1
fi

# ---- run the recipe's own configure steps ----
mkdir -p "$WORK/massage"
TERMUX_PKG_BUILDER_DIR="$REPO_ROOT/packages/$PKG" \
TERMUX_PKG_SRCDIR="$SRCDIR" \
TERMUX_PKG_BUILDDIR="$SRCDIR" \
TERMUX_PKG_MASSAGEDIR="$WORK/massage" \
TERMUX_PKG_DATADIR="$WORK/data" \
TERMUX_PKG_TMPDIR="$WORK/tmp" \
TERMUX_PKG_CACHEDIR="$CACHE_DIR" \
TERMUX_PKG_VERSION="$VERSION" \
TERMUX_PKG_MAKE_PROCESSES=1 \
TERMUX_PREFIX="$PREFIX" \
TERMUX_BASE_DIR="$PREFIX" \
TERMUX_ANDROID_HOME="${TERMUX_ANDROID_HOME:-$HOME}" \
TERMUX_APP_PACKAGE=com.termux \
TERMUX_ARCH="$REHEARSAL_ARCH" \
TERMUX_ARCH_BITS="$REHEARSAL_ARCH_BITS" \
TERMUX_API_LEVEL="${TERMUX_API_LEVEL:-35}" \
TERMUX_HOST_PLATFORM="$REHEARSAL_HOST_PLATFORM" \
TERMUX_ON_DEVICE_BUILD=true \
TERMUX_DEBUG_BUILD=false \
	bash -c '
		set +e -o pipefail
		cd "'"$SRCDIR"'" || exit 9
		termux_error_exit() { echo "termux_error_exit: $*" >&2; exit 7; }
		source "'"$RECIPE"'"
		printf "%s\n" "${BUILD_TRIPLET_OVERRIDE:-}" > '"$WORK/build-triplet-override.txt"'
		termux_step_pre_configure > '"$WORK/pre-stderr.txt"' 2>&1
		echo $? > '"$WORK/pre-rc.txt"'
		[ "$(cat '"$WORK/pre-rc.txt"')" = 0 ] || exit 0
		termux_step_configure > '"$WORK/conf-stderr.txt"' 2>&1
		echo $? > '"$WORK/conf-rc.txt"'
	' 2>"$WORK/env-stderr.txt"
PRE_RC=$(cat "$WORK/pre-rc.txt" 2>/dev/null || echo "n/a")
CONF_RC=$(cat "$WORK/conf-rc.txt" 2>/dev/null || echo "n/a")
REHEARSAL_BUILD_TRIPLET_OVERRIDE=$(cat "$WORK/build-triplet-override.txt" 2>/dev/null || true)
export REHEARSAL_BUILD_TRIPLET_OVERRIDE

echo
echo "===== recipe hooks ====="
printf 'pre_configure rc=%s\n' "$PRE_RC"
[ -s "$WORK/pre-stderr.txt" ] && sed 's/^/   /' "$WORK/pre-stderr.txt" | head -10
printf 'configure   rc=%s\n' "$CONF_RC"
[ -s "$WORK/conf-stderr.txt" ] && sed 's/^/   /' "$WORK/conf-stderr.txt" | head -10
[ -s "$WORK/env-stderr.txt" ] && { echo "-- sourcing errors --"; sed 's/^/   /' "$WORK/env-stderr.txt" | head -10; }

# ---- the generated configuration must not resurrect the cross-build hacks ----
echo
echo "===== Make.user ====="
if [ ! -f "$SRCDIR/Make.user" ]; then
	echo "FAIL  termux_step_configure produced no Make.user"
	make_user_fail=1
	MU=/dev/null
else
	make_user_fail=0
	MU="$WORK/Make.user"
	cp "$SRCDIR/Make.user" "$MU"
	for banned in XC_HOST HOSTCC HOST_CMAKEFLAGS BUILDOFFLINE flang F77= RT_LLVM_LINK_ARGS \
		USE_SYSTEM_LLVM:=1 JULIA_PRECOMPILE:=0 'usr-staging' '@TERMUX_'; do
		if grep -q "$banned" "$MU"; then
			printf 'FAIL  Make.user still carries %s\n' "$banned"
			make_user_fail=$((make_user_fail + 1))
		fi
	done
	grep -Ec '^[a-zA-Z_]+ *[:?]?=' "$MU" | sed 's/^/   settings: /'
	grep -E '^(USE_SYSTEM_|DISABLE_|USE_BLAS|JULIA_PRECOMPILE|CLANG_RT_BUILTINS|prefix|LOCALBASE)' "$MU" \
		| sed 's/^/   /'
fi

# ---- Make.inc must accept the generated Make.user ----
# Make.inc decides at parse time whether the toolchain is usable: it hardcodes
# FC := gfortran (Make.inc:541) and aborts the build when the compiler behind it
# does not answer `-dM -E` with __GNUC__ (Make.inc:1431).  That check fires
# before a single object file is compiled, so it costs an hour to learn from CI
# and a second to learn here.
echo
echo "===== Make.inc parse ====="
inc_fail=0
parse_out=
if [ "$make_user_fail" -gt 0 ]; then
	echo "SKIP  no Make.user to parse"
elif [ ! -f "$SRCDIR/Make.inc" ]; then
	echo "FAIL  $SRCDIR/Make.inc absent"
	inc_fail=1
else
	probe="$SRCDIR/rehearse-parse-probe.mk"
	{
		echo 'JULIAHOME := $(CURDIR)'
		echo 'include Make.inc'
		echo 'rehearse-parse-probe:'
		printf '\t@echo "OS=$(OS) USECLANG=$(USECLANG) USEGCC=$(USEGCC) FC=$(FC) FC_VERSION=$(FC_VERSION) ARCH=$(ARCH)"\n'
	} > "$probe"
	parse_out=$(cd "$SRCDIR" && make -f "$(basename "$probe")" rehearse-parse-probe 2>&1)
	parse_rc=$?
	rm -f "$probe"
	printf '%s\n' "$parse_out" | tail -8 | sed 's/^/   /'
	if [ "$parse_rc" -ne 0 ]; then
		printf 'FAIL  Make.inc rejected the configuration (rc=%s)\n' "$parse_rc"
		inc_fail=1
	else
		# Empty FC_VERSION means the guard in Make.inc:1431 would fire; the parse
		# succeeds only because nothing here calls $(error) yet - check the value.
		printf '%s\n' "$parse_out" | grep -Eq 'FC_VERSION=[^ "]' \
			&& echo "OK    Make.inc parses the configuration" \
			|| { echo "FAIL  FC_VERSION is empty: Make.inc would demand a fortran compiler"; inc_fail=1; }
	fi
fi

# ---- Julia CLI loader must select a trampoline for the configured target ----
# The Android ARMv7 compiler identifies itself as armv7a, but Julia 1.12.6
# names the loader source trampolines_arm.S. Query the patched cli/Makefile with
# the real Make.inc values so the source file and linker prerequisite cannot
# silently disappear on an ABI that supports dynamic linking.
echo
echo "===== Julia loader trampoline architecture ====="
loader_fail=0
configured_arch=$(printf '%s\n' "$parse_out" | awk '
	match($0, /ARCH=[^ "]+/) { print substr($0, RSTART + 5, RLENGTH - 5); exit }
')
if [ "$inc_fail" -gt 0 ]; then
	echo "SKIP  no valid Make.inc configuration to probe"
elif [ ! -f "$SRCDIR/cli/Makefile" ] || [ ! -f "$SRCDIR/deps/llvm-ver.make" ]; then
	echo "FAIL  Julia CLI Makefile or deps/llvm-ver.make is absent"
	loader_fail=1
else
	case "$configured_arch" in
		aarch64|x86_64|i686) expected_loader_arch=$configured_arch ;;
		armv7a|armv7l|arm) expected_loader_arch=arm ;;
		*) expected_loader_arch= ;;
	esac
	probe="$WORK/loader-trampoline-probe.mk"
	{
		printf 'include %s/cli/Makefile\n' "$SRCDIR"
		cat <<'EOF'
.PHONY: rehearse-loader-trampolines
rehearse-loader-trampolines:
	@echo "ARCH=$(ARCH) LOADER_TRAMPOLINE_ARCH=$(LOADER_TRAMPOLINE_ARCH) LIB_OBJS=$(LIB_OBJS) SOURCE=$(SRCDIR)/trampolines/trampolines_$(LOADER_TRAMPOLINE_ARCH).S"
EOF
	} > "$probe"
	loader_out=$(cd "$SRCDIR" && make -s -f "$probe" rehearse-loader-trampolines 2>&1)
	loader_rc=$?
	printf '%s\n' "$loader_out" | tail -8 | sed 's/^/   /'
	if [ "$loader_rc" -eq 0 ] && [ -n "$expected_loader_arch" ] && \
		[[ "$loader_out" == *"ARCH=$configured_arch LOADER_TRAMPOLINE_ARCH=$expected_loader_arch"* ]] && \
		[[ "$loader_out" == *"loader_trampolines.o"* ]] && \
		[[ "$loader_out" == *"/trampolines_$expected_loader_arch.S"* ]] && \
		[ -s "$SRCDIR/cli/trampolines/trampolines_$expected_loader_arch.S" ]; then
		printf 'OK    Julia CLI ARCH=%s selects trampolines_%s.S\n' "$configured_arch" "$expected_loader_arch"
	else
		printf 'FAIL  Julia CLI ARCH=%s selected no valid loader trampoline (expected %s; rc=%s)\n' \
			"${configured_arch:-missing}" "${expected_loader_arch:-unsupported}" "$loader_rc"
		loader_fail=1
	fi
fi

# ---- the ARCH passed to libblastrampoline must name one of its implementations ----
# Julia calls the ARMv7 compiler triple armv7a; libblastrampoline calls that
# implementation arm. The dependency Makefile must translate the actual ARCH
# from Make.inc before selecting ARCH_* and trampolines_*.S. A mismatch used to
# survive every recipe gate and fail while compiling the first BLAS dependency.
echo
echo "===== libblastrampoline architecture mapping ====="
lbt_fail=0
case "$configured_arch" in
	aarch64|x86_64|i686) expected_lbt_arch=$configured_arch ;;
	armv7a|arm) expected_lbt_arch=arm ;;
	*) expected_lbt_arch= ;;
esac
if [ -z "$configured_arch" ] || [ -z "$expected_lbt_arch" ] || [ ! -f "$SRCDIR/deps/blastrampoline.mk" ]; then
	echo "FAIL  cannot derive libblastrampoline ARCH from Make.inc: ${configured_arch:-missing}"
	lbt_fail=1
else
	probe="$WORK/lbt-arch-probe.mk"
	cat > "$probe" <<EOF
MAKE_COMMON :=
CC := clang
SANITIZE_OPTS :=
CFLAGS :=
LDFLAGS :=
OS := Linux
ARCH := $configured_arch
BUILDDIR := $WORK/lbt-build
BLASTRAMPOLINE_SRC_DIR := blastrampoline
include $SRCDIR/deps/blastrampoline.mk
.PHONY: rehearse-lbt-arch
rehearse-lbt-arch:
	@printf '%s\\n' '\$(BLASTRAMPOLINE_BUILD_OPTS)'
EOF
	lbt_options=$(make -s -f "$probe" rehearse-lbt-arch 2>&1)
	lbt_rc=$?
	if [ "$lbt_rc" -eq 0 ] && [[ "$lbt_options" == *"ARCH=\"$expected_lbt_arch\""* ]]; then
		printf 'OK    Make.inc ARCH=%s -> libblastrampoline ARCH=%s\n' "$configured_arch" "$expected_lbt_arch"
	else
		printf 'FAIL  Make.inc ARCH=%s -> libblastrampoline options: %s (rc=%s; expected ARCH="%s")\n' \
			"$configured_arch" "$lbt_options" "$lbt_rc" "$expected_lbt_arch"
		lbt_fail=1
	fi
fi

# ---- every USE_SYSTEM_* := 1 must be backed by a real library or binary ----
echo
echo "===== system dependency reality check ====="
dep_fail=0
# name=<file under $PREFIX/lib|lib/julia|bin>  ; a leading "bin:" marks an executable
check_lib() {
	if [ -e "$PREFIX/lib/$1" ] || [ -e "$PREFIX/lib/julia/$1" ]; then
		printf 'OK    %-34s %s\n' "$2" "lib/$1"
	else
		printf 'FAIL  %-34s needs %s, absent in %s/lib\n' "$2" "$1" "$PREFIX"
		dep_fail=$((dep_fail + 1))
	fi
}
check_bin() {
	if command -v "$1" >/dev/null 2>&1; then
		printf 'OK    %-34s %s\n' "$2" "$(command -v "$1")"
	else
		printf 'FAIL  %-34s needs %s on PATH\n' "$2" "$1"
		dep_fail=$((dep_fail + 1))
	fi
}
while read -r flag _rest; do
	case "$flag" in
		USE_SYSTEM_ZLIB) check_lib libz.so "$flag" ;;
		USE_SYSTEM_PCRE) check_lib libpcre2-8.so "$flag" ;;
		USE_SYSTEM_GMP) check_lib libgmp.so "$flag" ;;
		USE_SYSTEM_MPFR) check_lib libmpfr.so "$flag" ;;
		USE_SYSTEM_OPENSSL) check_lib libcrypto.so "$flag" ;;
		USE_SYSTEM_LIBSSH2) check_lib libssh2.so "$flag" ;;
		USE_SYSTEM_NGHTTP2) check_lib libnghttp2.so "$flag" ;;
		USE_SYSTEM_CURL) check_lib libcurl.so "$flag" ;;
		USE_SYSTEM_LIBGIT2) check_lib libgit2.so "$flag" ;;
		USE_SYSTEM_LIBSUITESPARSE) check_lib libcholmod.so "$flag" ;;
		# Not libopenblas.so: with USE_SYSTEM_BLAS=1 Make.inc names the library
		# julia links and symlinks after the alias - LIBBLASNAME=libblas,
		# LIBLAPACKNAME=liblapack - and those are owned by the blas-openblas split
		# package, not by libopenblas.
		USE_SYSTEM_BLAS) check_lib libblas.so "$flag" ;;
		USE_SYSTEM_LAPACK) check_lib liblapack.so "$flag" ;;
		USE_SYSTEM_LIBM) : ;; # bionic's libm comes from the system, not $PREFIX
		USE_SYSTEM_CSL) : ;;   # deliberately no libgcc_s/libstdc++ on bionic
		USE_SYSTEM_PATCHELF) check_bin patchelf "$flag" ;;
		USE_SYSTEM_P7ZIP) check_bin 7z "$flag" ;;
		USE_SYSTEM_LLD) check_bin lld "$flag" ;;
		*) printf 'WARN  %-34s no probe defined here\n' "$flag" ;;
	esac
done <<EOF
$(grep -E '^USE_SYSTEM_[A-Z0-9_]+ *:?= *1' "$MU" 2>/dev/null)
EOF

# dsymutil/ar/ranlib/objcopy are pulled by the symlink rules of base/Makefile
# when USE_SYSTEM_LLD is on; a missing one fails `make install`, not `make`.
for tool in dsymutil ar ranlib objcopy readelf cmake perl m4 patchelf which file pkg-config python xz curl git clang clang++ ld; do
	check_bin "$tool" "build tool $tool"
done

# ---- deps patches: the recipe copies them, deps/*.mk names them ----
echo
echo "===== bundled-dep patches ====="
ext_fail=0
if [ -d "$SRCDIR/deps/patches" ]; then
	for ref in $(grep -rho '\$(SRCDIR)/patches/[A-Za-z0-9_.-]*\.patch' "$SRCDIR"/deps/*.mk 2>/dev/null | sort -u); do
		rel="${ref#\$\(SRCDIR\)/}"
		if [ -e "$SRCDIR/deps/$rel" ] || [ -e "$SRCDIR/$rel" ]; then
			printf 'OK    %s\n' "$ref"
		else
			# $(SRCDIR) is redefined to deps/ inside deps/Makefile, so a name
			# pointing at a file Julia does not ship is a build-time dead rule.
			printf 'MISS  %-64s referenced by deps/*.mk, not in the tree\n' "$ref"
			ext_fail=$((ext_fail + 1))
		fi
	done
else
	echo "WARN  no deps/patches directory after pre_configure"
fi

# Julia's own LLVM patch rules name their files through a macro, so the grep
# above cannot see them; for LLVM < 19 the ittapi-cmake patch is a hard
# prerequisite of the LLVM build.
for name in $(grep -oE 'call (LLVM_PATCH|LLVM_PROJ_PATCH),[A-Za-z0-9_.-]+' "$SRCDIR"/deps/*.mk \
	| sed 's/.*,//' | sort -u); do
	if [ -e "$SRCDIR/deps/patches/$name.patch" ]; then
		printf 'OK    $(SRCDIR)/patches/%s.patch\n' "$name"
	else
		printf 'MISS  $(SRCDIR)/patches/%s.patch (LLVM rule, absent from the tarball)\n' "$name"
		ext_fail=$((ext_fail + 1))
	fi
done

# ---- our deps/*.patch files must apply to the tarball the deps build fetches ----
# The rules above only prove the file name resolves.  deps/*.mk fetches each
# bundled dep from api.github.com at a SHA pinned in deps/*.version, so replay
# the patch against that exact source, the way `make -C deps` will.
echo
echo "===== bundled-dep patch application ====="
dep_patch_fail=0
lbt_pic_fail=0
for mk in "$SRCDIR"/deps/*.mk; do
	dep="$(basename "$mk" .mk)"
	for ref in $(grep -o '\$(SRCDIR)/patches/termux-[A-Za-z0-9_.-]*\.patch' "$mk" 2>/dev/null); do
		patchfile="$SRCDIR/deps/${ref#\$\(SRCDIR\)/}"
		var="$(grep -m1 -o '^[A-Z_]*_TAR_URL' "$mk" | cut -d_ -f1)"
		url="$(grep -m1 "^${var}_TAR_URL" "$mk" | cut -d= -f2- | tr -d ' \r')"
		sha="$(grep -m1 "^${var}_SHA1" "$SRCDIR/deps/$dep.version" 2>/dev/null | cut -d= -f2- | tr -d ' \r')"
		if [ -z "$url" ] || [ -z "$sha" ]; then
			printf 'FAIL  %-40s cannot resolve %s_TAR_URL/%s_SHA1 from deps/%s.mk\n' \
				"$(basename "$patchfile")" "$var" "$var" "$dep"
			dep_patch_fail=$((dep_patch_fail + 1))
			continue
		fi
		dep_src="$WORK/dep-$dep"
		if [ ! -d "$dep_src" ]; then
			dep_tgz="$CACHE_DIR/$dep-$sha.tar.gz"
			if [ ! -f "$dep_tgz" ]; then
				if ! curl -sS --fail --location --retry 3 -o "$dep_tgz.part" "${url//\$1/$sha}"; then
					rm -f "$dep_tgz.part"
					printf 'FAIL  %-40s could not fetch %s\n' "$(basename "$patchfile")" "${url//\$1/$sha}"
					dep_patch_fail=$((dep_patch_fail + 1))
					continue
				fi
				mv "$dep_tgz.part" "$dep_tgz"
			fi
			mkdir -p "$dep_src"
			tar -xzf "$dep_tgz" -C "$dep_src" --strip-components 1 || {
				printf 'FAIL  %-40s unextractable dep tarball\n' "$(basename "$patchfile")"
				dep_patch_fail=$((dep_patch_fail + 1))
				continue
			}
		fi
		if (cd "$dep_src" && patch -p1 -f --dry-run < "$patchfile" > "$WORK/dep-dry.txt" 2>&1); then
			printf 'APPLY %-40s against %s %s\n' "$(basename "$patchfile")" "$dep" "${sha:0:8}"
		else
			printf 'FAIL  %-40s does not apply to %s %s\n' \
				"$(basename "$patchfile")" "$dep" "${sha:0:8}"
			grep -E 'hunk|Reversed|does not apply|can.t find|No such file' "$WORK/dep-dry.txt" \
				| head -6 | sed 's/^/        /'
			dep_patch_fail=$((dep_patch_fail + 1))
		fi
	done
done

# This LLVM patch changes a single test-tool source file. Fetch just that pinned
# file for the rehearsal instead of downloading LLVM's full source archive in
# every architecture job; the build itself applies the same patch through the
# LLVM_PROJ_PATCH rule above.
echo
echo "===== LLVM rtdyld patch application ====="
llvm_patch_fail=0
llvm_patch="$REPO_ROOT/packages/$PKG/patches/deps/termux-llvm-rtdyld-android-tls.patch"
if [ ! -f "$llvm_patch" ]; then
	echo "SKIP  no pinned LLVM rtdyld patch for $PKG"
else
	llvm_ref="$(awk -F= '/^LLVM_SHA1[[:space:]]*=/ {gsub(/[[:space:]]/, "", $2); print $2; exit}' "$SRCDIR/deps/llvm.version")"
	llvm_remote="$(sed -n 's/^LLVM_GIT_URL.*=//p' "$SRCDIR/deps/llvm.mk" | head -1 | sed 's#https://github.com/#https://raw.githubusercontent.com/#; s#\.git$##')"
	llvm_patch_work="$WORK/llvm-rtdyld-patch"
	llvm_patch_source="$llvm_patch_work/llvm/tools/llvm-rtdyld/llvm-rtdyld.cpp"
	if [ -z "$llvm_ref" ] || [ -z "$llvm_remote" ]; then
		echo "FAIL  cannot resolve the pinned LLVM rtdyld source"
		llvm_patch_fail=1
	else
		mkdir -p "$(dirname "$llvm_patch_source")"
		if curl --fail --silent --show-error --location --retry 3 \
			"$llvm_remote/$llvm_ref/llvm/tools/llvm-rtdyld/llvm-rtdyld.cpp" \
			-o "$llvm_patch_source" && \
			patch -d "$llvm_patch_work" -p1 -f --dry-run < "$llvm_patch" > "$WORK/llvm-rtdyld-patch.log" 2>&1; then
			printf 'APPLY %-40s against LLVM %s\n' "$(basename "$llvm_patch")" "$llvm_ref"
		else
			printf 'FAIL  %-40s does not apply to LLVM %s\n' "$(basename "$llvm_patch")" "$llvm_ref"
			[ ! -f "$WORK/llvm-rtdyld-patch.log" ] || sed -n '1,8p' "$WORK/llvm-rtdyld-patch.log"
			llvm_patch_fail=1
		fi
	fi
fi

# The upstream i686 trampoline's absolute memory operand produces R_386_32
# relocations in a shared object. Replay the Termux patch and require a PIC
# link here, before the full Julia build reaches julia-deps.
if [ "$REHEARSAL_ARCH" = i686 ]; then
	lbt_src="$WORK/dep-blastrampoline"
	lbt_patch="$SRCDIR/deps/patches/termux-blastrampoline-i686-pic.patch"
	lbt_probe="$WORK/lbt-i686-pic-probe"
	lbt_object="$WORK/trampolines_i686.o"
	lbt_shared="$WORK/libblastrampoline-i686-pic-probe.so"
	if [ ! -s "$lbt_src/src/trampolines/trampolines_i686.S" ] || [ ! -s "$lbt_patch" ]; then
		echo "FAIL  i686 libblastrampoline source or Termux PIC patch is missing"
		lbt_pic_fail=1
	else
		mkdir -p "$lbt_probe"
		cp -a "$lbt_src/." "$lbt_probe/"
		if (cd "$lbt_probe" && patch -p1 -f < "$lbt_patch" > "$WORK/lbt-pic-patch.txt" 2>&1); then
			if clang -m32 -fPIC -DARCH_i686 -c \
				"$lbt_probe/src/trampolines/trampolines_i686.S" -o "$lbt_object" \
				2> "$WORK/lbt-pic-compile.txt"; then
				if ld.lld -m elf_i386 -shared -z text -o "$lbt_shared" "$lbt_object" \
					2> "$WORK/lbt-pic-link.txt"; then
					if readelf -d "$lbt_shared" > "$WORK/lbt-pic-dynamic.txt" 2> "$WORK/lbt-pic-readelf.txt"; then
						if grep -q TEXTREL "$WORK/lbt-pic-dynamic.txt"; then
							echo "FAIL  i686 trampoline shared object still contains TEXTREL"
							lbt_pic_fail=1
						else
							echo "PASS  i686 libblastrampoline trampoline links as PIC with -z text"
						fi
					else
						echo "FAIL  readelf could not inspect the i686 trampoline probe"
						sed 's/^/        /' "$WORK/lbt-pic-readelf.txt"
						lbt_pic_fail=1
					fi
				else
					echo "FAIL  lld rejected the i686 trampoline shared-object link"
					sed 's/^/        /' "$WORK/lbt-pic-link.txt" | head -12
					lbt_pic_fail=1
				fi
			else
				echo "FAIL  clang could not assemble the patched i686 trampoline"
				sed 's/^/        /' "$WORK/lbt-pic-compile.txt" | head -12
				lbt_pic_fail=1
			fi
		else
			echo "FAIL  the Termux i686 PIC patch did not apply to libblastrampoline"
			sed 's/^/        /' "$WORK/lbt-pic-patch.txt" | head -12
			lbt_pic_fail=1
		fi
	fi
fi

# ---- the loader has to answer the question base/Makefile will ask it ----
# base/Makefile:166 runs `libwhich -p <soname> 2>/dev/null` for every
# USE_SYSTEM_* library and turns an empty answer into "System library symlink
# failure" inside the julia-base target - 47 minutes into run 37811196090, with
# the loader's own reason discarded by that 2>/dev/null.  The source the replay
# just fetched and patched is the binary the build will use, so ask it here.
echo
echo "===== library resolution ====="
lib_fail=0
if [ -f "$WORK/dep-libwhich/libwhich.c" ]; then
	# Which names julia-base will ask for is a fact about base/Makefile, Make.inc
	# and the Make.user just generated - not about a list maintained here.  The
	# gate that checked libopenblas.so while the build died on libblas.so
	# (run 37823556050) is why make is asked instead.
	if symlinked=$(bash "$REPO_ROOT/scripts/symlinked-libraries.sh" "$SRCDIR" 2>"$WORK/symlinked.txt"); then
		sed 's/^/  /' "$WORK/symlinked.txt"
		printf '  %s name(s) must resolve for julia-base to finish\n\n' "$(printf '%s\n' "$symlinked" | wc -l)"
		[ -n "${REHEARSAL_LIBS_OUT:-}" ] && printf '%s\n' "$symlinked" > "$REHEARSAL_LIBS_OUT"
		PROBE_LIBS="$symlinked" bash "$REPO_ROOT/scripts/probe-library-resolution.sh" \
			--src-dir "$WORK/dep-libwhich" \
			--patch "$SRCDIR/deps/patches/termux-libwhich-dlinfo-android.patch" \
			> "$WORK/libres.txt" 2>&1
		lib_fail=$?
		sed 's/^/  /' "$WORK/libres.txt"
		lib_fail=$((lib_fail > 0))
	else
		echo "FAIL  the sonames julia-base will ask for could not be derived from the staged tree"
		sed 's/^/        /' "$WORK/symlinked.txt" | head -14
		lib_fail=1
	fi
else
	echo "FAIL  no extracted libwhich source to build the probe tool from"
	lib_fail=1
fi

# ---- the platform string the sysimage will embed ----
# base/Makefile:85 puts $(BB_TRIPLET_LIBGFORTRAN_CXXABI) into build_h.jl as
# `const BUILD_TRIPLET` and Make.inc:1380 fills it from a $(shell) whose exit
# status nobody reads, so a triple contrib/normalize_triplet.py does not know
# (clang on Android: aarch64-unknown-linux-android24) embeds that script's
# stdout error text.  It surfaces 47 minutes later as an ArgumentError in
# binaryplatforms.jl during the sysimage build (run 37841320064).
echo
echo "===== embedded platform triplet ====="
triplet_fail=0
if triplet=$(bash "$REPO_ROOT/scripts/embedded-triplet.sh" "$SRCDIR" 2>"$WORK/triplet.txt"); then
	sed 's/^/  /' "$WORK/triplet.txt"
	printf '  OK    the sysimage will carry BUILD_TRIPLET = "%s"\n\n' "$triplet"
else
	triplet_rc=$?
	sed 's/^/  /' "$WORK/triplet.txt"
	case "$triplet_rc" in
		2) echo "  FAIL  the triplet could not be derived from the staged tree" ;;
		*) echo "  FAIL  julia-base would embed a triplet the sysimage cannot parse" ;;
	esac
	triplet_fail=1
fi

# ---- the versioned names Julia's own code dlopens ----
# The alias step in base/Makefile answers the names *make* asks for, and it
# answers them unversioned (usr/lib/julia/libgmp.so).  The Julia code in the
# sysimage asks them versioned: base/gmp.jl:32 says "libgmp.so.10", base/mpfr.jl:40
# "libmpfr.so.6", and the bionic loader matches file names, so it answered
# "could not load library" 49 minutes into run 37851961397, at sysimage.mk:129.
# Two independent sources describe this build - make's call sites and the .jl
# literals - so the gate crosses them: a versioned name nothing answers is only
# harmless while make does not require that library either.
#
# Which files answer a name has to be asked of the sysroot *the build sees*, and
# on the phone that is not `$PREFIX/lib`: the device already holds the published
# package this recipe rebuilds, and the libraries that package installed are
# precisely the names the sysimage asks for.  Run 37886407453 is the measurement:
# `libopenlibm.so.4` read `native` here and `left absent` on the runner, because
# /data/data/com.termux/files/usr/lib/libopenlibm.so.4 belongs to `julia 1.12.6-1`
# (`pacman -Qo`) while this recipe sets `USE_SYSTEM_LIBM := 1` and installs no
# openlibm at all.  So the verdicts are read against a copy of the prefix with the
# built package's own files removed - what a runner building that package has.
# Where no package manager can say what the package owns, nothing is removed and
# the log says so, because a silent filter would be a verdict nobody can trace.
echo
echo "===== dlopen'ed versioned sonames ====="
soname_fail=0
sysroot="$PREFIX/lib"
if command -v pacman >/dev/null 2>&1; then
	owner_query="pacman -Ql $PKG"
elif command -v dpkg >/dev/null 2>&1; then
	owner_query="dpkg -L $PKG"
else
	owner_query=""
fi
if [ -z "$owner_query" ]; then
	printf '  note          no package manager here, so the verdicts describe this device'"'"'s prefix, not the runner'"'"'s\n'
elif ! $owner_query 2>/dev/null > "$WORK/package-files.txt"; then
	printf '  sysroot       %s (%s is not installed here, so $PREFIX/lib already is a runner-like sysroot)\n' \
		"$sysroot" "$PKG"
else
	cp -as "$PREFIX/lib" "$WORK/sysroot"
	awk -v p="$PREFIX/lib/" '{ f = $NF }
		f ~ "^"p && substr(f, length(p) + 1) !~ "/" { print f }' "$WORK/package-files.txt" |
		while read -r f; do
			link="$WORK/sysroot/${f##*/}"
			[ -e "$link" ] || [ -L "$link" ] || continue
			rm -f "$link"
			echo removed
		done | grep -c . > "$WORK/removed.txt"
	removed=$(cat "$WORK/removed.txt")
	if [ "$removed" -gt 0 ]; then
		sysroot="$WORK/sysroot"
		printf '  sysroot       %s ($PREFIX/lib as symlinks, %s file(s) removed because package %s owns them)\n' \
			"$sysroot" "$removed" "$PKG"
	fi
fi
if verdicts=$(bash "$REPO_ROOT/packages/julia/soname-aliases.sh" "$SRCDIR" "$sysroot" 2>"$WORK/sonames.txt"); then
	sed 's/^/  /' "$WORK/sonames.txt"
	aliased=$(printf '%s\n' "$verdicts" | awk '$1 == "alias" { print $2 }')
	printf '  %s name(s) need an alias before make runs\n' "$(printf '%s\n' "$aliased" | grep -c .)"
	orphans=$(printf '%s\n' "$verdicts" | awk '$1 == "absent" { print $2 }' |
		while read -r name; do
			[ -n "$name" ] || continue
			unversioned=${name%%.so*}.so
			if printf '%s\n' "${symlinked:-}" | grep -qxF -e "$name" -e "$unversioned"; then
				echo "$name"
			fi
		done)
	if [ -n "$orphans" ]; then
		printf '%s\n' "$orphans" | while read -r name; do
			printf '  FAIL  julia-base requires that library and nothing answers %s\n' "$name"
		done
		soname_fail=1
	fi
	# A name nothing answers is only harmless while *nothing loads it unguarded*.
	# Run 37876520515 died on exactly that: CompilerSupportLibraries_jll's `__init__`
	# calls dlopen(libgcc_s) with no throw_error, so the raise happened during the
	# precompile that pkgimage.mk:28 runs inside make - the same wall the gmp name
	# put in front of run 37851961397, and this gate called it a note.  The call
	# sites come from the source, not from a list kept here.
	absent_names=$(printf '%s\n' "$verdicts" | awk '$1 == "absent" { print $2 }')
	if [ -n "$absent_names" ]; then
		if guards=$(printf '%s\n' "$absent_names" |
				bash "$REPO_ROOT/scripts/unguarded-dlopen.sh" "$SRCDIR" 2>"$WORK/guards.txt"); then
			sed 's/^/  /' "$WORK/guards.txt"
			system_suitesparse=$(awk '$1 == "USE_SYSTEM_LIBSUITESPARSE" { print $3; exit }' "$MU")
			printf '%s\n' "$absent_names" | while read -r name; do
				[ -n "$name" ] || continue
				printf '%s\n' "${symlinked:-}" | grep -qxF -e "$name" -e "${name%%.so*}.so" && continue
				sites=$(printf '%s\n' "$guards" | awk -v n="$name" '$1 == "unguarded" && $2 == n')
				suitesparse_sites=$(printf '%s\n' "$sites" | awk '$3 ~ /^stdlib\/SuiteSparse_jll\//')
				other_sites=$(printf '%s\n' "$sites" | awk '$3 !~ /^stdlib\/SuiteSparse_jll\// && NF')
				if [ "$system_suitesparse" = 0 ] && [ -n "$suitesparse_sites" ] && [ -z "$other_sites" ]; then
					printf '  note  %s is built from Julia’s pinned SuiteSparse sources for this architecture\n' "$name"
				elif [ -n "$sites" ]; then
					printf '%s\n' "$sites" | while read -r site; do
						printf '  FAIL  %s is loaded without a guard at %s\n' "$name" "${site#unguarded "$name" }"
					done
				elif printf '%s\n' "$guards" | awk -v n="$name" '$2 == n { found = 1 } END { exit !found }'; then
					printf '  note  %s: nothing answers it, and every load of it is guarded\n' "$name"
				else
					printf '  note  %s: nothing answers it, and no code here loads it\n' "$name"
				fi
			done
			unhandled=$(printf '%s\n' "$guards" | awk -v bundled="$system_suitesparse" \
				'$1 == "unguarded" && !(bundled == 0 && $3 ~ /^stdlib\/SuiteSparse_jll\//) { print }')
			[ -z "$unhandled" ] || soname_fail=1
		else
			sed 's/^/  /' "$WORK/guards.txt"
			echo "  FAIL  the dlopen call sites of the demanded names could not be read"
			soname_fail=1
		fi
	fi
	# An alias that is derived but never created is the same run, 49 minutes later.
	# So the recipe must ask for it, and ask *before* make starts, because the
	# sysimage bootstraps inside make.  Reaching the derivation through a helper
	# function counts, as long as that function is the one that runs it.
	if [ -n "$aliased" ]; then
		make_body=$(awk '/^termux_step_make\(\)/ { f = 1 } f { print } f && /^}/ { exit }' "$RECIPE")
		producers=$(awk '
			/^[a-z_][a-z0-9_]*\(\)[[:space:]]*\{/ { name = $1; sub(/\(\)/, "", name); inb = 1; next }
			inb { if ($0 ~ /soname-aliases\.sh/) { print name; inb = 0 } else if ($0 == "}") inb = 0 }' "$RECIPE")
		make_at=$(printf '%s\n' "$make_body" | grep -n -m1 '^[[:space:]]*make ' | cut -d: -f1)
		wired=0
		for fn in soname-aliases.sh $producers; do
			line=$(printf '%s\n' "$make_body" | grep -n -m1 -E "(^|[^a-z0-9_.-])${fn}([^a-z0-9_.-]|$)" | cut -d: -f1)
			[ -n "$line" ] || continue
			if [ -z "$make_at" ] || [ "$line" -lt "$make_at" ]; then wired=1; fi
		done
		if [ "$wired" = 1 ]; then
			echo "  OK    build.sh creates the aliases before make starts"
		else
			echo "  FAIL  build.sh does not create the aliases the source demands before make starts"
			soname_fail=1
		fi
		# Creating them is half of it; creating them where the loader looks is the
		# other half.  Run 37862103015 linked all eight demanded names into
		# usr/lib/julia and died at sysimage.mk:129 anyway with 'dlopen failed:
		# library "libgmp.so.10" not found', because the object issuing the dlopen
		# is libjulia-internal.so and its RUNPATH is only '$ORIGIN'.  So the
		# directory comes from make, not from a value kept here: ask for
		# build_shlibdir (where src/Makefile links it) and private_libdir (where
		# make install moves it, with the RUNPATH Makefile:481 gives it).
		if rtlib=$(bash "$REPO_ROOT/scripts/runtime-library-dir.sh" "$SRCDIR" 2>"$WORK/rtlib.txt"); then
			sed 's/^/  /' "$WORK/rtlib.txt"
			build_dir=$(printf '%s\n' "$rtlib" | awk '$1 == "build" { print $2; exit }')
			install_dir=$(printf '%s\n' "$rtlib" | awk '$1 == "install" { print $2; exit }')
			sites=$(sed -n 's/^[[:space:]]*termux_link_soname_aliases[[:space:]]\{1,\}//p' "$RECIPE" |
				sed -e 's/"//g' -e 's|^\${TERMUX_PREFIX}/||')
			for pair in "build tree:$build_dir" "installed tree:$install_dir"; do
				kind=${pair%%:*}
				want=${pair#*:}
				if [ -n "$want" ] && printf '%s\n' "$sites" | grep -qxF "$want"; then
					printf '  OK    the aliases for the %s go to %s, the directory make names\n' "$kind" "$want"
				else
					printf '  FAIL  nothing links the aliases into %s (the %s) - the loader will not see them\n' \
						"${want:-?}" "$kind"
					printf '%s\n' "$sites" | sed 's/^/          the recipe links into: /'
					soname_fail=1
				fi
			done
		else
			sed 's/^/  /' "$WORK/rtlib.txt" | head -14
			echo "  FAIL  the directory the loader searches could not be derived from make"
			soname_fail=1
		fi
		# Linking into a directory that make has not created yet is not a missing
		# library: run 37859841658 died 4 minutes in with
		#	ln: failed to create symbolic link 'usr/lib/julia/libcurl.so.4': No such file or directory
		# so whoever links before make must also mkdir, and the gate says so
		# instead of letting the runner discover it.
		for fn in $producers; do
			body=$(awk -v f="$fn" '
				index($0, f"() {") == 1 { inb = 1; next }
				inb && /^\}/ { inb = 0 }
				inb' "$RECIPE")
			if printf '%s\n' "$body" | grep -q 'mkdir -p'; then
				printf '  OK    %s creates the directory it links into\n' "$fn"
			else
				printf '  FAIL  %s links into a directory it never creates\n' "$fn"
				soname_fail=1
			fi
		done
	fi
	echo
else
	sed 's/^/  /' "$WORK/sonames.txt"
	echo "  FAIL  the demanded sonames could not be read from the staged tree"
	soname_fail=1
fi

# ---- declared packages must exist in the Termux repository ----
echo
echo "===== declared packages ====="
repo_fail=0
for pkg in $(grep -h '^TERMUX_PKG_DEPENDS=\|^TERMUX_PKG_BUILD_DEPENDS=' "$RECIPE" \
	| sed 's/^[^=]*="//; s/"$//' | tr ',' '\n' | sed 's/^ *//; s/ *$//' | grep -v '^$'); do
	# version predicates and soname suffixes are not package names
	base="$(printf '%s' "$pkg" | sed -E 's/[<>(].*$//; s/\*.*$//')"
	[ -n "$base" ] || continue
	cand="$(apt-cache policy "$base" 2>/dev/null | awk '/Candidate:/{print $2}')"
	if [ -z "$cand" ] || [ "$cand" = "none" ]; then
		printf 'FAIL  %-24s not in the Termux apt repository\n' "$base"
		repo_fail=$((repo_fail + 1))
	else
		printf 'OK    %-24s %s\n' "$base" "$cand"
	fi
done

echo
echo "===== Bionic futimes compatibility ====="
futimes_fail=0
runtime_deps=$(TERMUX_ARCH="$REHEARSAL_ARCH" bash -c \
	'source "$1"; printf "%s" "${TERMUX_PKG_DEPENDS:-}"' _ "$RECIPE")
case ", $runtime_deps," in
	*,\ libandroid-utimes,*)
		utimes_library="$PREFIX/lib/libandroid-utimes.so"
		if [ -s "$utimes_library" ] && \
			"$PREFIX/bin/readelf" --dyn-syms --wide "$utimes_library" 2>/dev/null |
			awk '$4 == "FUNC" && $7 != "UND" && $8 == "futimes" { found = 1 } END { exit !found }'; then
			echo "PASS  the recipe depends on libandroid-utimes and the ABI exports futimes"
		else
			echo "FAIL  libandroid-utimes or its futimes export is missing for $REHEARSAL_ARCH"
			futimes_fail=1
		fi
		;;
	*)
		echo "FAIL  Julia's runtime dependencies omit libandroid-utimes"
		futimes_fail=1
		;;
esac

echo
echo "===== summary ====="
printf 'patches_applied=%s patch_failures=%s endian=%s goals=%s pipes=%s pre_rc=%s conf_rc=%s make_user=%s make_inc_parse=%s loader_arch=%s lbt_arch=%s lbt_pic=%s dep_failures=%s deps_patch_misses=%s dep_patch_failures=%s llvm_patch=%s resolution=%s triplet=%s sonames=%s repo_failures=%s futimes=%s\n' \
	"$applied_count" "$patch_fail" "$endian_fail" "$goal_fail" "$pipe_fail" "$PRE_RC" "$CONF_RC" "$make_user_fail" "$inc_fail" "$loader_fail" "$lbt_fail" "$lbt_pic_fail" "$dep_fail" "$ext_fail" "$dep_patch_fail" "$llvm_patch_fail" "$lib_fail" "$triplet_fail" "$soname_fail" "$repo_fail" "$futimes_fail"
if [ "$patch_fail" -gt 0 ] || [ "$endian_fail" -gt 0 ] || [ "$goal_fail" -gt 0 ] || [ "$pipe_fail" -gt 0 ] || [ "$PRE_RC" != 0 ] || [ "$CONF_RC" != 0 ] \
	|| [ "$make_user_fail" -gt 0 ] || [ "$inc_fail" -gt 0 ] || [ "$loader_fail" -gt 0 ] || [ "$dep_fail" -gt 0 ] \
	|| [ "$lbt_fail" -gt 0 ] || [ "$lbt_pic_fail" -gt 0 ] \
	|| [ "$ext_fail" -gt 0 ] || [ "$dep_patch_fail" -gt 0 ] || [ "$llvm_patch_fail" -gt 0 ] || [ "$lib_fail" -gt 0 ] \
	|| [ "$triplet_fail" -gt 0 ] || [ "$soname_fail" -gt 0 ] || [ "$repo_fail" -gt 0 ] || [ "$futimes_fail" -gt 0 ]; then
	echo "GATE: FAIL — fix the recipe before launching any build"
	exit 5
fi
echo "GATE: PASS (every package and bundled-dependency patch applies, including the pinned LLVM rtdyld patch; endianness settles little-endian; recipe goals need no network downloads; configure produces a valid Make.user; Julia's loader trampoline and libblastrampoline architecture checks pass; system dependencies, Bionic futimes and sonames resolve)"
exit 0
