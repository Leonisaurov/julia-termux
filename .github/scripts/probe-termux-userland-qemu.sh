#!/usr/bin/env bash
# Cheaply prove a Termux userspace and its Bionic system libraries can execute
# for the selected target. This is a runtime preflight, not a Julia build.
set -euo pipefail

if [ "$#" -ne 4 ]; then
	echo "usage: $0 <arch> <Packages index> <rootfs> <output-rootfs.tar.gz>" >&2
	exit 2
fi
ARCH="$1"
INDEX="$2"
ROOTFS="$3"
ROOTFS_ARCHIVE="$4"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
case "$ARCH" in
	aarch64) QEMU=qemu-aarch64-static ;;
	arm) QEMU=qemu-arm-static ;;
	i686) QEMU=qemu-i386-static ;;
	x86_64) QEMU=qemu-x86_64-static ;;
	*) echo "unsupported Termux architecture: $ARCH" >&2; exit 2 ;;
esac
[ -s "$INDEX" ] || { echo "Termux Packages index is empty" >&2; exit 2; }
[ -d "$ROOTFS/system" ] || { echo "Bionic system root is missing: $ROOTFS/system" >&2; exit 2; }
command -v "$QEMU" >/dev/null 2>&1 || { echo "QEMU is missing: $QEMU" >&2; exit 3; }

WORK="$(mktemp -d "$RUNNER_TEMP/termux-userland-$ARCH.XXXXXX")"
cleanup() {
	python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$WORK"
}
trap cleanup EXIT
mkdir -p "$WORK/debs"
python3 "$ROOT/.github/scripts/termux-closure-resolver.py" \
	--no-default-roots --with-sha256 "$INDEX" bash dpkg file perl \
	> "$WORK/packages.tsv" 2> "$WORK/resolver.log"
cat "$WORK/resolver.log"

base=https://packages.termux.dev/apt/termux-main
checksums="$WORK/SHA256SUMS"
: > "$checksums"
while IFS=$'\t' read -r package_path expected_sha256; do
	[[ "$package_path" == pool/* && "$expected_sha256" =~ ^[[:xdigit:]]{64}$ ]] || continue
	deb="$WORK/debs/$(basename "$package_path")"
	curl --fail --silent --show-error --location --retry 3 --retry-all-errors \
		"$base/$package_path" -o "$deb"
	printf '%s  %s\n' "$expected_sha256" "$deb" >> "$checksums"
done < "$WORK/packages.tsv"
sha256sum --check "$checksums"
[[ -s "$checksums" ]] || { echo "resolver returned no package records" >&2; exit 4; }

PREFIX="$ROOTFS/data/data/com.termux/files/usr"
mkdir -p "$PREFIX"
# The Android bootstrap fixture is extracted with sudo and carries Termux's
# device ownership/modes (typically 0700). CI runs dpkg-deb as an unprivileged
# user, so give the disposable rootfs to the runner before adding packages.
# dpkg-deb's tar also restores mtimes on parents under /data, so changing only
# $PREFIX leaves its ancestors unwritable and makes tar exit 2 after extraction.
sudo chown -R "$(id -u):$(id -g)" "$ROOTFS"
for deb in "$WORK"/debs/*.deb; do
	dpkg-deb -x "$deb" "$ROOTFS"
done
[[ -x "$PREFIX/bin/bash" && -x "$PREFIX/bin/dpkg" ]] || {
	echo "Termux bash/dpkg did not materialise for $ARCH" >&2
	exit 4
}
TZDATA="$ROOTFS/system/usr/share/zoneinfo/tzdata"
if [[ -s "$TZDATA" ]]; then
	echo "PASS  $ARCH Bionic timezone archive is present: $TZDATA"
elif [[ "$ARCH" == aarch64 ]]; then
	# The pinned AArch64 CI fixture intentionally contains only the Bionic linker
	# and libraries. Its shell/dpkg probe does not exercise time conversion.
	echo "SKIP  timezone archive check: minimal AArch64 CI fixture omits $TZDATA"
else
	echo "Android Bionic timezone database is missing: $TZDATA" >&2
	exit 4
fi

run_qemu() {
	LD_LIBRARY_PATH="$PREFIX/lib" timeout --signal=TERM --kill-after=5s 90s \
		nice -n 19 "$QEMU" -L "$ROOTFS" "$@"
}
run_qemu "$PREFIX/bin/bash" --version | sed -n '1p'
actual_arch=$(run_qemu "$PREFIX/bin/dpkg" --print-architecture)
[[ "$actual_arch" == "$ARCH" ]] || {
	echo "dpkg reports architecture '$actual_arch', expected '$ARCH'" >&2
	exit 5
}
echo "PASS  Termux $ARCH bash + dpkg under $QEMU"

# x86_64 hosted runners can execute the matching Bionic linker natively. Julia's
# cold build previously spent over half an hour before Perl and Flisp crashed, so
# cheaply distinguish a runner/preload failure before starting another build.
if [[ "$ARCH" == x86_64 && "$(uname -m)" == x86_64 ]]; then
	if [[ ! -e /system ]]; then sudo ln -s "$ROOTFS/system" /system; fi
	for mode in clean preloaded; do
		for tool in perl file; do
			log="$WORK/native-${mode}-${tool}.log"
			rc=0
			if [[ "$tool" == perl ]]; then
				tool_args=(-MPOSIX -e 'print POSIX::strftime("%Z\n", localtime(0))')
			else
				tool_args=(--version)
			fi
			if [[ "$mode" == clean ]]; then
				ulimit -c 0
				timeout --signal=TERM --kill-after=2s 10s env -u LD_PRELOAD LD_LIBRARY_PATH="$PREFIX/lib" \
					ANDROID_ROOT="$ROOTFS/system" ANDROID_DATA=/data TZ=Etc/UTC \
					"$PREFIX/bin/$tool" "${tool_args[@]}" \
					> "$log" 2>&1 || rc=$?
			else
				ulimit -c 0
				timeout --signal=TERM --kill-after=2s 10s env LD_PRELOAD="$PREFIX/lib/libtermux-exec.so" LD_LIBRARY_PATH="$PREFIX/lib" \
					ANDROID_ROOT="$ROOTFS/system" ANDROID_DATA=/data TZ=Etc/UTC \
					"$PREFIX/bin/$tool" "${tool_args[@]}" \
					> "$log" 2>&1 || rc=$?
			fi
			if [[ "$tool" == perl && "$rc" == 0 ]] && ! grep -qx UTC "$log"; then rc=6; fi
			if [[ "$rc" == 0 ]]; then
				echo "DIAGNOSTIC PASS  native $tool $mode"
			else
				echo "DIAGNOSTIC FAIL  native $tool $mode (exit $rc)"
				tail -n 12 "$log" || true
			fi
		done
	done
fi

mkdir -p "$(dirname "$ROOTFS_ARCHIVE")"
tar --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner \
	-czf "$ROOTFS_ARCHIVE" -C "$ROOTFS" .
sha256sum "$ROOTFS_ARCHIVE" | tee "$ROOTFS_ARCHIVE.sha256"
