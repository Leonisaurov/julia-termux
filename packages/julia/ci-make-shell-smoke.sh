#!/usr/bin/env bash
set -euo pipefail

: "${TERMUX_BUILDER_ENV:?TERMUX_BUILDER_ENV is required}"
: "${ARCH:?ARCH is required}"
. "${TERMUX_BUILDER_ENV}"
export TERMUX_ARCH="${ARCH}"
source "${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}/packages/julia/ci-make-shell.sh"

if [ "${ARCH}" = aarch64 ]; then
	echo "PASS: native aarch64 retains the Termux Make shell"
	exit 0
fi

make_shell=$(termux_julia_ci_make_shell)
[ -n "${make_shell}" ] || {
	echo "CI host Make shell was not created" >&2
	exit 2
}
termux_julia_ci_install_sh_bridge || {
	echo "Could not install the CI /bin/sh bridge" >&2
	exit 2
}
work=$(mktemp -d "${PREFIX}/tmp/julia-shell-probe.XXXXXX")
trap 'rm -rf "$work"' EXIT
cat > "${work}/Makefile" <<'MAKE'
shell_probe := $(shell printf '%s' "$${TERMUX_JULIA_MAKE_SHELL_BRIDGE:-unset}")
$(info Make SHELL: $(SHELL); shell-function bridge: $(shell_probe))

all:
	@printf 'Make recipe bridge=%s BASH=%s\n' "$${TERMUX_JULIA_MAKE_SHELL_BRIDGE:-unset}" "$${BASH:-unset}"
	@test "$(shell_probe)" = host-bash
	@test "$${TERMUX_JULIA_MAKE_SHELL_BRIDGE:-}" = host-bash
	@printf '%s|%s\n' "$${TERMUX_JULIA_MAKE_SHELL_BRIDGE:-unset}" "$${BASH:-unset}" > "$(OUT)"
MAKE

run_probe() {
	local _qemu=
	case "${ARCH}" in
		arm) _qemu="${TERMUX_BUILDER_HOSTBIN}/qemu-arm-static" ;;
		i686) _qemu="${TERMUX_BUILDER_HOSTBIN}/qemu-i386-static" ;;
	esac
	if [ -n "${_qemu}" ]; then
		env -u LD_PRELOAD -u LD_LIBRARY_PATH "${_qemu}" -L / \
			-E "LD_PRELOAD=${PREFIX}/lib/libtermux-exec.so" \
			-E "TERMUX_BUILDER_HOSTBIN=${TERMUX_BUILDER_HOSTBIN}" \
			-E "PATH=${PREFIX}/bin:${TERMUX_BUILDER_HOSTBIN}:${PATH}" \
			-E "TMPDIR=${PREFIX}/tmp" \
			"${PREFIX}/bin/make" -f "${work}/Makefile" \
			"SHELL=${make_shell}" "OUT=${work}/shell-version.txt"
	else
		"${PREFIX}/bin/make" -f "${work}/Makefile" \
			"SHELL=${make_shell}" "OUT=${work}/shell-version.txt"
	fi
}

run_probe
[ -s "${work}/shell-version.txt" ] || {
	echo "GNU make did not execute its recipe through the host Bash bridge" >&2
	exit 3
}
IFS= read -r actual < "${work}/shell-version.txt"
case "${actual}" in
	host-bash\|*) ;;
	*)
		printf 'Make shell bridge marker missing: %s\n' "${actual}" >&2
		exit 4
		;;
esac
printf 'PASS: Julia make shell bridge (%s)\n' "${actual}"

cat > "${work}/direct-sh-probe" <<'SH'
#!/bin/sh
printf '%s\n' "${TERMUX_JULIA_MAKE_SHELL_BRIDGE:-unset}" > "${OUT}"
SH
chmod 755 "${work}/direct-sh-probe"
run_direct_sh_probe() {
	local _qemu=
	case "${ARCH}" in
		arm) _qemu="${TERMUX_BUILDER_HOSTBIN}/qemu-arm-static" ;;
		i686) _qemu="${TERMUX_BUILDER_HOSTBIN}/qemu-i386-static" ;;
	esac
	if [ -n "${_qemu}" ]; then
		env -u LD_PRELOAD -u LD_LIBRARY_PATH "${_qemu}" -L / \
			-E "LD_PRELOAD=${PREFIX}/lib/libtermux-exec.so" \
			-E "TERMUX_BUILDER_HOSTBIN=${TERMUX_BUILDER_HOSTBIN}" \
			-E "TERMUX_JULIA_MAKE_SHELL_BRIDGE=unset" \
			-E "PATH=${PREFIX}/bin:${TERMUX_BUILDER_HOSTBIN}:${PATH}" \
			-E "TMPDIR=${PREFIX}/tmp" -E "OUT=${work}/direct-sh-version.txt" \
			"${PREFIX}/bin/bash" -c '"$1"' _ "${work}/direct-sh-probe"
	else
		LD_PRELOAD="${PREFIX}/lib/libtermux-exec.so" \
		TERMUX_BUILDER_HOSTBIN="${TERMUX_BUILDER_HOSTBIN}" \
		TERMUX_JULIA_MAKE_SHELL_BRIDGE=unset \
		PATH="${PREFIX}/bin:${TERMUX_BUILDER_HOSTBIN}:${PATH}" \
		TMPDIR="${PREFIX}/tmp" OUT="${work}/direct-sh-version.txt" \
		"${PREFIX}/bin/bash" -c '"$1"' _ "${work}/direct-sh-probe"
	fi
}
run_direct_sh_probe
[ -s "${work}/direct-sh-version.txt" ] || {
	echo "Direct #!/bin/sh launch did not use the CI host bridge" >&2
	exit 5
}
IFS= read -r actual < "${work}/direct-sh-version.txt"
[ "${actual}" = host-posix-sh ] || {
	printf 'Direct #!/bin/sh bridge marker missing: %s\n' "${actual}" >&2
	exit 6
}
echo "PASS: direct #!/bin/sh bridge (${actual})"
