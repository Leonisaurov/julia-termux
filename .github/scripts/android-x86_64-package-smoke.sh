#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

PREFIX=/data/data/com.termux/files/usr
HOME=/data/data/com.termux/files/home
REMOTE_DIR=/data/local/tmp/julia-termux-ci
RUNTIME_DEBS_TAR="${1:?usage: android-x86_64-package-smoke.sh RUNTIME_DEBS_TAR JULIA_DEB TCR}"
JULIA_DEB="${2:?usage: android-x86_64-package-smoke.sh RUNTIME_DEBS_TAR JULIA_DEB TCR}"
TCR="${3:?usage: android-x86_64-package-smoke.sh RUNTIME_DEBS_TAR JULIA_DEB TCR}"
WORK="$PREFIX/tmp/julia-x86_64-package-smoke"
EMPTY_DEPOT="$WORK/empty-depot"

export PREFIX TERMUX_PREFIX="$PREFIX" HOME
export TMPDIR="$PREFIX/tmp"
export PATH="$PREFIX/bin:$PREFIX/bin/applets:/system/bin:/system/xbin"
export LD_LIBRARY_PATH="$PREFIX/lib:$PREFIX/lib/julia"
export LD_PRELOAD="$PREFIX/lib/libtermux-exec.so"
export JULIA_NUM_THREADS=1 JULIA_NUM_PRECOMPILE_TASKS=1
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 JULIA_CPU_TARGET=generic
export TCR_NICE=19 TCR_JOBS=1 TCR_RSS_LIMIT_MB=2048 TCR_MIN_RAM_MB=512

[[ -s "$RUNTIME_DEBS_TAR" && -s "$JULIA_DEB" && -s "$TCR" ]] || {
	echo "runtime dependency archive, Julia .deb, or tcr is missing" >&2
	exit 2
}
[[ "$(dpkg --print-architecture)" == x86_64 ]] || {
	echo "Termux bootstrap is not x86_64" >&2
	exit 3
}

mkdir -p "$WORK/debs" "$EMPTY_DEPOT"
timeout --signal=TERM --kill-after=10s 180s nice -n 19 \
	tar -xzf "$RUNTIME_DEBS_TAR" -C "$WORK"
runtime_debs=("$WORK"/debs/*.deb)
[[ -f "${runtime_debs[0]}" ]] || { echo "no offline runtime .debs were unpacked" >&2; exit 4; }

echo "== Install the offline Termux runtime closure and the built Julia .deb"
dpkg --force-depends --unpack "${runtime_debs[@]}" "$JULIA_DEB"
# Bootstrap's OpenSSL config differs from the package's version. CI has no
# operator to answer dpkg's conffile prompt, so keep the installed config and
# let dpkg apply its default for any other conffiles without prompting.
DEBIAN_FRONTEND=noninteractive dpkg --force-confdef --force-confold --configure -a
dpkg -s julia | grep -q '^Status: install ok installed$'

export JULIA_DEPOT_PATH="$EMPTY_DEPOT:$PREFIX/share/julia"
echo "== Run the installed package from an empty user depot using existing images only"
timeout 900 bash "$TCR" \
	-n "$TCR_NICE" -j "$TCR_JOBS" \
	-m "$TCR_RSS_LIMIT_MB" -r "$TCR_MIN_RAM_MB" -- \
	"$PREFIX/bin/julia" --startup-file=no --compiled-modules=strict --pkgimages=existing -e '
using LinearAlgebra
A = [1.0 2.0; 3.0 4.0]
@assert A * A == [7.0 10.0; 15.0 22.0]
println("Julia ", VERSION, " + Termux BLAS: PASS")
touch_path = tempname()
touch_file = Base.Filesystem.open(touch_path,
	Base.Filesystem.JL_O_CREAT | Base.Filesystem.JL_O_WRONLY, 0o600)
try
	Base.Filesystem.touch(touch_file)
finally
	close(touch_file)
end
@assert isfile(touch_path)
rm(touch_path; force=true)
println("Julia Base.Filesystem.touch/futimes on Android: PASS")
'

compiled_images="$(find "$EMPTY_DEPOT/compiled" -type f \
	\( -name '*.ji' -o -name '*.so' \) -print -quit 2>/dev/null || true)"
[[ -z "$compiled_images" ]] || {
	echo "Julia compiled package images in the empty depot" >&2
	exit 5
}
echo "PASS: Julia .deb installed; no Julia package compilation occurred"
rm -rf "$WORK"
