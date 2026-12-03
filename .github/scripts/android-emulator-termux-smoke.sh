#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

TERMUX_PREFIX=/data/data/com.termux/files/usr
REPO_ROOT=/data/local/tmp/julia-termux-ci
JULIA_DEB="${1:?usage: android-emulator-termux-smoke.sh PATH/TO/julia.deb}"

export PREFIX="$TERMUX_PREFIX"
export HOME=/data/data/com.termux/files/home
export TMPDIR="$PREFIX/tmp"
export PATH="$PREFIX/bin:$PREFIX/bin/applets:/system/bin:/system/xbin"
export LD_LIBRARY_PATH="$PREFIX/lib:$PREFIX/lib/julia"
export LD_PRELOAD="$PREFIX/lib/libtermux-exec.so"
export TCR_NICE=19 TCR_JOBS=1 TCR_RSS_LIMIT_MB=2560 TCR_MIN_RAM_MB=512
export JULIA_CPU_TARGET=generic JULIA_NUM_THREADS=1 JULIA_NUM_PRECOMPILE_TASKS=1
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
export TIMEOUT=900 JULIAC_TIMEOUT=1800 FACTORY_SMOKE_TIMEOUT=1800

mkdir -p "$TMPDIR"
echo "== Android emulator Termux smoke =="
echo "Julia package: $JULIA_DEB"
echo "limits: jobs=$TCR_JOBS rss=${TCR_RSS_LIMIT_MB}MB reserve=${TCR_MIN_RAM_MB}MB"

# Julia itself and LLVM are already in the downloaded package. Termux's
# prebuilt compiler is needed for the small juliac smoke; it does not build
# Julia or LLVM from source.
pkg update -y
pkg install -y clang

bash "$REPO_ROOT/scripts/device-smoke.sh" "$JULIA_DEB" --network --runtests
bash "$REPO_ROOT/smoke/factory-libraries/run.sh"
echo "ANDROID EMULATOR SMOKE: PASS"
