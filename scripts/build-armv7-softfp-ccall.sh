#!/usr/bin/env bash
set -euo pipefail

clang=${1:?Termux ARMv7 clang wrapper required}
output=${2:?output shared library path required}
source=${3:?C helper source required}

[[ -x "$clang" ]] || { echo "missing ARMv7 compiler: $clang" >&2; exit 2; }
target=$("$clang" -dumpmachine)
[[ "$target" =~ ^armv7a-linux-androideabi[0-9]*$ ]] || {
	echo "wrong compiler target: $target (expected Android ARMv7)" >&2
	exit 3
}

"$clang" -shared -fPIC -O2 -mthumb -march=armv7-a -mfpu=neon \
	-mfloat-abi=softfp -Werror "$source" -o "$output"
echo "PASS: ARMv7 helper built for $target with softfp PCS and VFP hardware"
