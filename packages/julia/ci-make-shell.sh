# CI only: GNU make recipes must use a host shell instead of Bionic sh on
# runners/QEMU. Keep the phone build path unchanged when this variable is absent.
termux_julia_ci_make_shell() {
	[ -n "${TERMUX_BUILDER_HOSTBIN:-}" ] || return 0
	case "${TERMUX_ARCH:-${ARCH:-}}" in
		arm|i686|x86_64) ;;
		*) return 0 ;;
	esac
	local _host_bash="${TERMUX_BUILDER_HOSTBIN}/bash"
	[ -x "${_host_bash}" ] || {
		printf 'CI host Bash is missing: %s\n' "${_host_bash}" >&2
		return 2
	}
	local _tmp="${TERMUX_PKG_TMPDIR:-${TERMUX_PREFIX:-/data/data/com.termux/files/usr}/tmp}"
	local _shell="${_tmp}/julia-host-make-shell"
	mkdir -p "${_tmp}"
	cat > "${_shell}" <<'SH'
#!/data/data/com.termux/files/usr/bin/bash
unset LD_PRELOAD LD_LIBRARY_PATH
export TERMUX_JULIA_MAKE_SHELL_BRIDGE=host-bash
exec "$TERMUX_BUILDER_HOSTBIN/bash" "$@"
SH
	chmod 755 "${_shell}"
	printf '%s\n' "${_shell}"
}

# Julia's Makefile shell override only covers recipe lines. Termux's
# libtermux-exec redirects scripts with #!/bin/sh to $PREFIX/bin/sh, so route
# those direct shebang launches through runner Bash as well. This is active
# only on CI runners; phones keep their package-managed shell.
termux_julia_ci_install_sh_bridge() {
	[ -n "${TERMUX_BUILDER_HOSTBIN:-}" ] || return 0
	case "${TERMUX_ARCH:-${ARCH:-}}" in
		arm|i686|x86_64) ;;
		*) return 0 ;;
	esac
	local _host_bash="${TERMUX_BUILDER_HOSTBIN}/bash"
	[ -x "${_host_bash}" ] || {
		printf 'CI host Bash is missing: %s\n' "${_host_bash}" >&2
		return 2
	}
	local _prefix="${TERMUX_PREFIX:-${PREFIX:-/data/data/com.termux/files/usr}}"
	local _sh="${_prefix}/bin/sh"
	# Termux commonly has bin/sh as a symlink to Bash. Remove only the link so
	# the heredoc below cannot truncate the package-managed Bash executable.
	rm -f "${_sh}"
	cat > "${_sh}" <<'SH'
#!/data/data/com.termux/files/usr/bin/bash
unset LD_PRELOAD LD_LIBRARY_PATH
export TERMUX_JULIA_MAKE_SHELL_BRIDGE=host-posix-sh
exec "$TERMUX_BUILDER_HOSTBIN/bash" --posix "$@"
SH
	chmod 755 "${_sh}"
}
