#!/usr/bin/env bash
set -euo pipefail

TERMUX_APK="${1:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR}"
JULIA_DEB="${2:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR}"
ARM64_ROOTFS_TAR="${3:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR FACTORY_WORKDIR_FILE}"
FACTORY_WORKDIR_FILE="${4:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR FACTORY_WORKDIR_FILE}"
HOST_TOOLS_TAR="${5:?usage: $0 TERMUX_X86_64_DEBUG_APK JULIA_DEB ARM64_ROOTFS_TAR FACTORY_WORKDIR_FILE HOST_TOOLS_TAR}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REMOTE_DIR=/data/local/tmp/julia-termux-ci
TERMUX_PREFIX=/data/data/com.termux/files/usr
ANDROID_SERIAL="${ANDROID_SERIAL:-emulator-5554}"
LOG_PATH="${ANDROID_LOG_PATH:-${RUNNER_TEMP:-/tmp}/android-emulator-logcat.txt}"

capture_logcat() {
	adb -s "$ANDROID_SERIAL" logcat -d -t 4000 >"$LOG_PATH" 2>/dev/null || true
}
trap capture_logcat EXIT

[[ -s "$TERMUX_APK" && -s "$JULIA_DEB" && -s "$ARM64_ROOTFS_TAR" && \
	-s "$FACTORY_WORKDIR_FILE" && -s "$HOST_TOOLS_TAR" && -s "$HOST_TOOLS_TAR.sha256" ]] || {
	echo "Termux APK, Julia package, ARM64 rootfs, workdir name, or host package bundle is missing" >&2
	exit 2
}
sha256sum --check "$HOST_TOOLS_TAR.sha256"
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

echo "== Extract the exact x86_64 bootstrap embedded in the verified APK"
bootstrap_work="$(mktemp -d "${RUNNER_TEMP:-/tmp}/termux-x86-bootstrap.XXXXXX")"
bootstrap_prefix="$bootstrap_work/prefix"
bootstrap_tar="$bootstrap_work/termux-x86-bootstrap.tar.gz"
unzip -p "$TERMUX_APK" lib/x86_64/libtermux-bootstrap.so \
	> "$bootstrap_work/libtermux-bootstrap.so"
python3 "$REPO_ROOT/.github/scripts/extract-termux-bootstrap.py" \
	"$bootstrap_work/libtermux-bootstrap.so" "$bootstrap_prefix"
timeout --signal=TERM --kill-after=10s 300s nice -n 19 \
	tar -czf "$bootstrap_tar" -C "$bootstrap_prefix" .
adb -s "$ANDROID_SERIAL" shell mkdir -p "$REMOTE_DIR"
adb -s "$ANDROID_SERIAL" push "$bootstrap_tar" "$REMOTE_DIR/termux-x86-bootstrap.tar.gz"
bootstrap_command="set -eu; mkdir -p $TERMUX_PREFIX /data/data/com.termux/files/home; /system/bin/toybox tar -xzf $REMOTE_DIR/termux-x86-bootstrap.tar.gz -C $TERMUX_PREFIX; test -x $TERMUX_PREFIX/bin/bash"
adb -s "$ANDROID_SERIAL" shell \
	"run-as com.termux /system/bin/sh -c '$bootstrap_command'"
echo "PASS: native x86_64 Termux bootstrap extracted as the app UID"

echo "== Push the verified ARM64 guest and cache-only acceptance files"
adb -s "$ANDROID_SERIAL" shell mkdir -p "$REMOTE_DIR/factory-libraries"
adb -s "$ANDROID_SERIAL" push "$ARM64_ROOTFS_TAR" "$REMOTE_DIR/arm64-rootfs.tar.gz"
adb -s "$ANDROID_SERIAL" push "$JULIA_DEB" "$REMOTE_DIR/julia_1.12.6_aarch64.deb"
adb -s "$ANDROID_SERIAL" push "$HOST_TOOLS_TAR" "$REMOTE_DIR/termux-x86-host-tools.tar.gz"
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

remote_command="export PREFIX=$TERMUX_PREFIX TERMUX_PREFIX=$TERMUX_PREFIX HOME=/data/data/com.termux/files/home TMPDIR=$TERMUX_PREFIX/tmp PATH=$TERMUX_PREFIX/bin:$TERMUX_PREFIX/bin/applets:/system/bin:/system/xbin LD_LIBRARY_PATH=$TERMUX_PREFIX/lib:$TERMUX_PREFIX/lib/julia LD_PRELOAD=$TERMUX_PREFIX/lib/libtermux-exec.so; exec $TERMUX_PREFIX/bin/bash $REMOTE_DIR/android-emulator-termux-smoke.sh $REMOTE_DIR/arm64-rootfs.tar.gz $FACTORY_WORKDIR $REMOTE_DIR/termux-x86-host-tools.tar.gz"
adb -s "$ANDROID_SERIAL" shell "run-as com.termux /system/bin/sh -c '$remote_command'"
