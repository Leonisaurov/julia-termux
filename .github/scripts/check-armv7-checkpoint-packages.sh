#!/usr/bin/env bash
set -euo pipefail

manifest=${1:?checkpoint package manifest required}
root=${PREFIX:-/data/data/com.termux/files/usr}
dpkg_query="$root/bin/dpkg-query"
[[ -x "$dpkg_query" && -s "$manifest" ]] || {
	echo "ARMv7 checkpoint package check is missing dpkg-query or its manifest" >&2
	exit 2
}

run_termux() {
	/usr/bin/env \
		LD_PRELOAD="$root/lib/libtermux-exec.so" \
		PATH="$root/bin:$PATH" \
		TMPDIR="$root/tmp" \
		ANDROID_ROOT=/system \
		ANDROID_DATA=/data \
		"$@"
}

fail=0
while read -r package expected; do
	[[ -n "${package:-}" ]] || continue
	actual=$(run_termux "$dpkg_query" -W -f='${Version}' "$package" 2>/dev/null || true)
	if [[ "$actual" == "$expected" ]]; then
		printf 'PASS  %s %s\n' "$package" "$actual"
	else
		printf 'MISS  %s expected %s, found %s\n' "$package" "$expected" "${actual:-not installed}" >&2
		fail=1
	fi
done < "$manifest"

if [[ "$fail" -ne 0 ]]; then
	echo "ARMv7 checkpoint package versions do not match; a clean build is required" >&2
	exit 1
fi

echo "ARMv7 checkpoint package versions: PASS"
