#!/usr/bin/env bash
set -euo pipefail

JULIA_DEB="${1:?usage: $0 JULIA_DEB FACTORY_DEPOT_TAR FACTORY_WORKDIR OUTPUT_ROOTFS_TAR}"
FACTORY_DEPOT_TAR="${2:?usage: $0 JULIA_DEB FACTORY_DEPOT_TAR FACTORY_WORKDIR OUTPUT_ROOTFS_TAR}"
FACTORY_WORKDIR="${3:?usage: $0 JULIA_DEB FACTORY_DEPOT_TAR FACTORY_WORKDIR OUTPUT_ROOTFS_TAR}"
OUTPUT_ROOTFS_TAR="${4:?usage: $0 JULIA_DEB FACTORY_DEPOT_TAR FACTORY_WORKDIR OUTPUT_ROOTFS_TAR}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APK_VERSION=v0.118.3
APK_SHA256=72fdb596045116bf5ba1b5bdf5b26fddb9acc0bd074ad9f2da9eb0ae85e83a4e
ROOTFS_SHA256=1f2e6ab823955f2220561191b2bfe1715b84b8fdc8ed5c7e7d9b20cc690fd746
WORK="${RUNNER_TEMP:-/tmp}/android-emulator-arm64-rootfs"
ROOT="$WORK/root"
PREFIX="$ROOT/data/data/com.termux/files/usr"

[[ -s "$JULIA_DEB" && -s "$FACTORY_DEPOT_TAR" ]] || {
	echo "Julia package or validated factory depot is missing" >&2
	exit 2
}
[[ "$FACTORY_WORKDIR" =~ ^julia-smoke\.[A-Za-z0-9]+$ ]] || {
	echo "factory depot workdir name is invalid" >&2
	exit 2
}
rm -rf "$WORK"
mkdir -p "$ROOT" "$WORK/debs" "$(dirname "$OUTPUT_ROOTFS_TAR")"

echo "== Prepare the pinned ARM64 Termux bootstrap for PRoot/QEMU"
arm_apk="$WORK/termux-arm64-bootstrap.apk"
arm_apk_url="https://github.com/termux/termux-app/releases/download/$APK_VERSION/termux-app_${APK_VERSION}%2Bgithub-debug_arm64-v8a.apk"
curl --fail --silent --show-error --location --retry 3 "$arm_apk_url" -o "$arm_apk"
actual_apk_sha="$(sha256sum "$arm_apk" | awk '{print $1}')"
[[ "$actual_apk_sha" == "$APK_SHA256" ]] || {
	echo "pinned Termux ARM64 bootstrap APK SHA-256 mismatch" >&2
	exit 3
}
unzip -p "$arm_apk" lib/arm64-v8a/libtermux-bootstrap.so > "$WORK/libtermux-bootstrap.so"
python3 "$REPO_ROOT/.github/scripts/extract-termux-bootstrap.py" \
	"$WORK/libtermux-bootstrap.so" "$PREFIX"

echo "== Add the pinned Android Bionic system runtime"
rootfs_fixture="$WORK/probe-rootfs.tar.gz"
git -C "$REPO_ROOT" fetch --quiet --depth 1 origin ci/probe-rootfs
git -C "$REPO_ROOT" show FETCH_HEAD:ci-probe-rootfs.tar.gz > "$rootfs_fixture"
echo "$ROOTFS_SHA256  $rootfs_fixture" | sha256sum --check --status || {
	echo "pinned Bionic rootfs fixture SHA-256 mismatch" >&2
	exit 4
}
tar -xzf "$rootfs_fixture" -C "$ROOT" system

echo "== Resolve only the published Julia package runtime dependencies"
curl --fail --silent --show-error --location --retry 3 \
	https://packages.termux.dev/apt/termux-main/dists/stable/main/binary-aarch64/Packages.gz \
	-o "$WORK/Packages.gz"
gzip -dc "$WORK/Packages.gz" > "$WORK/Packages"
python3 - "$JULIA_DEB" > "$WORK/runtime-dependencies.txt" <<'PY'
import re
import subprocess
import sys

depends = subprocess.check_output(["dpkg-deb", "-f", sys.argv[1], "Depends"], text=True)
for clause in depends.split(","):
    first = clause.split("|")[0]
    name = re.sub(r"\s*\(.*$", "", first).strip()
    if name:
        print(name)
PY
mapfile -t dependency_roots < "$WORK/runtime-dependencies.txt"
[[ "${#dependency_roots[@]}" -gt 0 ]] || {
	echo "the Julia .deb has no resolvable runtime dependencies" >&2
	exit 5
}
python3 "$REPO_ROOT/.github/scripts/termux-closure-resolver.py" \
	--no-default-roots "$WORK/Packages" "${dependency_roots[@]}" \
	> "$WORK/runtime-debs.txt" 2> "$WORK/resolver.log"
cat "$WORK/resolver.log"
while IFS= read -r package_path; do
	[[ -n "$package_path" ]] || continue
	deb="$WORK/debs/$(basename "$package_path")"
	curl --fail --silent --show-error --location --retry 3 \
		"https://packages.termux.dev/apt/termux-main/$package_path" -o "$deb"
	dpkg-deb -x "$deb" "$ROOT"
done < "$WORK/runtime-debs.txt"
mapfile -t dependency_debs < <(find "$WORK/debs" -maxdepth 1 -type f -name '*.deb' -print | sort)
python3 "$REPO_ROOT/.github/scripts/merge-termux-dpkg-status.py" \
	"$PREFIX/var/lib/dpkg/status" "${dependency_debs[@]}"

echo "== Add the exact release package and the already validated cache-only depot"
dpkg-deb -x "$JULIA_DEB" "$ROOT"
factory_root="$PREFIX/tmp/$FACTORY_WORKDIR"
mkdir -p "$factory_root"
tar -xzf "$FACTORY_DEPOT_TAR" -C "$factory_root"
mkdir -p "$ROOT/data/data/com.termux/files/home"
mkdir -p "$ROOT/data/local/tmp"
for library_dir in "$PREFIX/lib" "$PREFIX/lib/julia"; do
	mkdir -p "$library_dir"
	if [[ ! -e "$library_dir/libm.so" ]]; then
		ln -s /system/lib64/libm.so "$library_dir/libm.so"
	fi
done

[[ -x "$PREFIX/bin/bash" && -x "$PREFIX/bin/dpkg" && -x "$PREFIX/bin/julia" ]] || {
	echo "prepared Bionic rootfs is missing a required executable" >&2
	exit 6
}
[[ -s "$ROOT/system/bin/linker64" ]] || {
	echo "prepared Bionic rootfs has no ARM64 linker64" >&2
	exit 6
}
[[ -s "$ROOT/system/lib64/libm.so" ]] || {
	echo "prepared Bionic rootfs has no ARM64 libm.so" >&2
	exit 6
}
[[ -s "$factory_root/factory-project/Manifest.toml" ]] || {
	echo "the validated factory project or cache sidecar is incomplete" >&2
	exit 7
}
find "$factory_root/factory-depot/termux/cache" -type f -name '*.installed' \
	-print -quit | grep -q . || {
	echo "the validated factory depot has no installed cache-sidecar marker" >&2
	exit 7
}
for package in FFTW oneTBB_jll; do
	find "$factory_root/factory-depot/compiled/v1.12/$package" -type f -name '*.so' \
		-print -quit | grep -q . || {
		echo "the validated factory depot has no native image for $package" >&2
		exit 7
	}
done
readelf -h "$PREFIX/bin/julia" | grep -Fq 'AArch64'

rm -f "$OUTPUT_ROOTFS_TAR"
echo "== Archive the Bionic guest (low CPU priority, bounded to five minutes)"
timeout --signal=TERM --kill-after=10s 300s \
	nice -n 19 tar --use-compress-program='gzip -1' \
		-C "$ROOT" -cf "$OUTPUT_ROOTFS_TAR" system data
sha256sum "$OUTPUT_ROOTFS_TAR"
du -h "$OUTPUT_ROOTFS_TAR"
