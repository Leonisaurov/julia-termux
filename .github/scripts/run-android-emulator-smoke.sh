#!/usr/bin/env bash
set -euo pipefail

TERMUX_APK="${1:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR}"
JULIA_DEB="${2:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR}"
ARM64_ROOTFS_TAR="${3:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR FACTORY_WORKDIR_FILE}"
FACTORY_WORKDIR_FILE="${4:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR FACTORY_WORKDIR_FILE}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REMOTE_DIR=/data/local/tmp/julia-termux-ci
ANDROID_SERIAL="${ANDROID_SERIAL:-emulator-5554}"
LOG_PATH="${ANDROID_LOG_PATH:-${RUNNER_TEMP:-/tmp}/android-emulator-logcat.txt}"

capture_logcat() {
	adb -s "$ANDROID_SERIAL" logcat -d -t 4000 >"$LOG_PATH" 2>/dev/null || true
}
trap capture_logcat EXIT

[[ -s "$TERMUX_APK" && -s "$JULIA_DEB" && -s "$ARM64_ROOTFS_TAR" && -s "$FACTORY_WORKDIR_FILE" ]] || {
	echo "Termux APK, Julia package, ARM64 rootfs, or workdir name is missing" >&2
	exit 2
}
FACTORY_WORKDIR="$(cat "$FACTORY_WORKDIR_FILE")"
[[ "$FACTORY_WORKDIR" =~ ^julia-smoke\.[A-Za-z0-9]+$ ]] || {
	echo "factory depot workdir name is invalid" >&2
	exit 2
}

adb -s "$ANDROID_SERIAL" wait-for-device
booted=0
for _ in $(seq 1 120); do
	if [[ "$(adb -s "$ANDROID_SERIAL" shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]; then
		booted=1
		break
	fi
	sleep 2
done
[[ "$booted" == 1 ]] || { echo "Android emulator did not finish booting" >&2; exit 3; }

abi="$(adb -s "$ANDROID_SERIAL" shell getprop ro.product.cpu.abi | tr -d '\r')"
abilist="$(adb -s "$ANDROID_SERIAL" shell getprop ro.product.cpu.abilist | tr -d '\r')"
[[ "$abi" == x86_64 ]] || {
	echo "Android emulator must run the native x86_64 Termux host (primary=$abi, supported=$abilist)" >&2
	exit 3
}
echo "Android emulator primary ABI: $abi"
echo "Android emulator supported ABIs: $abilist"

echo "== Install the native x86_64 Termux app"
adb -s "$ANDROID_SERIAL" install -r "$TERMUX_APK"
uid="$(adb -s "$ANDROID_SERIAL" shell run-as com.termux id -u | tr -d '\r')"
[[ "$uid" =~ ^[0-9]+$ ]] || {
	echo "the pinned Termux debug APK does not allow run-as" >&2
	exit 4
}
echo "Termux app uid: $uid"
adb -s "$ANDROID_SERIAL" shell monkey -p com.termux 1

ready=0
for _ in $(seq 1 120); do
	if adb -s "$ANDROID_SERIAL" shell run-as com.termux /system/bin/sh -c \
		'test -x /data/data/com.termux/files/usr/bin/bash' >/dev/null 2>&1; then
		ready=1
		break
	fi
	sleep 2
done
[[ "$ready" == 1 ]] || {
	echo "native Termux x86_64 bootstrap did not finish within four minutes" >&2
	adb -s "$ANDROID_SERIAL" logcat -d -t 600 | tail -120 >&2 || true
	exit 5
}

echo "== Push the verified ARM64 guest and cache-only acceptance files"
adb -s "$ANDROID_SERIAL" shell mkdir -p "$REMOTE_DIR/factory-libraries"
adb -s "$ANDROID_SERIAL" push "$ARM64_ROOTFS_TAR" "$REMOTE_DIR/arm64-rootfs.tar.gz"
adb -s "$ANDROID_SERIAL" push "$JULIA_DEB" "$REMOTE_DIR/julia_1.12.6_aarch64.deb"
adb -s "$ANDROID_SERIAL" push "$REPO_ROOT/scripts/tcr" "$REMOTE_DIR/tcr"
adb -s "$ANDROID_SERIAL" push \
	"$REPO_ROOT/smoke/factory-libraries/acceptance.jl" \
	"$REMOTE_DIR/factory-libraries/acceptance.jl"
adb -s "$ANDROID_SERIAL" push \
	"$REPO_ROOT/smoke/factory-libraries/FactorySet.jl" \
	"$REMOTE_DIR/factory-libraries/FactorySet.jl"
adb -s "$ANDROID_SERIAL" push \
	"$REPO_ROOT/.github/scripts/android-emulator-termux-smoke.sh" \
	"$REMOTE_DIR/android-emulator-termux-smoke.sh"

TERMUX_PREFIX=/data/data/com.termux/files/usr
remote_command="export PREFIX=$TERMUX_PREFIX TERMUX_PREFIX=$TERMUX_PREFIX HOME=/data/data/com.termux/files/home TMPDIR=$TERMUX_PREFIX/tmp PATH=$TERMUX_PREFIX/bin:$TERMUX_PREFIX/bin/applets:/system/bin:/system/xbin LD_LIBRARY_PATH=$TERMUX_PREFIX/lib:$TERMUX_PREFIX/lib/julia LD_PRELOAD=$TERMUX_PREFIX/lib/libtermux-exec.so; exec $TERMUX_PREFIX/bin/bash $REMOTE_DIR/android-emulator-termux-smoke.sh $REMOTE_DIR/arm64-rootfs.tar.gz $FACTORY_WORKDIR"
adb -s "$ANDROID_SERIAL" shell "run-as com.termux /system/bin/sh -c '$remote_command'"
