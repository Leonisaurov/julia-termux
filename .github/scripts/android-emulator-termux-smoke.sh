#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

TERMUX_PREFIX=/data/data/com.termux/files/usr
GUEST_PREFIX=/data/data/com.termux/files/usr
REMOTE_DIR=/data/local/tmp/julia-termux-ci
ROOTFS_TAR="${1:?usage: android-emulator-termux-smoke.sh ARM64_ROOTFS_TAR FACTORY_WORKDIR}"
FACTORY_WORKDIR="${2:?usage: android-emulator-termux-smoke.sh ARM64_ROOTFS_TAR FACTORY_WORKDIR}"
HOST_TOOLS_TAR="${3:?usage: android-emulator-termux-smoke.sh ARM64_ROOTFS_TAR FACTORY_WORKDIR HOST_TOOLS_TAR}"
JULIA_DEB="$REMOTE_DIR/julia_1.12.6_aarch64.deb"
ARM_ROOT="$HOME/julia-termux-arm64-root"
ARM_PREFIX="$ARM_ROOT/data/data/com.termux/files/usr"
FACTORY_ROOT="$ARM_PREFIX/tmp/$FACTORY_WORKDIR"
EMPTY_DEPOT="$FACTORY_ROOT/empty-depot"
FACTORY_DEPOT="$FACTORY_ROOT/factory-depot"
FACTORY_PROJECT="$FACTORY_ROOT/factory-project"

export PREFIX="$TERMUX_PREFIX"
export HOME=/data/data/com.termux/files/home
HOST_TOOLS_DIR="$HOME/.cache/julia-termux-ci/termux-x86-host-tools"
export TMPDIR="$TERMUX_PREFIX/tmp"
export PATH="$TERMUX_PREFIX/bin:$TERMUX_PREFIX/bin/applets:/system/bin:/system/xbin"
export LD_LIBRARY_PATH="$TERMUX_PREFIX/lib:$TERMUX_PREFIX/lib/julia"
export LD_PRELOAD="$TERMUX_PREFIX/lib/libtermux-exec.so"
export DEBIAN_FRONTEND=noninteractive
export TCR_NICE=19 TCR_JOBS=1 TCR_RSS_LIMIT_MB=1536 TCR_MIN_RAM_MB=512

[[ -s "$ROOTFS_TAR" && -s "$JULIA_DEB" && -s "$HOST_TOOLS_TAR" ]] || {
	echo "ARM64 rootfs, Julia package, or offline Termux host package bundle is missing" >&2
	exit 2
}
[[ "$FACTORY_WORKDIR" =~ ^julia-smoke\.[A-Za-z0-9]+$ ]] || {
	echo "factory depot workdir name is invalid" >&2
	exit 2
}
echo "== Android x86_64 Termux host; ARM64 guest via PRoot + QEMU user mode"
echo "limits: jobs=$TCR_JOBS rss=${TCR_RSS_LIMIT_MB}MB reserve=${TCR_MIN_RAM_MB}MB"
df -h "$HOME"

echo "== Install verified prebuilt QEMU, PRoot, and tcr tools offline"
mkdir -p "$HOST_TOOLS_DIR"
timeout --signal=TERM --kill-after=10s 180s \
	nice -n 19 tar -xzf "$HOST_TOOLS_TAR" -C "$HOST_TOOLS_DIR"
deb_count="$(find "$HOST_TOOLS_DIR/debs" -maxdepth 1 \
	-type f -name '*.deb' | wc -l)"
[[ "$deb_count" -ge 3 ]] || {
	echo "offline Termux package bundle is incomplete ($deb_count .debs)" >&2
	exit 3
}
for root in proot qemu-user-aarch64 util-linux; do
	root_deb="$(find "$HOST_TOOLS_DIR/debs" -maxdepth 1 \
		-type f -name "${root}_*.deb" -print -quit)"
	[[ -n "$root_deb" ]] || {
		echo "offline Termux package bundle is missing $root" >&2
		exit 3
	}
done
timeout --signal=TERM --kill-after=10s 600s \
	nice -n 19 "$TERMUX_PREFIX/bin/dpkg" \
		--force-confdef --force-confold -i \
		"$HOST_TOOLS_DIR"/debs/*.deb
QEMU_BIN="$(command -v qemu-aarch64)"
PROOT="$(command -v proot)"
TASKSET="$(command -v taskset)"
SETSID="$(command -v setsid)"

[[ -x "$QEMU_BIN" && -x "$PROOT" && -x "$TASKSET" && -x "$SETSID" ]] || {
	echo "Termux did not install QEMU, PRoot, or the tcr util-linux tools" >&2
	exit 4
}
"$QEMU_BIN" --version | sed -n '1p'
"$PROOT" --version | sed -n '1p'

echo "== Unpack the pinned ARM64 Bionic runtime"
rm -rf "$ARM_ROOT"
mkdir -p "$ARM_ROOT"
timeout --signal=TERM --kill-after=10s 300s \
	nice -n 19 tar -xzf "$ROOTFS_TAR" -C "$ARM_ROOT"
[[ -x "$ARM_PREFIX/bin/dpkg" && -x "$ARM_PREFIX/bin/julia" && \
   -s "$ARM_ROOT/system/bin/linker64" ]] || {
	echo "ARM64 guest rootfs is incomplete" >&2
	exit 5
}
mkdir -p "$EMPTY_DEPOT"

QEMU_ENV="-L / -E HOME=/data/data/com.termux/files/home -E PREFIX=$GUEST_PREFIX -E TERMUX_PREFIX=$GUEST_PREFIX -E TMPDIR=$GUEST_PREFIX/tmp -E PATH=$GUEST_PREFIX/bin:$GUEST_PREFIX/bin/applets:/system/bin:/system/xbin -E LD_LIBRARY_PATH=$GUEST_PREFIX/lib:$GUEST_PREFIX/lib/julia -E LD_PRELOAD=$GUEST_PREFIX/lib/libtermux-exec.so"
PROOT_ARGS=(
	--kill-on-exit
	--link2symlink
	--sysvipc
	--change-id=0:0
	--cwd=/
	--rootfs="$ARM_ROOT"
	--bind=/dev
	--bind=/proc
	--bind=/sys
	--bind=/data/local/tmp
	--qemu="qemu-aarch64 $QEMU_ENV"
)

run_arm64() {
	local limit_seconds="$1"
	shift
	timeout --signal=TERM --kill-after=10s "${limit_seconds}s" \
		bash "$REMOTE_DIR/tcr" \
			-n "$TCR_NICE" -j "$TCR_JOBS" \
			-m "$TCR_RSS_LIMIT_MB" -r "$TCR_MIN_RAM_MB" -- \
			"$PROOT" "${PROOT_ARGS[@]}" "$@"
}

echo "== Verify target dpkg architecture and install the exact release .deb"
architecture="$(run_arm64 300 "$GUEST_PREFIX/bin/dpkg" --print-architecture)"
[[ "$architecture" == aarch64 ]] || {
	echo "unexpected ARM64 rootfs dpkg architecture: $architecture" >&2
	exit 6
}
echo "PASS: ARM64 dpkg architecture — $architecture"
run_arm64 600 "$GUEST_PREFIX/bin/dpkg" -i "$JULIA_DEB"

echo "== Launch Julia and run the factory libraries from existing caches only"
run_arm64 300 "$GUEST_PREFIX/bin/env" \
	JULIA_DEPOT_PATH="$GUEST_PREFIX/tmp/$FACTORY_WORKDIR/empty-depot:$GUEST_PREFIX/tmp/$FACTORY_WORKDIR/factory-depot:$GUEST_PREFIX/share/julia" \
	JULIA_PKG_OFFLINE=true JULIA_PKG_PRECOMPILE_AUTO=0 \
	JULIA_CPU_TARGET=generic JULIA_NUM_THREADS=1 JULIA_NUM_PRECOMPILE_TASKS=1 \
	OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
	"$GUEST_PREFIX/bin/julia" --startup-file=no --version

run_arm64 1800 "$GUEST_PREFIX/bin/env" \
	JULIA_DEPOT_PATH="$GUEST_PREFIX/tmp/$FACTORY_WORKDIR/empty-depot:$GUEST_PREFIX/tmp/$FACTORY_WORKDIR/factory-depot:$GUEST_PREFIX/share/julia" \
	JULIA_PKG_OFFLINE=true JULIA_PKG_PRECOMPILE_AUTO=0 \
	JULIA_CPU_TARGET=generic JULIA_NUM_THREADS=1 JULIA_NUM_PRECOMPILE_TASKS=1 \
	OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
	"$GUEST_PREFIX/bin/julia" --startup-file=no \
		--project="$GUEST_PREFIX/tmp/$FACTORY_WORKDIR/factory-project" \
		--compiled-modules=strict --pkgimages=existing \
		"$REMOTE_DIR/factory-libraries/acceptance.jl"

compiled_images="$(find "$EMPTY_DEPOT/compiled" -type f \
	\( -name '*.ji' -o -name '*.so' \) -print -quit 2>/dev/null || true)"
[[ -z "$compiled_images" ]] || {
	echo "FAIL: the Android emulator generated package images in the empty depot" >&2
	exit 7
}
echo "PASS: no package images were compiled in the empty depot"
echo "ANDROID EMULATOR ARM64 FACTORY SMOKE: PASS"
