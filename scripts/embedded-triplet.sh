#!/data/data/com.termux/files/usr/bin/bash
# The platform string the sysimage embeds, as make and Julia's own script compute it.
#
# Why this exists: base/Makefile:85 writes
#	const BUILD_TRIPLET = "$(BB_TRIPLET_LIBGFORTRAN_CXXABI)"
# into build_h.jl, and that variable is a `$(shell ...)` of
# contrib/normalize_triplet.py over `$(HOSTCC) -dumpmachine` (Make.inc:1380) whose
# exit status nothing ever checks.  When the script does not recognise the triple it
# prints "ERROR: Unmatchable platform string '<triple>'!" to *stdout*, so the error
# text becomes the constant; base/binaryplatforms.jl:958 then appends
# "-julia_version+<ver>", `parse(Platform, ...)` finds no match and throws at :769,
# and the bootstrap aborts in sysimage.mk - 47 minutes into run 37841320064, with
# Termux clang's triple `aarch64-unknown-linux-android24` mangled into
# `aarch64-unknown-linux-gnu24` by the patch that tried to fix this one layer too low.
#
# A normalised GNU triplet is checked by round trip through the source helper.
# For this package, the recipe passes an explicit Android/Bionic triplet to make;
# the build's patched Julia parser and its `HostPlatform()` smoke validate it.
#
# Usage: bash scripts/embedded-triplet.sh <staged and configured julia tree>
#   stdout  the triplet on one line, when it is valid
#   stderr  the compiler triple and embedded value; generic triplets also show a round trip
# Exits 2 if the tree is not configured or make refuses to parse it, 1 if the value
# is empty or does not round trip, 0 otherwise.  A caller must never read "no
# output" as "nothing to check".
set -uo pipefail

TREE="${1:?usage: embedded-triplet.sh <julia source tree>}"
TREE="$(cd "$TREE" 2>/dev/null && pwd)" || { echo "FAIL  no such directory: $1" >&2; exit 2; }
for f in Make.inc Make.user contrib/normalize_triplet.py; do
	[ -f "$TREE/$f" ] || { echo "FAIL  $TREE/$f missing: the tree must be patched and configured" >&2; exit 2; }
done

MK="$TREE/rehearse-triplet.mk"
cleanup() { rm -f "$MK"; }
trap cleanup EXIT

{
	echo 'JULIAHOME := $(CURDIR)'
	echo 'include Make.inc'
	# Report the inputs and the output of the assignment Make.inc really makes.
	echo '$(info MACHINE $(BUILD_MACHINE))'
	echo '$(info TRIPLET $(BB_TRIPLET_LIBGFORTRAN_CXXABI))'
# The Termux recipe supplies the canonical Bionic triplet on make's command
# line. When present, report it verbatim; the Julia build itself validates it
# by parsing HostPlatform while generating the sysimage. The upstream generic
# normaliser intentionally maps Android to GNU for ArtifactHub, so it is not a
# round-trip validator for this explicit Bionic value.
if [ -z "${REHEARSAL_BUILD_TRIPLET_OVERRIDE:-}" ]; then
	echo '$(info ROUNDTRIP $(shell $(call invoke_python,$(JULIAHOME)/contrib/normalize_triplet.py) $(BB_TRIPLET_LIBGFORTRAN_CXXABI)))'
fi
	echo 'rehearse-triplet:'
	printf '\t@:\n'
} > "$MK"

make_args=()
if [ -n "${REHEARSAL_BUILD_TRIPLET_OVERRIDE:-}" ]; then
	case "$REHEARSAL_BUILD_TRIPLET_OVERRIDE" in
		BB_TRIPLET_LIBGFORTRAN_CXXABI=*) make_args+=("$REHEARSAL_BUILD_TRIPLET_OVERRIDE") ;;
		*) echo "FAIL  invalid recipe triplet override: $REHEARSAL_BUILD_TRIPLET_OVERRIDE" >&2; exit 2 ;;
	esac
fi
out=$(cd "$TREE" && make -f "$(basename "$MK")" rehearse-triplet "${make_args[@]}" 2>&1)
rc=$?
if [ "$rc" -ne 0 ]; then
	echo "FAIL  make refused to evaluate the triplet (rc=$rc):" >&2
	printf '%s\n' "$out" | tail -12 >&2
	exit 2
fi

field() { printf '%s\n' "$out" | sed -n "s/^$1 //p" | head -1; }
machine=$(field MACHINE)
triplet=$(field TRIPLET)
roundtrip=$(field ROUNDTRIP)

printf 'compiler triple  %s\n' "${machine:-<unknown>}" >&2
printf 'embedded value   %s\n' "${triplet:-<empty>}" >&2
if [ -z "${REHEARSAL_BUILD_TRIPLET_OVERRIDE:-}" ]; then
	printf 'round trip       %s\n' "${roundtrip:-<empty>}" >&2
fi

if [ -z "$triplet" ]; then
	echo "FAIL  BB_TRIPLET_LIBGFORTRAN_CXXABI is empty: contrib/normalize_triplet.py" \
		"produced nothing for triple '$machine', so base/Makefile would embed an empty" \
		"BUILD_TRIPLET" >&2
	exit 1
fi
if [ -n "${REHEARSAL_BUILD_TRIPLET_OVERRIDE:-}" ]; then
	expected=${REHEARSAL_BUILD_TRIPLET_OVERRIDE#*=}
	if [ "$triplet" != "$expected" ]; then
		echo "FAIL  make ignored the recipe's Bionic triplet override (expected '$expected')" >&2
		exit 1
	fi
	printf 'NOTE  Bionic triplet comes from the recipe override; Julia validates its grammar during the build.\n' >&2
	printf '%s\n' "$triplet"
	exit 0
fi
if printf '%s' "$triplet" | grep -q 'ERROR'; then
	echo "FAIL  the embedded BUILD_TRIPLET is a script error message, not a triplet." >&2
	exit 1
fi
if [ "$triplet" != "$roundtrip" ]; then
	echo "FAIL  the embedded triplet is not expressible in the grammar" \
		"base/binaryplatforms.jl parses: round trip gave '$roundtrip'" >&2
	exit 1
fi
printf '%s\n' "$triplet"
