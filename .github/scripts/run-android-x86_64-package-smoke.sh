#!/usr/bin/env bash
set -euo pipefail

TERMUX_APK="${1:?usage: $0 TERMUX_X86_64_APK JULIA_DEB RUNTIME_DEBS_TAR}"
JULIA_DEB="${2:?usage: $0 TERMUX_X86_64_APK JULIA_DEB RUNTIME_DEBS_TAR}"
RUNTIME_DEBS_TAR="${3:?usage: $0 TERMUX_X86_64_APK JULIA_DEB RUNTIME_DEBS_TAR}"
REPO_ROOT="$(cd "$(dirname "$BASH_SOURCE")/../.." && pwd)"
REMOTE_DIR=/data/local/tmp/julia-termux-ci
TERMUX_PREFIX=/data/data/com.termux/files/usr
ANDROID_SERIAL="${ANDROID_SERIAL:-emulator-5554}"
LOG_PATH="${ANDROID_LOG_PATH:-${RUNNER_TEMP:-/tmp}/android-emulator-logcat.txt}"

capture_logcat() {
	adb -s "$ANDROID_SERIAL" logcat -d -t 4000 > "$LOG_PATH" 2>/dev/null || true
}
trap capture_logcat EXIT

[[ -s "$TERMUX_APK" && -s "$JULIA_DEB" && -s "$RUNTIME_DEBS_TAR" ]] || {
	echo "Termux APK, Julia .deb, or runtime dependency archive is missing" >&2
	exit 2
}
sha256sum --check "$RUNTIME_DEBS_TAR.sha256"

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
[[ "$abi" == x86_64 ]] || { echo "expected native x86_64 emulator, got $abi" >&2; exit 3; }

echo "== Install the pinned x86_64 Termux APK"
adb -s "$ANDROID_SERIAL" install -r "$TERMUX_APK"
uid="$(adb -s "$ANDROID_SERIAL" shell run-as com.termux id -u | tr -d '\r')"
[[ "$uid" =~ ^[0-9]+$ ]] || { echo "Termux debug APK does not allow run-as" >&2; exit 4; }

echo "== Extract the bootstrap embedded in the Termux APK"
bootstrap_work="$(mktemp -d "${RUNNER_TEMP:-/tmp}/termux-bootstrap.XXXXXX")"
trap 'capture_logcat; rm -rf "$bootstrap_work"' EXIT
bootstrap_prefix="$bootstrap_work/prefix"
unzip -p "$TERMUX_APK" lib/x86_64/libtermux-bootstrap.so \
	> "$bootstrap_work/libtermux-bootstrap.so"
python3 "$REPO_ROOT/.github/scripts/extract-termux-bootstrap.py" \
	"$bootstrap_work/libtermux-bootstrap.so" "$bootstrap_prefix"
timeout --signal=TERM --kill-after=10s 300s nice -n 19 \
	tar -czf "$bootstrap_work/termux-bootstrap.tar.gz" -C "$bootstrap_prefix" .

adb -s "$ANDROID_SERIAL" shell mkdir -p "$REMOTE_DIR"
adb -s "$ANDROID_SERIAL" push "$bootstrap_work/termux-bootstrap.tar.gz" \
	"$REMOTE_DIR/termux-bootstrap.tar.gz"
adb -s "$ANDROID_SERIAL" push "$JULIA_DEB" "$REMOTE_DIR/julia_1.12.6_x86_64.deb"
adb -s "$ANDROID_SERIAL" push "$RUNTIME_DEBS_TAR" "$REMOTE_DIR/runtime-debs.tar.gz"
adb -s "$ANDROID_SERIAL" push "$REPO_ROOT/scripts/tcr" "$REMOTE_DIR/tcr"
adb -s "$ANDROID_SERIAL" push \
	"$REPO_ROOT/.github/scripts/android-x86_64-package-smoke.sh" \
	"$REMOTE_DIR/android-x86_64-package-smoke.sh"

bootstrap_command="set -eu; mkdir -p $TERMUX_PREFIX /data/data/com.termux/files/home; /system/bin/toybox tar -xzf $REMOTE_DIR/termux-bootstrap.tar.gz -C $TERMUX_PREFIX; test -x $TERMUX_PREFIX/bin/bash"
adb -s "$ANDROID_SERIAL" shell \
	"run-as com.termux /system/bin/sh -c '$bootstrap_command'"
echo "PASS: x86_64 Termux bootstrap extracted as UID $uid"

remote_command="export HOME=/data/data/com.termux/files/home TERMUX_PREFIX=$TERMUX_PREFIX PREFIX=$TERMUX_PREFIX TMPDIR=$TERMUX_PREFIX/tmp PATH=$TERMUX_PREFIX/bin:$TERMUX_PREFIX/bin/applets:/system/bin:/system/xbin LD_LIBRARY_PATH=$TERMUX_PREFIX/lib:$TERMUX_PREFIX/lib/julia LD_PRELOAD=$TERMUX_PREFIX/lib/libtermux-exec.so; exec $TERMUX_PREFIX/bin/bash $REMOTE_DIR/android-x86_64-package-smoke.sh $REMOTE_DIR/runtime-debs.tar.gz $REMOTE_DIR/julia_1.12.6_x86_64.deb $REMOTE_DIR/tcr"
adb -s "$ANDROID_SERIAL" shell \
	"run-as com.termux /system/bin/sh -c '$remote_command'"

echo "ANDROID X86_64 NATIVE PACKAGE SMOKE: PASS"
