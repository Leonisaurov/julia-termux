#!/usr/bin/env bash
set -euo pipefail

TERMUX_APK="${1:?usage: $0 TERMUX_DEBUG_APK JULIA_DEB}"
JULIA_DEB="${2:?usage: $0 TERMUX_DEBUG_APK JULIA_DEB}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TERMUX_PREFIX=/data/data/com.termux/files/usr
REMOTE_DIR=/data/local/tmp/julia-termux-ci
ANDROID_SERIAL="${ANDROID_SERIAL:-emulator-5554}"
LOG_PATH="${ANDROID_LOG_PATH:-${RUNNER_TEMP:-/tmp}/android-emulator-logcat.txt}"

capture_logcat() {
	adb -s "$ANDROID_SERIAL" logcat -d -t 1500 >"$LOG_PATH" 2>/dev/null || true
}
trap capture_logcat EXIT

[[ -s "$TERMUX_APK" && -s "$JULIA_DEB" ]] || {
	echo "Termux APK or Julia package is missing" >&2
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
[[ ",$abilist," == *",arm64-v8a,"* ]] || {
	echo "Android emulator has no ARM64 ABI translation (primary=$abi, supported=$abilist)" >&2
	exit 3
}
echo "Android emulator primary ABI: $abi"
echo "Android emulator supported ABIs: $abilist"

adb -s "$ANDROID_SERIAL" install -r "$TERMUX_APK"
if ! adb -s "$ANDROID_SERIAL" shell run-as com.termux id -u; then
	echo "the pinned Termux debug APK does not allow run-as" >&2
	exit 4
fi
adb -s "$ANDROID_SERIAL" shell monkey -p com.termux 1

ready=0
for _ in $(seq 1 180); do
	if adb -s "$ANDROID_SERIAL" shell run-as com.termux /system/bin/sh -c \
		"test -x $TERMUX_PREFIX/bin/bash" >/dev/null 2>&1; then
		ready=1
		break
	fi
	sleep 2
done
[[ "$ready" == 1 ]] || {
	echo "Termux bootstrap did not finish within six minutes" >&2
	adb -s "$ANDROID_SERIAL" logcat -d -t 300 | tail -100 >&2 || true
	exit 5
}

adb -s "$ANDROID_SERIAL" shell mkdir -p "$REMOTE_DIR/smoke"
adb -s "$ANDROID_SERIAL" push "$REPO_ROOT/scripts" "$REMOTE_DIR/"
adb -s "$ANDROID_SERIAL" push \
	"$REPO_ROOT/smoke/factory-libraries" "$REMOTE_DIR/smoke/"
adb -s "$ANDROID_SERIAL" push \
	"$REPO_ROOT/.github/scripts/android-emulator-termux-smoke.sh" "$REMOTE_DIR/"
adb -s "$ANDROID_SERIAL" push "$JULIA_DEB" "$REMOTE_DIR/julia_1.12.6_aarch64.deb"

remote_command="export PREFIX=$TERMUX_PREFIX HOME=/data/data/com.termux/files/home TMPDIR=$TERMUX_PREFIX/tmp PATH=$TERMUX_PREFIX/bin:$TERMUX_PREFIX/bin/applets:/system/bin:/system/xbin LD_LIBRARY_PATH=$TERMUX_PREFIX/lib:$TERMUX_PREFIX/lib/julia LD_PRELOAD=$TERMUX_PREFIX/lib/libtermux-exec.so; exec $TERMUX_PREFIX/bin/bash $REMOTE_DIR/android-emulator-termux-smoke.sh $REMOTE_DIR/julia_1.12.6_aarch64.deb"
# Keep the semicolon-separated script as one argument to the guest shell; the
# embedded single quotes stop Android's outer shell from splitting it early.
adb -s "$ANDROID_SERIAL" shell "run-as com.termux /system/bin/sh -c '$remote_command'"
