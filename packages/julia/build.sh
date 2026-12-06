#!/usr/bin/env bash
TERMUX_PKG_HOMEPAGE=https://julialang.org/
TERMUX_PKG_DESCRIPTION="High-performance dynamic programming language for scientific computing"
TERMUX_PKG_LICENSE="MIT"
TERMUX_PKG_MAINTAINER="@termux"
TERMUX_PKG_VERSION=1.12.6
TERMUX_PKG_SRCURL=https://github.com/JuliaLang/julia/releases/download/v${TERMUX_PKG_VERSION}/julia-${TERMUX_PKG_VERSION}.tar.gz
TERMUX_PKG_SHA256=5440ad37977af766a075e5cc9c430b66ba958ede69a70ccf308bb7d8e1d69478
TERMUX_PKG_BUILD_IN_SRC=true
TERMUX_PKG_HOSTBUILD=false

# Runtime: every library below is either DT_NEEDED by libjulia-* or dlopen'ed
# by a stdlib.  Termux's libgmp/libmpfr/libopenblas/libpcre2-8 ship without a
# versioned soname, while Julia's source asks the loader for the glibc-style
# versioned names by literal - see termux_link_soname_aliases below, which
# derives the aliases from the source rather than from this comment.
TERMUX_PKG_DEPENDS="7zip, ca-certificates, curl, libandroid-utimes, libc++, libgit2, libgmp, libmpfr, libnghttp2, libopenblas, libssh2, openssl, pcre2, zlib"
# Termux does not publish SuiteSparse for its 32-bit ARM or x86 repositories.
# Julia can build its pinned SuiteSparse from source there; the 64-bit Termux
# repositories provide the compatible system package, which keeps those builds
# smaller and lets the runtime share the package-managed libraries.
case "${TERMUX_ARCH:-aarch64}" in
	aarch64|x86_64)
		TERMUX_JULIA_USE_SYSTEM_SUITESPARSE=1
		TERMUX_PKG_DEPENDS+=", suitesparse"
		;;
	arm|i686)
		TERMUX_JULIA_USE_SYSTEM_SUITESPARSE=0
		;;
	*)
		echo "unsupported Termux architecture for Julia: ${TERMUX_ARCH:-<unset>}" >&2
		exit 1
		;;
esac
# The build tools are not implicit here: the deps/ build downloads and patches
# tarballs (curl, xz for .tar.xz), Make.inc calls contrib/relative_path.py to
# compute the loader's DEP_LIBS rpath strings (python), and termux_step_patch_package
# plus deps/*.mk both shell out to patch.  dsymutil/ar/ranlib/objcopy/readelf come
# from llvm (Termux does not take them from binutils), and git is probed by the CI
# gate as well as used by contrib/*.sh.  ca-certificates is what makes the deps/
# downloads over TLS work at all.  blas-openblas is not a typo for libopenblas:
# with USE_SYSTEM_BLAS=1 Make.inc names the library after the alias
# (LIBBLASNAME=libblas, LIBLAPACKNAME=liblapack), and base/Makefile links
# -lblas/-llapack against it and asks the loader to resolve those very sonames, so
# the build needs the alias package.  A build dependency only: the symlink
# julia-base writes into usr/lib/julia is absolute to $PREFIX/lib/libopenblas.so,
# which the runtime list above already covers.
TERMUX_PKG_BUILD_DEPENDS="binutils, blas-openblas, ca-certificates, clang, cmake, diffutils, file, findutils, gawk, git, lld, llvm, m4, make, patch, patchelf, perl, pkg-config, python, sed, tar, which, xz-utils"

# Under CI, Bionic sh crashes on the runner's native compat path and under
# QEMU-user. Route GNU make recipes and direct #!/bin/sh launches through runner
# Bash. On a phone, the CI variable is absent and the normal Termux shell stays.
source "${BASH_SOURCE[0]%/*}/ci-make-shell.sh"

# The pkgimages (Julia's precompiled stdlib caches under share/julia/compiled/)
# are emitted by Julia's own JIT, not linked by the C toolchain, so their calls
# to bionic's memset/memcpy/memmove/sigsetjmp stay as `NOTYPE ... UND` and
# termux_step_massage's NDK#1614 check reads them as unresolvable
# (termux/termux-packages#9944).  They are not: the Julia process dlopen()s each
# one and the global libc scope resolves the names.  The runtime libraries a
# level above do NOT need this: lib/julia/sys.so and libjulia-internal.so carry
# `FUNC ... UND memset@LIBC` (versioned), which the check's `NOTYPE ... UND`
# pattern cannot match.  Run 37919869465 flagged exactly these 32 pkgimages and
# nothing else, so only this path is declared - a broader list would hide a real
# unresolved symbol in the loader or the sysimage.  Same declaration as
# termux-user-repository's tur-on-device/julia recipe.
TERMUX_PKG_UNDEF_SYMBOLS_FILES="
./share/julia/compiled/*/*/*.so
"

# The *.patch files sitting next to this recipe are applied by
# termux_step_patch_package() before configure.  patches/deps/*.patch are
# content patches for Julia's own bundled deps; deps/*.mk reads them from
# $(SRCDIR)/patches/, because deps/Makefile redefines SRCDIR to deps/ itself.
# The triplet the sysimage embeds as Base.BUILD_TRIPLET, and therefore what
# Base.BinaryPlatforms.HostPlatform() reports.
#
# It is a shell variable handed to make on the command line, not a Make.user line: the
# "X := Y" lines inside termux_step_configure go into Make.user, and Make.inc would read its own
# default first and win that race, while a command-line variable beats Make.inc's assignment.
# It is not written with make syntax here either - shellcheck reads "NAME := value" as a command
# and fails the CI lint at -S error (measured, run 38167513434).
#
# Make.inc:1380 derives the triplet from the host compiler's -dumpmachine through
# contrib/normalize_triplet.py. That normalizer does not preserve Bionic, and
# clang's 32-bit ARM triple also spells the architecture `armv7a` and libc
# `androideabi`. ARMv7 uses softfp, so the explicit `eabi` call tag is required;
# `eabihf` would describe a different function-call ABI. Build the Bionic
# BinaryPlatforms triplet explicitly so package selection never mistakes Android
# for glibc.
#
# Keep it in the form the script would emit: arch-platform-libc[-callabi][-libgfortranN][-cxxNN].
# No libgfortran tag on purpose: Bionic has no libgfortran, and base/Makefile asks the loader for
# it without ALLOW_FAILURE when the tag is present.
case "${TERMUX_ARCH:-aarch64}" in
	aarch64) JULIA_TERMUX_TRIPLET="aarch64-linux-android-cxx11" ;;
	x86_64) JULIA_TERMUX_TRIPLET="x86_64-linux-android-cxx11" ;;
	i686) JULIA_TERMUX_TRIPLET="i686-linux-android-cxx11" ;;
	arm) JULIA_TERMUX_TRIPLET="armv7l-linux-androideabi-cxx11" ;;
esac
BUILD_TRIPLET_OVERRIDE="BB_TRIPLET_LIBGFORTRAN_CXXABI=${JULIA_TERMUX_TRIPLET}"

termux_step_pre_configure() {
	mkdir -p "${TERMUX_PKG_SRCDIR}/deps/patches"
	termux_julia_ci_install_sh_bridge || termux_error_exit "could not install the CI /bin/sh bridge"
	# shellcheck disable=SC2086
	install -m 644 "${TERMUX_PKG_BUILDER_DIR}"/patches/deps/*.patch \
		"${TERMUX_PKG_SRCDIR}/deps/patches/" || termux_error_exit "missing deps patches"
}

termux_step_configure() {
	cd "${TERMUX_PKG_SRCDIR}"

	# Bionic has no libgcc_s; clang's compiler-rt builtins provide the same
	# symbols and must be linked whole-archive into the runtime and loader.
	local _builtins
	_builtins=$(ls "${TERMUX_PREFIX}"/lib/clang/*/lib/linux/"libclang_rt.builtins-${TERMUX_ARCH}-android.a" 2>/dev/null | head -n 1)
	if [ -z "${_builtins}" ]; then
		termux_error_exit "libclang_rt.builtins-${TERMUX_ARCH}-android.a not found under ${TERMUX_PREFIX}/lib/clang"
	fi

	# Make.inc hardcodes FC := gfortran (Make.inc:541) and then refuses to
	# configure at all when `$(FC) -dM -E` reports no __GNUC__ (Make.inc:1431-1434)
	# - run 37795904301 died there with
	# "Attempting to build OpenBLAS or SuiteSparse without a functioning fortran
	# compiler!".  Nothing in this configuration compiles a Fortran source: BLAS
	# and LAPACK come from Termux's OpenBLAS, built with -DC_LAPACK=ON (pure C),
	# and SuiteSparse from Termux's package, so the guard is the only consumer of
	# $(FC) left - deps/csl.mk, the other parse-time user, is inert because
	# USE_SYSTEM_CSL := 1.  Termux's Fortran compiler is flang, but it drags a
	# second LLVM toolchain (mlir, libllvm, libandroid-complex-math-static) into
	# the closure to satisfy a probe, so point FC at the clang that
	# BUILD_DEPENDS already guarantees.  The override has to live in Make.user:
	# Make.inc includes it a second time at Make.inc:754, after line 541 ran.
	_julia_fc="${TERMUX_PREFIX}/bin/clang"
	if [ -z "$("${_julia_fc}" -dM -E - < /dev/null 2>/dev/null | grep __GNUC__ | cut -d' ' -f3)" ]; then
		termux_error_exit "${_julia_fc} does not answer the probe Julia's Make.inc makes of FC (-dM -E, __GNUC__)"
	fi

	# Single source of truth for the build configuration.  Do NOT add CC/CXX:
	# Make.inc detects clang from `cc --version` and picks USECLANG itself, and
	# Termux's clang already targets the device's Android API level.
	cat > Make.user <<-EOF
prefix=${TERMUX_PREFIX}
LOCALBASE=${TERMUX_PREFIX}
USE_BINARYBUILDER := 0
JULIA_CPU_TARGET := generic


# Julia 1.12 pins LLVM 18.1.7 with Julia's own patches and a JL_LLVM_18.1
# symbol version; Termux only offers LLVM 21, so build it from deps/llvm.mk.
USE_SYSTEM_LLVM := 0
USE_SYSTEM_LLD := 1
USE_SYSTEM_PATCHELF := 1
USE_SYSTEM_P7ZIP := 1

# Provided by Termux packages (see TERMUX_PKG_DEPENDS).
USE_SYSTEM_ZLIB := 1
USE_SYSTEM_PCRE := 1
USE_SYSTEM_GMP := 1
USE_SYSTEM_MPFR := 1
USE_SYSTEM_OPENSSL := 1
USE_SYSTEM_LIBSSH2 := 1
USE_SYSTEM_NGHTTP2 := 1
USE_SYSTEM_CURL := 1
USE_SYSTEM_LIBGIT2 := 1
USE_SYSTEM_LIBSUITESPARSE := ${TERMUX_JULIA_USE_SYSTEM_SUITESPARSE}
USE_SYSTEM_BLAS := 1
USE_SYSTEM_LAPACK := 1
USE_SYSTEM_LIBM := 1
# The build generates the sysimage with Julia before post-massage runs.
# That precompile calls ccall(:futimes), absent from Bionic API 24/25. Force
# Termux's libandroid-utimes into the shared runtime at link time so its symbol
# is globally visible during build-time precompile as well as after packaging.
OSLIBS += -Wl,--no-as-needed -landroid-utimes -Wl,--as-needed
# No libgcc_s/libstdc++/libgfortran to bundle on Bionic.
USE_SYSTEM_CSL := 1

# Bundled on purpose: Julia pins its own libuv fork (patched here for bionic's
# missing pthread_cancel), a utf8proc fork, dSFMT and libwhich.  Termux's
# versions of these are different releases and Julia's code assumes its own.
USE_SYSTEM_LIBUV := 0
USE_SYSTEM_UTF8PROC := 0
USE_SYSTEM_DSFMT := 0
USE_SYSTEM_LIBWHICH := 0

# Fortran: see termux_step_pre_configure.  Make.inc:541 sets FC := gfortran
# before the second include of Make.user, this line is what turns that guard off,
# and nothing below deps/ ever runs the compiler.
FC := ${_julia_fc}

# Termux's libopenblas exports ILP32 symbols (dgemm_), not the 64_ suffixed ones.
USE_BLAS64 := 0
# Build Julia's own libblastrampoline; it forwards to $PREFIX/lib/libopenblas.so.
USE_SYSTEM_LIBBLASTRAMPOLINE := 0

# Julia 1.12 has native assembly task switching on all four Termux CPUs (x86,
# x86_64, ARMv7 and AArch64), so it does not need the non-portable libunwind
# dependency on Bionic.
DISABLE_LIBUNWIND := 1
# Android has no perf(1) JIT sampling interface for LLVM to hook into.
USE_PERF_JITEVENTS := 0

CLANG_RT_BUILTINS := ${_builtins}

# Precompiled stdlibs are what makes Pkg/LinearAlgebra behave like the real
# package; the CI runner has the memory for it.
JULIA_PRECOMPILE := 1
EOF
	if [ "${JULIA_TERMUX_CI_HOST_FLISP:-0}" = 1 ]; then
		(
			unset LD_PRELOAD LD_LIBRARY_PATH
			"${TERMUX_BUILDER_HOSTBIN}/bash" \
				"${TERMUX_PKG_BUILDER_DIR}/ci-host-flisp-config.sh" "${TERMUX_PKG_SRCDIR}"
		) || \
			termux_error_exit "could not configure the native host Flisp tool for x86_64 CI"
	fi
	echo "[build.sh] generated Make.user with CLANG_RT_BUILTINS=${_builtins}"
}

# Which versioned names the loader will be asked for is a property of Julia's
# source, so soname-aliases.sh reads it from the source: this recipe cannot drift
# from what the sysimage demands, and no hand-kept list decides what must exist.
# The helper reports one verdict per demanded name on stdout; only the "alias"
# ones need a link here, because "native" already answers itself and "built" gets
# its versioned file from deps/ or from julia's own make.
#
# Which directory gets the links is a fact about the loader, not a preference:
# the dlopen of a bare name happens in src/dlload.c:376, inside
# libjulia-internal.so, whose RUNPATH is exactly -rpath,'$ORIGIN' (RPATH_LIB,
# Make.inc:1475+1472) and which src/Makefile:417 links into $(build_shlibdir).
# So the search set is that one directory, and an alias anywhere else is a file
# nothing reads: run 37862103015 created all eight aliases in usr/lib/julia and
# died anyway at sysimage.mk:129 with 'dlopen failed: library "libgmp.so.10" not
# found'.  scripts/runtime-library-dir.sh asks make for that directory
# (build_shlibdir) and for the object's post-install home (private_libdir, whose
# RUNPATH make install rewrites at Makefile:481), and the gate compares both with
# the call sites below.
termux_link_soname_aliases() {
	local _dir="${1:?usage: termux_link_soname_aliases <directory>}"
	local _verdict _want _target _out

	# The aliases have to exist before make, and the directory is created *by*
	# make, so at this point it may not exist yet: run 37859841658 died 4 minutes
	# in with "ln: failed to create symbolic link
	# 'usr/lib/julia/libcurl.so.4': No such file or directory".
	mkdir -p "${_dir}"
	if ! _out=$(bash "${TERMUX_PKG_BUILDER_DIR}/soname-aliases.sh" \
		"${TERMUX_PKG_SRCDIR}" "${TERMUX_PREFIX}/lib"); then
		termux_error_exit "soname-aliases.sh could not derive the versioned names"
	fi
	while read -r _verdict _want _target; do
		[ "${_verdict}" = alias ] || continue
		ln -sfn "${TERMUX_PREFIX}/lib/${_target}" "${_dir}/${_want}"
	done <<<"${_out}"
}

# Every DT_NEEDED name the installed objects carry must exist in the same
# directory, because some of them are linked with RUNPATH '$ORIGIN' only and the
# loader never falls back to $PREFIX/lib for those.  soname-aliases.sh reads
# source literals and cannot see a name no Julia code spells - libz.so.1 is one,
# a DT_NEEDED of libLLVM.so.18.1jl - so these names are read from the objects
# themselves.  The caller re-runs the derivation and asserts it comes back
# empty, so a missing link fails the build instead of the artifact's first run.
termux_link_needed_aliases() {
	local _dir="${1:?usage: termux_link_needed_aliases <directory>}"
	local _verdict _want _target _out
	if ! _out=$(bash "${TERMUX_PKG_BUILDER_DIR}/needed-library-aliases.sh" \
		"${_dir}" "${TERMUX_PREFIX}/lib"); then
		termux_error_exit "needed-library-aliases.sh could not read ${_dir}"
	fi
	while read -r _verdict _want _target; do
		[ "${_verdict}" = alias ] || continue
		ln -sfn "${TERMUX_PREFIX}/lib/${_target}" "${_dir}/${_want}"
	done <<<"${_out}"
	unset _out _verdict _want _target
}

# The Linux CI runner can execute 64-bit Bionic binaries directly. For the
# 32-bit ABIs its compat path is not reliable for libwhich, even though the
# matching Android system image and package prefix run correctly under QEMU.
# Route only this build-time probe through QEMU in CI; on a real Termux device
# this variable is unset and the package uses its native libwhich executable.
termux_julia_qemu_libwhich_arg() {
	[ -n "${TERMUX_JULIA_QEMU_USER:-}" ] || return 0
	local _wrapper="${TERMUX_PKG_TMPDIR}/julia-libwhich-qemu.sh"
	mkdir -p "${TERMUX_PKG_TMPDIR}"
	cat > "${_wrapper}" <<EOF
#!/data/data/com.termux/files/usr/bin/bash
unset LD_PRELOAD LD_LIBRARY_PATH
exec "${TERMUX_JULIA_QEMU_USER}" -L / -E "LD_LIBRARY_PATH=${TERMUX_PREFIX}/lib" \\
	"${TERMUX_PKG_SRCDIR}/usr/tools/libwhich" "\$@"
EOF
	chmod 755 "${_wrapper}"
	printf 'LIBWHICH=%s' "${_wrapper}"
}

termux_step_make() {
	cd "${TERMUX_PKG_SRCDIR}"

	# Julia dlopens glibc-style versioned names that it spells as literals
	# (base/gmp.jl:32 "libgmp.so.10", base/mpfr.jl:40 "libmpfr.so.6") and
	# Android's dlopen matches the *file name*, so the request is not satisfied by
	# $PREFIX/lib/libgmp.so however correct that library is.  Upstream does not
	# notice because it builds its own GMP, whose SONAME does carry the version.
	# These names are therefore asked *while the sysimage is bootstrapping*, which
	# is inside make: run 37851961397 died at sysimage.mk:129 with
	#	LoadError("gmp.jl", 32, "could not load library \"libgmp.so.10\"")
	# 49 minutes in, once the triplet was fixed - a link created after install
	# cannot help a build that never reaches install.  The run that added the
	# links (37862103015) failed with the same message, because they went to
	# usr/lib/julia: the object that asks is in usr/lib, so usr/lib - $(build_shlibdir
	# by make's own answer) - is the only directory the loader looks in here.
	termux_link_soname_aliases usr/lib

	# Precompilation spawns one Julia process per task; keep it at the same
	# width as the make parallelism so the runner's memory is not oversubscribed.
	export JULIA_NUM_PRECOMPILE_TASKS="${TERMUX_PKG_MAKE_PROCESSES}"
	local -a _make_args=("${BUILD_TRIPLET_OVERRIDE}")
	local _make_shell
	_make_shell=$(termux_julia_ci_make_shell)
	[ -z "${_make_shell}" ] || _make_args+=("SHELL=${_make_shell}")
	if [ -n "${TERMUX_JULIA_QEMU_USER:-}" ]; then
		_make_args+=("$(termux_julia_qemu_libwhich_arg)")
	fi
	make -j"${TERMUX_PKG_MAKE_PROCESSES}" "${_make_args[@]}"
}

termux_step_make_install() {
	cd "${TERMUX_PKG_SRCDIR}"
	# The install target fixes rpaths and rewrites the loader's DEP_LIBS
	# string; it is not parallel-safe.
	local -a _make_args=("${BUILD_TRIPLET_OVERRIDE}")
	local _make_shell
	_make_shell=$(termux_julia_ci_make_shell)
	[ -z "${_make_shell}" ] || _make_args+=("SHELL=${_make_shell}")
	if [ -n "${TERMUX_JULIA_QEMU_USER:-}" ]; then
		_make_args+=("$(termux_julia_qemu_libwhich_arg)")
	fi
	make -j1 install prefix="${TERMUX_PREFIX}" DESTDIR= "${_make_args[@]}"
}

termux_step_post_make_install() {
	cd "${TERMUX_PREFIX}/lib/julia"

	# The installed tree is what julia runs from, so it needs the same versioned
	# names the build tree got before make.  make install does not carry them: it
	# copies $(JULIA_LIBS) by content, which would duplicate GMP into the package
	# instead of pointing at it - so the derivation is re-run here, against the
	# same source, and one list cannot disagree with the other.  The directory is
	# deliberately not the one the build tree used: libjulia-internal moves from
	# $(build_libdir) to $(private_libdir) on install and Makefile:481 gives it
	# RUNPATH '$$ORIGIN:$$ORIGIN/../', so this is where the object that answers the
	# dlopen lives from now on.
	termux_link_soname_aliases "${TERMUX_PREFIX}/lib/julia"

	# The literal names are not the whole demand: libLLVM.so.18.1jl carries
	# RUNPATH '$ORIGIN' only, so its DT_NEEDED names have to exist here too, and
	# libz.so.1 is one no Julia source spells.  Run 37939888448's artifact
	# installed cleanly and then refused every command with
	#	dlopen failed: library "libz.so.1" not found: needed by libLLVM.so.18.1jl
	# while the same tree ran the moment the link existed (device probe,
	# 2026-10-09).  After linking, the derivation must come back empty; that is
	# the build-time form of the check the runtime would otherwise make.
	termux_link_needed_aliases "${TERMUX_PREFIX}/lib/julia"
	local _left
	if ! _left=$(bash "${TERMUX_PKG_BUILDER_DIR}/needed-library-aliases.sh" \
		"${TERMUX_PREFIX}/lib/julia" "${TERMUX_PREFIX}/lib"); then
		termux_error_exit "needed-library-aliases.sh could not re-read the installed tree"
	fi
	[ -z "${_left}" ] || termux_error_exit \
		"the installed lib/julia still misses DT_NEEDED names: $(printf '%s' "${_left}" | tr '\n' ' ')"
	unset _left

	# libgit2, Downloads and Pkg read the CA bundle through
	# NetworkOptions.ca_roots, whose default answer is
	# "$(Sys.BINDIR)/../share/julia/cert.pem" (NetworkOptions/src/ca_roots.jl:56,
	# MozillaCACerts_jll.jl:19).  Upstream ships that file from the Mozilla
	# artifact; this recipe sets USE_BINARYBUILDER=0, so nothing installs it and
	# every TLS request dies with "error adding trust anchors from file:
	# .../share/julia/cert.pem".  Termux's ca-certificates already keeps the
	# bundle at etc/tls/cert.pem, so point the name Julia asks at it and make
	# ca-certificates a runtime dependency - the same shape as the soname aliases:
	# the name the program asks for has to exist, not just the data.  Device
	# probe, 2026-10-09: without the link Downloads.download over https fails, with
	# it it returns the file.
	[ -e "${TERMUX_PREFIX}/etc/tls/cert.pem" ] ||
		termux_error_exit "ca-certificates did not install etc/tls/cert.pem"
	ln -sfn "${TERMUX_PREFIX}/etc/tls/cert.pem" "${TERMUX_PREFIX}/share/julia/cert.pem"

	# "Compilar un .jl a un binario" in 1.12 is `juliac`, and upstream ships it as
	# share/julia/juliac/juliac.jl only: Makefile:92 lists those shared files and
	# there is no install rule that puts a name on PATH.  The artifact therefore
	# offers no `juliac` command, and the port installs one.
	#
	# The launcher's source is not here but in packages/juliac/juliac, and it is
	# installed verbatim: what the CI hashes is what a user runs.  It lives outside
	# packages/julia/ on purpose, so that editing the launcher does not change the
	# artifact cache key (hashFiles('packages/julia/**')) and cost a recompile - the
	# build job's "Install the juliac launcher from its own source" step does this
	# same install against a cache-restored .deb.  See PROGRESS.md.
	_juliac_src="${TERMUX_PKG_BUILDER_DIR}/../juliac/juliac"
	[ -f "${_juliac_src}" ] ||
		termux_error_exit "the juliac launcher is not at ${_juliac_src}"
	install -m 755 "${_juliac_src}" "${TERMUX_PREFIX}/bin/juliac"
	unset _juliac_src

	# Pkg's sources are a git submodule: the release tarball ships only
	# stdlib/Pkg.version, so when termux_step_patch_package() runs there is no file to
	# patch and this cannot be one of the *.patch files next to this recipe (that
	# selection is maxdepth 1, which is why it lives in patches/).  It is applied here,
	# to the installed tree - which is what ships - and then Pkg is run once so a broken
	# patch fails the build instead of shipping, and so the precompiled cache the
	# package carries is not stale.  What it fixes: an Overrides.toml entry keyed by
	# UUID+name - the version-stable form - did not stop an artifact download, because
	# Pkg's download path never handed pkg_uuid to Artifacts.select_downloadable_artifacts(),
	# so process_overrides() never turned the name into a hash override.  Measured A/B on
	# the device; see PROGRESS.md.
	_versdir="v${TERMUX_PKG_VERSION%.*}"
	_pkgdir="${TERMUX_PREFIX}/share/julia/stdlib/${_versdir}/Pkg"
	[ -f "${_pkgdir}/src/Operations.jl" ] ||
		termux_error_exit "Pkg sources are not installed at ${_pkgdir}"
	patch -p1 -d "${TERMUX_PREFIX}/share/julia/stdlib/${_versdir}" \
		-i "${TERMUX_PKG_BUILDER_DIR}/patches/Pkg-Operations.jl.patch" ||
		termux_error_exit "the Pkg override patch did not apply"
	# julia cannot even start here without the name a device's bootstrap provides:
	# libjulia.so's DEP_LIBS asks for $PREFIX/lib/julia/libm.so, a phone answers it with
	# $PREFIX/lib/libm.so -> /system/lib64/libm.so (a bootstrap symlink no .deb owns), and a
	# prefix materialised from .debs - the runner's - has neither.  Run 38130225817 died
	# exactly there, with the patch already applied.  The link exists only for this check
	# and is removed again, so the payload stays what upstream ships; the workflow's juliac
	# step does the same for the same reason.
	_needlibm=""
	for _d in "${TERMUX_PREFIX}/lib/julia" "${TERMUX_PREFIX}/lib"; do
		if [ ! -e "${_d}/libm.so" ]; then
			ln -sfn /system/lib64/libm.so "${_d}/libm.so"
			_needlibm="${_needlibm} ${_d}/libm.so"
		fi
	done
	"${TERMUX_PREFIX}/bin/julia" --startup-file=no -e 'using Pkg; Pkg.activate(mktempdir())' ||
		termux_error_exit "the patched Pkg does not run"
	# shellcheck disable=SC2086 # the list is built above, one path per link
	[ -z "${_needlibm}" ] || rm -f ${_needlibm}
	unset _needlibm _d
	unset _versdir _pkgdir

	# Fail here rather than in the artifact smoke test: a sysimage-less or
	# codegen-less julia installs cleanly and then does not run.
	for _f in "${TERMUX_PREFIX}/bin/julia" \
		"${TERMUX_PREFIX}/bin/juliac" \
		"${TERMUX_PREFIX}/lib/julia/sys.so" \
		"${TERMUX_PREFIX}/lib/julia/libblastrampoline.so.5"; do
		[ -e "${_f}" ] || termux_error_exit "install produced no ${_f}"
	done

	# The bundled LLVM must carry Julia's own symbol version, otherwise
	# libjulia-codegen's versioned references do not resolve at load time.
	# Test the captured output, never a pipe into `grep -q`: this hook runs
	# under the `set -euo pipefail` of build-package.sh:21, and there
	# `readelf -V f | grep -q PAT` stops being a test of the file and becomes a
	# race with it - `grep -q` leaves at the first match while readelf is still
	# printing 35 000 version entries, readelf takes SIGPIPE, and pipefail
	# reports 141.  Run 37904805726 lost the first `make install` this port
	# ever completed to exactly that: the assertion fired on an LLVM that had
	# the symbol version, and `2>/dev/null` hid even whether a file was found.
	local _readelf _llvm _vers
	_readelf=$(command -v readelf || command -v llvm-readelf)
	_llvm="${TERMUX_PREFIX}/lib/julia/libLLVM-18jl.so"
	if [ -z "${_readelf}" ]; then
		echo "WARN  no readelf in PATH: the LLVM symbol version goes unchecked" >&2
	elif [ ! -e "${_llvm}" ]; then
		termux_error_exit "install produced no ${_llvm}"
	else
		_vers=$("${_readelf}" -V "${_llvm}" 2>&1 || true)
		case "${_vers}" in
		*JL_LLVM_18.1*) : ;;
		*)
			head -20 <<<"${_vers}"
			termux_error_exit "libLLVM-18jl.so lacks the JL_LLVM_18.1 symbol version"
			;;
		esac
		unset _vers
	fi
	unset _f _llvm _readelf
}

# termux-packages packages an on-device build by copying everything *newer than the
# build timestamp* out of the live $PREFIX (scripts/build/
# termux_step_copy_into_massagedir.sh).  Anything an unrelated process touched while
# Julia compiled therefore arrives in the payload: a libandroid-glob .deb built on a
# phone shipped var/log/ntfy/ntfy.log and opt/flutter/** that way.  Julia's own
# footprint is small and known, so drop the rest before massaging - and print each
# pruned path, because a wrong guess must show up in the log instead of as a missing
# file in the package.
termux_step_pre_massage() {
	local _junk
	for _junk in var opt tmp run home srv; do
		[ -e "${_junk}" ] || continue
		echo "pre-massage: pruning foreign ${_junk}/"
		rm -rf "${_junk}"
	done
	unset _junk

	# Keeps only the listed name patterns at depth 1 of the given directory.
	_prune_foreign() {
		local _dir="$1"; shift
		[ -d "${_dir}" ] || return 0
		local _expr=("${_dir}" -mindepth 1 -maxdepth 1)
		local _keep
		for _keep in "$@"; do
			_expr+=( ! -name "${_keep}" )
		done
		find "${_expr[@]}" -print -exec rm -rf -- {} +
		unset _expr _keep
	}

	# Footprint taken from `dpkg -L julia` on the validated 1.12.6 install, which is
	# exactly: bin/julia, etc/julia/, include/julia/, lib/julia/ plus lib/libjulia*
	# and lib/libopenlibm*, libexec/julia/{7z,dsymutil,lld,...}, share/{julia,doc/
	# julia,man/man1/julia.1,metainfo/julia.appdata.xml,applications/julia.desktop}.
	# Note the metainfo file is julia.appdata.xml, not the org.julialang.* name other
	# desktop apps use - keeping the wrong pattern would delete the package's own file.
	# bin/juliac is not in that dpkg list because upstream does not install it;
	# post_make_install adds it (see there) and the julia* pattern already keeps it.
	_prune_foreign bin 'julia*'
	_prune_foreign etc julia
	_prune_foreign include julia
	_prune_foreign lib julia 'libjulia*' 'libopenlibm*'
	_prune_foreign libexec julia
	_prune_foreign share julia doc man metainfo applications
	_prune_foreign share/doc julia
	_prune_foreign share/man man1
	_prune_foreign share/man/man1 'julia*'
	_prune_foreign share/metainfo 'julia*'
	_prune_foreign share/applications 'julia*'
}

# Julia's Base.Filesystem.touch calls futimes through ccall(:futimes). Bionic
# added futimes in API 26, while Termux supports devices from API 24. The
# libandroid-utimes runtime package supplies that symbol on every Termux ABI.
# Add it as a direct dependency of the packaged runtime and load it globally
# with Julia's main DSO so ccall(:futimes) resolves without an environment
# preload. Patch both the live prefix (used by the build-time Julia smoke) and
# the massaged package tree. This runs after termux_step_massage/elf-cleaner and
# before either package format is created, so the injected DT_NEEDED survives.
termux_step_post_massage() {
	local _lib
	local -a _libs=(
		"${TERMUX_PREFIX}/lib/julia/libjulia-internal.so.${TERMUX_PKG_VERSION}"
		"${TERMUX_PKG_MASSAGEDIR}/${TERMUX_PREFIX_CLASSICAL}/lib/julia/libjulia-internal.so.${TERMUX_PKG_VERSION}"
	)
	local _needed
	[ -s "${TERMUX_PREFIX}/lib/libandroid-utimes.so" ] ||
		termux_error_exit "libandroid-utimes did not install its runtime library"
	for _lib in "${_libs[@]}"; do
		[ -s "${_lib}" ] || termux_error_exit "Julia runtime is missing ${_lib}"
		_needed=$(patchelf --print-needed "${_lib}") ||
			termux_error_exit "could not inspect libjulia-internal DT_NEEDED entries"
		if ! grep -Fqx 'libandroid-utimes.so' <<<"${_needed}"; then
			patchelf --add-needed libandroid-utimes.so "${_lib}" ||
				termux_error_exit "could not add libandroid-utimes.so to libjulia-internal"
		fi
		_needed=$(patchelf --print-needed "${_lib}") ||
			termux_error_exit "could not verify libjulia-internal DT_NEEDED entries"
		grep -Fqx 'libandroid-utimes.so' <<<"${_needed}" ||
			termux_error_exit "libjulia-internal does not need libandroid-utimes.so after patching"
	done
	echo "post-massage: live and packaged libjulia-internal load libandroid-utimes.so for Bionic futimes"
	unset _lib _libs _needed
}
