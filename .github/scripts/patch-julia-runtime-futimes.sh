#!/usr/bin/env bash
# Add the Termux compatibility library that provides Bionic's API-26 futimes
# to a Julia .deb built before the dependency was added to the recipe. This is
# package post-processing only; it never compiles Julia or LLVM.
set -euo pipefail

deb=${1:?usage: patch-julia-runtime-futimes.sh <deb> <prefix> <scratch-dir>}
prefix=${2:?usage: patch-julia-runtime-futimes.sh <deb> <prefix> <scratch-dir>}
scratch=${3:?usage: patch-julia-runtime-futimes.sh <deb> <prefix> <scratch-dir>}

[[ -s "$deb" && -x "$prefix/bin/patchelf" && -s "$prefix/lib/libandroid-utimes.so" && \
	-s "$prefix/lib/libtermux-exec.so" ]] || {
	echo "the Julia package, Termux patchelf, or libandroid-utimes is missing" >&2
	exit 2
}

work=$(/usr/bin/mktemp -d "$scratch/julia-futimes-package.XXXXXX")
trap '/usr/bin/rm -rf "$work"' EXIT
/usr/bin/mkdir -p "$work/package"
/usr/bin/dpkg-deb --raw-extract "$deb" "$work/package"
payload="$work/package/data/data/com.termux/files/usr"
library=$(/usr/bin/find "$payload/lib/julia" -maxdepth 1 -type f \
	-name 'libjulia-internal.so.*' -print -quit)
[[ -s "$library" ]] || {
	echo "the Julia package has no versioned libjulia-internal.so" >&2
	exit 3
}

# The prefix's patchelf is a Bionic executable. Keep its preload scoped to that
# one invocation so host dpkg-deb and filesystem tools continue using glibc.
run_termux() {
	/usr/bin/env \
		LD_PRELOAD="$prefix/lib/libtermux-exec.so" \
		LD_LIBRARY_PATH="$prefix/lib:$prefix/lib/julia" \
		PATH="$prefix/bin:/usr/bin:/bin" \
		TMPDIR="$prefix/tmp" \
		TERMUX_PREFIX="$prefix" \
		TERMUX_BASE_DIR="$prefix" \
		TERMUX_APP_PACKAGE=com.termux \
		"$prefix/bin/patchelf" "$@"
}

needed=$(run_termux --print-needed "$library")
if ! /usr/bin/grep -Fqx 'libandroid-utimes.so' <<<"$needed"; then
	run_termux --add-needed libandroid-utimes.so "$library"
fi
needed=$(run_termux --print-needed "$library")
/usr/bin/grep -Fqx 'libandroid-utimes.so' <<<"$needed" || {
	echo "libjulia-internal still does not need libandroid-utimes.so" >&2
	exit 4
}

control="$work/package/DEBIAN/control"
[[ -s "$control" ]] || { echo "the Julia package control file is missing" >&2; exit 5; }
depends=$(/usr/bin/dpkg-deb -f "$deb" Depends)
case ", $depends," in
	*,\ libandroid-utimes,*) ;;
	*)
		/usr/bin/grep -q '^Depends:' "$control" || {
			echo "the Julia package has no Depends field to extend" >&2
			exit 5
		}
		/usr/bin/sed -i '/^Depends:/ s/$/, libandroid-utimes/' "$control"
		;;
esac
installed_size=$(/usr/bin/du -sk "$work/package/data" | /usr/bin/cut -f1)
/usr/bin/sed -i "s/^Installed-Size: .*/Installed-Size: $installed_size/" "$control"

patched="$work/$(basename "$deb").patched"
/usr/bin/dpkg-deb --build --root-owner-group "$work/package" "$patched" >/dev/null
[[ "$(/usr/bin/dpkg-deb -f "$patched" Architecture)" == "$(/usr/bin/dpkg-deb -f "$deb" Architecture)" ]] || {
	echo "repackaging changed the Julia package architecture" >&2
	exit 6
}
patched_depends=$(/usr/bin/dpkg-deb -f "$patched" Depends)
case ", $patched_depends," in
	*,\ libandroid-utimes,*) ;;
	*) echo "the repackaged Julia .deb does not depend on libandroid-utimes" >&2; exit 6 ;;
esac
/usr/bin/mv -f "$patched" "$deb"
echo "PASS patched $(basename "$deb"): DT_NEEDED libandroid-utimes.so and runtime dependency"
