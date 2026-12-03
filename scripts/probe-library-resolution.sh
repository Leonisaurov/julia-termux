#!/data/data/com.termux/files/usr/bin/bash
# Does this machine's dynamic loader resolve the libraries Julia looks up by
# soname, and does the lookup land on a file that exists?
#
# Why this exists: base/Makefile:166 runs `libwhich -p <soname> 2>/dev/null` for
# every USE_SYSTEM_* library and turns an empty answer into
#	"System library symlink failure: Unable to locate libpcre2-8.so on your
#	system!" + false (run 37811196090, 47 minutes into a build, with the
#	loader's own reason thrown away by that 2>/dev/null).  Nothing in the
#	message says whether dlopen failed, whether it answered with a name that is
#	not a path, or whether the file was unreadable.  A fresh process per
#	library, one small clang call and the loader's stderr visible answers it in
#	seconds.
#
# Every stage is reported before the next one runs, because the failure mode
# found in run 37811196090 killed the tool without printing anything: a stdout
# line is only trustworthy if the protocol guarantees it was flushed, and an
# empty stdout means the binary never reached main().
#
# The built-in probe is libwhich's patched `-p` algorithm (dlopen the soname,
# then walk dl_iterate_phdr and ask each recorded image about its handle with
# RTLD_NOLOAD), compiled by the clang this environment builds with, so it
# carries the same PT_INTERP, RUNPATH and DT_NEEDED as the binary
# deps/libwhich.mk produces.
#
# Usage: bash scripts/probe-library-resolution.sh [--tree DIR] [--src-dir DIR]
#	--tree DIR     staged and configured julia source tree: the names to probe
#	               are derived from its base/Makefile and Make.inc by
#	               scripts/symlinked-libraries.sh, which is the only way to keep
#	               this list in step with what the build actually asks
#	--src-dir DIR  DIR holds libwhich.c (the pinned upstream source); the real
#	               tool is built and run too, and its output goes through the
#	               shell chain base/Makefile applies to it.
#	--patch FILE   deps patch to apply to that source before building it.
#   PROBE_LIBS="..."  the names to probe, where no tree is available: the lint
#	               job derives them and hands the build job that list
#   PROBE_KEEP=1      leave the workdir in place for inspection
set -uo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LW_SRC=""
LW_PATCH=""
TREE=""
while [ $# -gt 0 ]; do
	case "$1" in
		--tree) TREE="${2:?--tree needs the staged julia source directory}"; shift 2 ;;
		--src-dir) LW_SRC="${2:?--src-dir needs a directory}"; shift 2 ;;
		--patch) LW_PATCH="${2:?--patch needs a file}"; shift 2 ;;
		-h|--help) sed -n '2,37p' "$0"; exit 0 ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done

WORK="$(mktemp -d "${TMPDIR:-$PREFIX/tmp}/libprobe.XXXXXX")"
cleanup() {
	if [ "${PROBE_KEEP:-0}" = 1 ]; then echo "# workdir kept at $WORK"; else rm -rf "$WORK"; fi
}
trap cleanup EXIT

# There is deliberately no built-in list here.  A list maintained by hand drifts
# from the build it is supposed to predict, and the drift costs a full run: this
# script watched libopenblas.so while julia-base died on libblas.so
# (run 37823556050).  So the names come from base/Makefile, either by deriving
# them from a staged tree or from the list the lint job derived and handed over.
if [ -n "$TREE" ]; then
	LIBS=$(bash "$REPO_ROOT/scripts/symlinked-libraries.sh" "$TREE") || {
		echo "PROBE: FAIL — the list of names could not be derived from $TREE"
		exit 2
	}
elif [ -n "${PROBE_LIBS:-}" ]; then
	LIBS="$PROBE_LIBS"
else
	echo "PROBE: FAIL — pass --tree DIR, or PROBE_LIBS with the list scripts/symlinked-libraries.sh" \
		"derived from base/Makefile; probing a list of our own invention is how" \
		"the libblas.so failure reached a build in the first place" >&2
	exit 2
fi

cat > "$WORK/probe.c" <<'EOF'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <link.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

struct probe_names {
	const char **items;
	size_t length;
	size_t capacity;
};

static int is_android_linker(const char *path)
{
	const char *base = path;
	for (const char *p = path; *p; p++)
		if (*p == '/') base = p + 1;
	return strcmp(base, "linker") == 0 || strcmp(base, "linker64") == 0;
}

static int maps_requested_file(const char *mapped, const char *requested)
{
	if (strcmp(mapped, requested) == 0) return 1;
	const char *base = strrchr(mapped, '/');
	base = base ? base + 1 : mapped;
	if (requested[0] != '/' && !strchr(requested, '/') &&
	    strcmp(base, requested) == 0) return 1;
	const char *slash = strrchr(mapped, '/');
	char *candidate;
	if (requested[0] == '/') {
		candidate = strdup(requested);
	} else {
		if (!slash || strchr(requested, '/')) return 0;
		size_t directory_length = (size_t)(slash - mapped);
		size_t requested_length = strlen(requested);
		candidate = malloc(directory_length + requested_length + 2);
		if (candidate) {
			memcpy(candidate, mapped, directory_length);
			candidate[directory_length] = '/';
			memcpy(candidate + directory_length + 1, requested, requested_length + 1);
		}
	}
	if (!candidate) return 0;
	struct stat mapped_stat, candidate_stat;
	int same = stat(mapped, &mapped_stat) == 0 &&
		stat(candidate, &candidate_stat) == 0 &&
		mapped_stat.st_dev == candidate_stat.st_dev &&
		mapped_stat.st_ino == candidate_stat.st_ino;
	free(candidate);
	return same;
}

static int count_images(struct dl_phdr_info *info, size_t size, void *data)
{
	(void)info;
	(void)size;
	size_t *count = data;
	(*count)++;
	return 0;
}

static int collect(struct dl_phdr_info *info, size_t size, void *data)
{
	(void)size;
	struct probe_names *names = data;
	if (names->length >= names->capacity) return 1;
	names->items[names->length++] = info->dlpi_name;
	return names->length == names->capacity;
}

int main(int argc, char **argv)
{
	if (argc != 2) { fprintf(stderr, "usage: probe <soname>\n"); return 2; }
	void *h = dlopen(argv[1], RTLD_LAZY);
	/* Reported before anything else can kill this process: "LOAD <name> ok"
	 * means the loader found the library, whatever the answer is after it
	 * means it did not, and no line at all means main() never ran. */
	printf("LOAD %s %s\n", argv[1], h ? "ok" : dlerror());
	fflush(stdout);
	if (!h) return 1;
	size_t n_names = 0;
	dl_iterate_phdr(count_images, &n_names);
	const char **items = calloc(n_names, sizeof(*items));
	if (n_names && !items) { fprintf(stderr, "out of memory collecting loader images\n"); return 2; }
	struct probe_names images = { items, 0, n_names };
	dl_iterate_phdr(collect, &images);
	printf("MAPS %zu\n", images.length);
	fflush(stdout);
	const char *found = NULL;
	for (size_t i = 0; i < images.length; i++) {
		/* The main executable and the [vdso] carry no path here. */
		if (images.items[i][0] != '/') continue;
		/* The Android linker cannot be the requested Termux library. */
		if (is_android_linker(images.items[i])) continue;
		/* Bionic/QEMU crashes when reopening mapped images. Match the requested
		 * name against the mapped path or a same-inode symlink beside it. */
		if (maps_requested_file(images.items[i], argv[1])) {
			found = images.items[i];
			break;
		}
	}
	if (!found) { printf("NOMATCH %s loaded, but no mapped image carries that handle\n", argv[1]); return 1; }
	if (access(found, F_OK) != 0) { printf("NOTHERE %s loader answered \"%s\", which does not exist\n", argv[1], found); return 1; }
	printf("RESOLVED %s %s\n", argv[1], found);
	return 0;
}
EOF

PROBE_CC="${PROBE_CC:-${CC:-clang}}"
if ! "$PROBE_CC" -std=gnu11 -Wall -O0 -o "$WORK/probe" "$WORK/probe.c" 2>"$WORK/build.txt"; then
	echo "FAIL  the probe itself does not compile in this environment"
	sed 's/^/        /' "$WORK/build.txt" | head -10
	exit 2
fi

# A 32-bit Android linker can start on the matching 64-bit Linux runner, but
# some 32-bit Bionic processes crash in the host kernel's native compat path.
# QEMU user mode executes these tiny loader probes against the exact same
# Android system image and Termux prefix without emulating the Julia build.
run_target() {
	if [ -n "${TERMUX_JULIA_QEMU_USER:-}" ]; then
		env -u LD_PRELOAD -u LD_LIBRARY_PATH "$TERMUX_JULIA_QEMU_USER" -L / \
			-E "LD_LIBRARY_PATH=$PREFIX/lib" "$@"
	else
		"$@"
	fi
}

# The real tool, if a source directory was handed over.
LW=""
if [ -n "$LW_SRC" ]; then
	cp -a "$LW_SRC" "$WORK/libwhich"
	if [ -n "$LW_PATCH" ]; then
		if ! (cd "$WORK/libwhich" && patch -p1 -f < "$LW_PATCH" > "$WORK/lw-patch.txt" 2>&1); then
			echo "FAIL  $(basename "$LW_PATCH") does not apply to the libwhich source"
			sed 's/^/        /' "$WORK/lw-patch.txt" | head -6
			exit 2
		fi
	fi
	if ! make -C "$WORK/libwhich" CC="$PROBE_CC" libwhich > "$WORK/lw-build.txt" 2>&1; then
		echo "FAIL  libwhich does not build in this environment"
		tail -12 "$WORK/lw-build.txt" | sed 's/^/        /'
		exit 2
	fi
	LW="$WORK/libwhich/libwhich"
fi

echo "===== loader resolution probe ====="
echo "env:  LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-<unset>}  LD_PRELOAD=${LD_PRELOAD:-<unset>}"
echo "linker: $(ls -l /system/bin/linker64 2>/dev/null | sed 's/^.*linker64/linker64/' || echo 'no /system/bin/linker64')"
for cfg in /linkerconfig/ld.config.txt /system/etc/ld.config.txt; do
	if ls -d "$cfg" >/dev/null 2>&1; then echo "config: $cfg readable"
	elif [ -e "$(dirname "$cfg")" ]; then echo "config: $cfg not readable by this uid"
	else echo "config: $cfg absent"; fi
done
readelf -d "$WORK/probe" | grep -E 'RUNPATH|RPATH|NEEDED' | sed 's/^/self:   /'
readelf -lW "$WORK/probe" | sed -n 's@.*\[Requesting program interpreter: \(.*\)\]@self:   interp  \1@p'
[ -n "$LW" ] && readelf -d "$LW" | grep -E 'RUNPATH|RPATH|NEEDED' | sed 's/^/libwhich: /'

fail=0
# Say which names the derivation produced: a build job that silently received an
# empty list would otherwise report a pass over nothing.
printf 'names: %s\n' "$(printf '%s\n' $LIBS | sort | paste -sd' ' -)"

# Before blaming dlopen: does a binary built here even reach main()?  A dead-on-
# arrival binary makes every library below look unresolvable.
ctrl=$(run_target "$WORK/probe" 2>"$WORK/ctrl.txt"); ctrl_rc=$?
if [ "$ctrl_rc" -eq 2 ]; then
	printf 'CTRL  %-28s a freshly built binary reaches main() here\n' "startup"
else
	printf 'FAIL  %-28s a freshly built binary exits %s without reaching main():\n' "startup" "$ctrl_rc"
	[ -n "$ctrl" ] && printf '%s\n' "$ctrl" | sed 's/^/         stdout: /' | head -4
	sed 's/^/         stderr: /' "$WORK/ctrl.txt" | head -8
	fail=$((fail + 1))
fi

for lib in $LIBS; do
	# An absent file is not "nothing to check": base/Makefile asks the loader for
	# this exact name and aborts julia-base when the answer is empty, so a name
	# the prefix does not carry means the recipe fails to depend on the package
	# that owns it.
	if [ ! -e "$PREFIX/lib/$lib" ] && [ ! -e "$PREFIX/lib/julia/$lib" ]; then
		printf 'FAIL  %-28s MISS: absent from %s/lib\n' "$lib" "$PREFIX"
		fail=$((fail + 1))
		continue
	fi
	out=$(run_target "$WORK/probe" "$lib" 2>"$WORK/stderr.txt"); rc=$?
	first=$(printf '%s\n' "$out" | sed -n '1p')
	case "$first" in
	"LOAD $lib ok")
		path=$(printf '%s\n' "$out" | sed -n 's@^RESOLVED '"$lib"' @@p')
		if [ -n "$path" ]; then
			printf 'OK    %-28s loader bound %s\n' "$lib" "$path"
		else
			printf 'FAIL  %-28s loaded (rc=%s) but the handle matched no mapped image\n' \
				"$lib" "$rc"
			printf '%s\n' "$out" | sed -n '2,5p' | sed 's/^/         probe:  /'
			fail=$((fail + 1))
		fi
		;;
	"LOAD $lib "*)
		printf 'FAIL  %-28s dlopen failed: %s\n' "$lib" "${first#LOAD $lib }"
		sed 's/^/         stderr: /' "$WORK/stderr.txt" | head -8
		ls -l "$PREFIX/lib/$lib" 2>/dev/null | sed 's/^/         file:  /'
		fail=$((fail + 1))
		;;
	*)
		printf 'FAIL  %-28s the probe printed nothing (rc=%s): it died before main()\n' "$lib" "$rc"
		sed 's/^/         stderr: /' "$WORK/stderr.txt" | head -8
		ls -l "$PREFIX/lib/$lib" 2>/dev/null | sed 's/^/         file:  /'
		fail=$((fail + 1))
		;;
	esac

	# The consumer's own shell statement: base/Makefile asks libwhich, sends its
	# stderr to /dev/null and only tests `[ -e "$REALPATH" ]`.  Reproduce that,
	# then the resolve_path chain it runs on the answer.
	if [ -n "$LW" ]; then
		REALPATH=$(run_target "$LW" -p "$lib" 2>"$WORK/lw-stderr.txt"); lw_rc=$?
		if [ ! -e "$REALPATH" ]; then
			printf 'FAIL  %-28s libwhich -p rc=%s answered "%s"\n' "$lib" "$lw_rc" "$REALPATH"
			sed 's/^/         stderr: /' "$WORK/lw-stderr.txt" | head -8
			fail=$((fail + 1))
			continue
		fi
		lw_wd="$(pwd)"
		lw_link="$(readlink -n "$REALPATH" || true)"
		[ -n "$lw_link" ] && { lw_wd="$(dirname "$REALPATH")"; REALPATH="$lw_link"; }
		printf '%s\n' "$REALPATH" | grep -q '^/' || REALPATH="$lw_wd/$REALPATH"
		lw_soname=$(objdump -p "$REALPATH" 2>/dev/null | awk '/SONAME/ {print $2}')
		if [ -n "$lw_soname" ] && [ -e "$(dirname "$REALPATH")/$lw_soname" ]; then
			REALPATH="$(dirname "$REALPATH")/$lw_soname"
		fi
		printf 'TOOL  %-28s symlink target %s\n' "$lib" "$REALPATH"
	fi
done

n_probed=$(printf '%s\n' $LIBS | wc -l)
echo "-- $n_probed soname(s) probed, $fail failure(s) --"
if [ "$fail" -gt 0 ]; then
	echo "PROBE: FAIL — base/Makefile would abort julia-base on these; see the loader messages above"
	exit 5
fi
echo "PROBE: PASS (every library Julia symlinks loads by soname and the loader names a file that exists)"
exit 0
