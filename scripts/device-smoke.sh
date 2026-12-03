#!/data/data/com.termux/files/usr/bin/bash
# Definition of done for the Julia Termux port: installs a CI-produced package
# bundle on this device and asserts that it actually works.
#
# Run this on Termux, never in CI. CI builds; the device proves.
#
# Usage:
#   bash scripts/device-smoke.sh <bundle> [--network] [--runtests [tags]]
#     <bundle>  path or URL to a .deb, .pkg.tar.xz, or a .tar.gz/.zip holding them
#     --network also tests a first-run install of the pinned factory package set using
#               the bundled Termux registry, Bionic artifacts, and automatic General setup
#     --runtests run parts of Julia's own test suite through tcr
#   SMOKE_KEEP=1  keep the workdir (default: removed on exit, always)
set -uo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
BUNDLE="${1:-}"
[ -n "$BUNDLE" ] || { echo "usage: $0 <bundle> [--network] [--runtests [tags]]" >&2; exit 2; }
shift
NETWORK=0
RUNTESTS=0
# Only the tests `make install` ships are present: 1.12's tarball installs a core
# subset (no linalg/, sparsearrays/, libdl, sockets or errors tags here).  These
# are meaningful tags that do exist, and the loop SKIPs any that do not.
# The full threads tag is a high-RSS stress suite (2.0 GB on the native ARM64
# smoke runner). The smaller gemm_threads, threads_spawn and SharedArrays checks
# below still exercise the packaged threading paths under the default memory cap.
TEST_TAGS="${TEST_TAGS:-ccall llvmcall regex sysinfo}"
while [ $# -gt 0 ]; do
	case "$1" in
	--network) NETWORK=1 ;;
	--runtests)
		RUNTESTS=1
		[ -n "${2:-}" ] && { TEST_TAGS="$2"; shift; }
		;;
	*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
	shift
done

WORK="$(mktemp -d "$PREFIX/tmp/julia-smoke.XXXXXX")"
SMOKE_KEEP="${SMOKE_KEEP:-0}"
cleanup() {
	if [ "$SMOKE_KEEP" = 1 ]; then
		echo "# workdir kept at $WORK"
	else
		rm -rf "$WORK"
	fi
}
trap cleanup EXIT

if [ -n "${SMOKE_DF:-}" ]; then
	# CI's host df works on its native filesystem, but libtermux-exec must not be
	# preloaded into that glibc executable.  Keep the default device path native.
	avail_kb=$(env -u LD_PRELOAD "$SMOKE_DF" -k "$PREFIX" | awk 'NR==2 {print $4}')
else
	avail_kb=$(df -k "$PREFIX" | awk 'NR==2 {print $4}')
fi
if [ "${avail_kb:-0}" -lt 614400 ]; then
	echo "refusing to run: less than 600 MB free on $PREFIX ($avail_kb KB). Clean up first." >&2
	exit 1
fi

# Name the package and temporary user depots explicitly. A trailing empty
# component would append Julia's full default depot list, including ~/.julia,
# and could hide a missing first-run registry bootstrap behind the user's
# existing General. Keep the package depot in the search path so Julia can use
# the stdlib caches shipped by the factory package; new package caches go into
# the temporary first depot.
export JULIA_DEPOT_PATH="$WORK/depot:$PREFIX/share/julia"
unset JULIA_COMPILED_CACHE_PATH
export TMPDIR="$WORK"
mkdir -p "$WORK/depot"

# Keep every Julia process in this smoke low priority and bounded. The defaults
# leave headroom for Termux and other apps; users can raise them for larger
# devices with TCR_RSS_LIMIT_MB / TCR_MIN_RAM_MB / TCR_JOBS.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TCR_BIN="${TCR_BIN:-$SCRIPT_DIR/tcr}"
if [ ! -f "$TCR_BIN" ]; then
	TCR_BIN="$(command -v "$TCR_BIN" 2>/dev/null || true)"
fi
if [ -z "$TCR_BIN" ] || [ ! -f "$TCR_BIN" ]; then
	echo "required resource limiter not found: scripts/tcr (clone the complete repository)" >&2
	exit 1
fi
TCR_NICE="${TCR_NICE:-19}"
TCR_JOBS="${TCR_JOBS:-1}"
TCR_RSS_LIMIT_MB="${TCR_RSS_LIMIT_MB:-1536}"
TCR_MIN_RAM_MB="${TCR_MIN_RAM_MB:-512}"
export JULIA_NUM_THREADS="${JULIA_NUM_THREADS:-$TCR_JOBS}"
export OPENBLAS_NUM_THREADS="${OPENBLAS_NUM_THREADS:-1}"
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-1}"

run_limited() {
	local seconds="$1"
	shift
	timeout "$seconds" bash "$TCR_BIN" \
		-n "$TCR_NICE" -j "$TCR_JOBS" \
		-m "$TCR_RSS_LIMIT_MB" -r "$TCR_MIN_RAM_MB" -- "$@"
}

inst="$(dirname "$0")/install-deps.sh"
[ -f "$inst" ] || inst=""

echo "== julia device smoke $(date -u +%FT%TZ) =="
echo "bundle: $BUNDLE"
echo "free: $((avail_kb / 1024)) MB"
echo "limits: nice=$TCR_NICE jobs=$TCR_JOBS rss=${TCR_RSS_LIMIT_MB}MB reserve=${TCR_MIN_RAM_MB}MB"

DLDIR="$WORK/dl"
mkdir -p "$DLDIR"
case "$BUNDLE" in
http://* | https://*)
	curl --fail --location --retry 3 -o "$DLDIR/$(basename "$BUNDLE")" "$BUNDLE" || exit 3
	BUNDLE="$DLDIR/$(basename "$BUNDLE")"
	;;
esac
[ -f "$BUNDLE" ] || { echo "bundle not found: $BUNDLE" >&2; exit 2; }

# checksums, if the bundle ships them
BASEDIR="$(dirname "$BUNDLE")"
if [ -f "$BASEDIR/SHA256SUMS" ] || [ -f "$BASEDIR/SHA256SUMS.txt" ]; then
	sums="$BASEDIR/SHA256SUMS"
	[ -f "$sums" ] || sums="$BASEDIR/SHA256SUMS.txt"
	(cd "$BASEDIR" && sha256sum -c "$(basename "$sums")") || { echo "checksum verification FAILED" >&2; exit 4; }
	echo "PASS  checksums verified"
fi

PKGFILES="$WORK/pkgfiles"
mkdir -p "$PKGFILES"
case "$BUNDLE" in
*.tar.gz | *.tgz | *.zip)
	tar -xf "$BUNDLE" -C "$PKGFILES" 2>/dev/null || unzip -q "$BUNDLE" -d "$PKGFILES"
	;;
*) cp "$BUNDLE" "$PKGFILES/" ;;
esac
find "$PKGFILES" -name '*.pkg.tar.*' > "$WORK/pacman.list"
find "$PKGFILES" -name '*.deb' > "$WORK/dpkg.list"
echo "packages found: pacman=$(wc -l < "$WORK/pacman.list") dpkg=$(wc -l < "$WORK/dpkg.list")"

install_pkgs() {
	local -a packages=()
	if [ -s "$WORK/pacman.list" ] && command -v pacman >/dev/null 2>&1; then
		mapfile -t packages < "$WORK/pacman.list"
		[ "${#packages[@]}" -gt 0 ] || return 1
		pacman -U --noconfirm --overwrite '*' "${packages[@]}"
	elif [ -s "$WORK/dpkg.list" ] && command -v apt >/dev/null 2>&1; then
		# Let apt install the Julia runtime dependencies together with the local .deb.
		mapfile -t packages < <(sort -r "$WORK/dpkg.list")
		[ "${#packages[@]}" -gt 0 ] || return 1
		apt install -y "${packages[@]}"
	elif [ -s "$WORK/dpkg.list" ] && command -v dpkg >/dev/null 2>&1; then
		# llvm-julia must land before julia if the recipe splits them
		mapfile -t packages < <(sort -r "$WORK/dpkg.list")
		[ "${#packages[@]}" -gt 0 ] || return 1
		dpkg -i "${packages[@]}"
	else
		return 1
	fi
}
if ! install_pkgs; then
	echo "package installation failed" >&2
	exit 5
fi
echo "installed; hash table refreshed for: $(command -v julia || echo none)"

pass=0
fail=0
check() {
	local name="$1" code="$2" log="$WORK/out.$1.log" rc
	# A julia flag is not an expression: `julia -e '--version'` is a ParseError,
	# not a version check.  Anything starting with `--` goes to julia directly.
	case "$code" in
	--*) run_limited "${TIMEOUT:-900}" julia --startup=no "$code" >"$log" 2>&1 ;;
	*) run_limited "${TIMEOUT:-900}" julia --startup=no -e "$code" >"$log" 2>&1 ;;
	esac
	rc=$?
	if [ "$rc" -eq 0 ]; then
		printf 'PASS  %s\n' "$name"
		pass=$((pass + 1))
	else
		printf 'FAIL  %s (rc=%s)\n' "$name" "$rc"
			echo "        log start:"
			sed -n '1,8p' "$log" | sed 's|^|        |'
			echo "        log end:"
			tail -40 "$log" | sed 's|^|        |'
		fail=$((fail + 1))
	fi
}

check version '--version'
check hello 'println("hello ", 6*7)'
check dlpath_regression '
using Libdl
# jl_pathname_for_handle must not return NULL on Bionic (H07: dl_iterate_phdr)
for lib in ("libblastrampoline.so.5", "libgmp.so.10", "libmpfr.so.6")
    h = dlopen(lib)
    h == C_NULL && error("dlopen failed for $lib")
    p = dlpath(h)
    isempty(p) && error("dlpath returned empty for $lib")
    isfile(p) || error("dlpath gave a non-existent path for $lib: $p")
    println(lib, " -> ", p)
end
'
check gmp_mpfr_arithmetic '
using Test
@test big(12345678901234567890) * big(98765432109876543210) ==
    parse(BigInt, "1219326311370217952237463801111263526900")
setprecision(256) do
    x = BigFloat("2")
    @test isapprox(sqrt(x)^2, x; rtol=big"1e-70")
end
println("GMP BigInt and MPFR BigFloat arithmetic ok")
'
check zlib_roundtrip '
using Libdl, Test
h = dlopen("libz.so.1")
try
    compress = dlsym(h, :compress)
    uncompress = dlsym(h, :uncompress)
    source = Vector{UInt8}(codeunits("Julia on Termux: zlib runtime round trip."))
    compressed = Vector{UInt8}(undef, length(source) * 2 + 128)
    compressed_length = Ref{Culong}(length(compressed))
    @test ccall(compress, Cint, (Ptr{UInt8}, Ref{Culong}, Ptr{UInt8}, Culong),
                compressed, compressed_length, source, length(source)) == 0
    restored = Vector{UInt8}(undef, length(source))
    restored_length = Ref{Culong}(length(restored))
    @test ccall(uncompress, Cint, (Ptr{UInt8}, Ref{Culong}, Ptr{UInt8}, Culong),
                restored, restored_length, compressed, compressed_length[]) == 0
    @test restored_length[] == length(source)
    @test restored == source
finally
    dlclose(h)
end
println("Termux zlib compress/decompress ok")
'
check libssh2_init_exit '
using Libdl, Test
h = dlopen("libssh2.so.1")
try
    init = dlsym(h, :libssh2_init)
    finish = dlsym(h, :libssh2_exit)
    @test ccall(init, Cint, (Cint,), 0) == 0
    ccall(finish, Cvoid, ())
finally
    dlclose(h)
end
println("libssh2 init/exit ok")
'
check curl_native_features '
version = read(`curl --version`, String)
println(first(split(version, Char(10))))
occursin("OpenSSL", version) || error("Termux curl is not using OpenSSL")
occursin("HTTP2", version) || error("Termux curl was built without nghttp2/HTTP2")
'
check seven_zip_roundtrip '
using Test
sevenzip = Sys.which("7zz")
sevenzip === nothing && (sevenzip = Sys.which("7z"))
sevenzip === nothing && error("7zip command (7zz/7z) was not installed")
mktempdir() do root
    source = joinpath(root, "sample.txt")
    archive = joinpath(root, "sample.7z")
    output = joinpath(root, "extracted")
    mkpath(output)
    write(source, "Termux Julia package dependency smoke\n")
    run(Cmd([sevenzip, "a", "-y", archive, source]))
    run(Cmd([sevenzip, "x", "-y", archive, "-o" * output]))
    @test read(joinpath(output, "sample.txt"), String) == read(source, String)
end
println("7zip create/extract round trip ok")
'
check blas_vendor '
using LinearAlgebra
v = LinearAlgebra.BLAS.vendor()
println("BLAS vendor: ", v)
'
check linear_algebra '
using LinearAlgebra, Random, Test
Random.seed!(1234)
A = [4.0 1.0 0.0; 1.0 3.0 1.0; 0.0 1.0 2.0]
b = [1.0, 2.0, 3.0]
x = A \ b
@test norm(A * x - b) < 1e-10
n = 200
M = randn(n, n)
@test norm(M * (inv(M) * ones(n)) - ones(n)) < 1e-6
@test norm(cholesky(Symmetric(A + 3I)).U) > 0
F = lu(A)
@test norm(F.L * F.U - A[F.p, :]) < 1e-10
d = rand(n)
v = rand(n)
@test norm(Diagonal(d) * v - d .* v) == 0
println("eig max abs: ", maximum(abs.(eigvals(Symmetric(A)))))
'
check gemm_threads '
using LinearAlgebra, Base.Threads, Test
println("nthreads=", nthreads())
A = Matrix{Float64}(I, 50, 50)
BLAS.set_num_threads(2)
@test sum(A * A) ≈ 50.0
BLAS.set_num_threads(1)
@test sum(A * A) ≈ 50.0
println("gemm ok across BLAS thread counts")
'
check threads_spawn '
using Base.Threads
c = Atomic{Int64}(0)
@threads for _ in 1:256
    atomic_add!(c, 1)
end
c[] == 256 || error("threaded loop lost iterations: $(c[])")
println("threads ok")
'
check sparse_arrays '
using SparseArrays, LinearAlgebra, Test
S = spdiagm(0 => [4.0, 3.0, 2.0], 1 => [-1.0, -1.0], -1 => [-1.0, -1.0])
x = S \ [1.0, 2.0, 3.0]
@test norm(S * x - [1.0, 2.0, 3.0]) < 1e-10
println("nnz=", nnz(S), " sum=", sum(S))
'
check suitesparse '
using SuiteSparse, SparseArrays, LinearAlgebra, Test
A = spdiagm(0 => [4.0, 3.0, 2.0], 1 => [-1.0, -1.0], -1 => [-1.0, -1.0])
F = cholesky(A)
@test norm(F \ [1.0, 2.0, 3.0] - A \ [1.0, 2.0, 3.0]) < 1e-10
println("chol ok")
'
# Arpack is not a stdlib in Julia 1.12 (only SuiteSparse is), so there is no
# `eigs` in the image to check; sparse symmetric eigenproblems come from external
# packages now.  The dense path is covered by linear_algebra above.
echo "SKIP  arpack (not a 1.12 stdlib)"
check libgit2 '
using LibGit2
repo = mktempdir()
isdir(joinpath(repo, ".git")) && error("tmp dir collision")
r = LibGit2.init(repo)
write(joinpath(repo, "f.txt"), "hello")
LibGit2.add!(r, "f.txt")
c = LibGit2.commit(r, "first"; author=LibGit2.Signature("t", "t@example.com"), committer=LibGit2.Signature("t", "t@example.com"))
println("commit ", string(LibGit2.GitHash(c)))
close(r)
'
check pkg_status 'using Pkg; Pkg.status()'
check pcre_jit '
using Libdl, Test
# Julia asks PCRE2 to JIT every compiled regex (base/regex.jl); SLJIT writes into
# executable memory, which is exactly what breaks under emulated runtimes.
h = dlopen("libpcre2-8.so")
h == C_NULL && error("libpcre2-8.so not found")
# Julia 1.12 no longer accepts a raw dlopen handle in the ccall library slot
# (Libdl.LazyLibrary is the accepted type now), so resolve the symbol and call
# the pointer.
p = dlsym(h, :pcre2_config_8)
val = Ref{Cint}(-1)
rc = ccall(p, Cint, (UInt32, Ref{Cint}), 1, val)  # PCRE2_CONFIG_JIT
rc == 0 || error("pcre2_config failed with ", rc)
println("pcre2 jit support: ", val[])
m = match(r"^(\w+)@([\d.]+)$", "julia@1.12.6")
m === nothing && error("regex did not match")
@test m[1] == "julia"
@test occursin(r"^\d+\.\d+\.\d+", string(VERSION))
println("regex+jit ok")
'
if [ "$NETWORK" = 1 ]; then
	# Use a fresh package depot and resolve the pinned factory set. Pkg.add fetches
	# Bionic native artifacts and the Julia cache sidecar before auto-precompile;
	# strict cache loading then proves the user depot received those images.
	check_factory_packages() {
		local name=factory_library_cache log="$WORK/out.factory_libraries.log" rc
		local project="$WORK/factory-project"
		mkdir -p "$WORK/factory-depot" "$project"
		cp "$SCRIPT_DIR/../smoke/factory-libraries/Project.toml" "$project/Project.toml"
		check_factory_pkg_cache() {
			local cache_name=factory_pkg_cache cache_log="$WORK/out.factory_pkg_cache.log" cache_rc
			run_limited "${TIMEOUT:-900}" env \
				JULIA_DEPOT_PATH="$WORK/factory-depot:$PREFIX/share/julia" \
				JULIA_PKG_OFFLINE=true \
				JULIA_CPU_TARGET=generic \
				julia --compiled-modules=strict --pkgimages=existing --startup=no -e '
using Pkg
println("factory Pkg compiled cache: PASS (", Pkg.VERSION, ")")
			' >"$cache_log" 2>&1
			cache_rc=$?
			if [ "$cache_rc" -eq 0 ]; then
				printf 'PASS  %s\n' "$cache_name"
				pass=$((pass + 1))
			else
				printf 'FAIL  %s (rc=%s)\n' "$cache_name" "$cache_rc"
				tail -40 "$cache_log" | sed 's|^|        |'
				fail=$((fail + 1))
			fi
		}
		check_factory_pkg_cache
		run_limited "${TIMEOUT:-900}" env \
			JULIA_DEPOT_PATH="$WORK/factory-depot:$PREFIX/share/julia" \
			JULIA_PKG_PRECOMPILE_AUTO=1 TERMUX_FACTORY_PROJECT="$project" \
			TERMUX_FACTORY_ACCEPTANCE="$SCRIPT_DIR/../smoke/factory-libraries/acceptance.jl" \
			JULIA_CPU_TARGET=generic \
			julia --compiled-modules=strict --pkgimages=existing --startup=no -e '
using Pkg
Pkg.activate(ENV["TERMUX_FACTORY_PROJECT"])
Pkg.add([
    Pkg.PackageSpec(name="FFTW", version=v"1.10.0"),
    Pkg.PackageSpec(name="oneTBB_jll", version=v"2023.1.0+0"),
    Pkg.PackageSpec(name="JLLWrappers", version=v"1.8.2"),
    Pkg.PackageSpec(name="JSON", version=v"1.13.4"),
    Pkg.PackageSpec(name="StaticArrays", version=v"1.9.25"),
    Pkg.PackageSpec(name="StatsBase", version=v"0.34.14"),
    Pkg.PackageSpec(name="Unitful", version=v"1.29.0"),
    Pkg.PackageSpec(name="DataFrames", version=v"1.8.3"),
    Pkg.PackageSpec(name="Roots", version=v"3.0.15"),
])
include(ENV["TERMUX_FACTORY_ACCEPTANCE"])
println("factory packages, native artifacts, and cache downloads: PASS")
' >"$log" 2>&1
		rc=$?
		if [ "$rc" -eq 0 ]; then
			run_limited "${TIMEOUT:-900}" env \
				JULIA_DEPOT_PATH="$WORK/factory-depot:$PREFIX/share/julia" \
				JULIA_CPU_TARGET=generic TERMUX_FACTORY_ACCEPTANCE="$SCRIPT_DIR/../smoke/factory-libraries/acceptance.jl" \
				julia --compiled-modules=strict --pkgimages=existing --startup=no \
					--project="$project" -e 'include(ENV["TERMUX_FACTORY_ACCEPTANCE"])' >>"$log" 2>&1
			rc=$?
		fi
		if [ "$rc" -eq 0 ]; then
			cache_markers=$(find "$WORK/factory-depot/termux/cache" -type f -name '*.installed' \
				-print -quit 2>/dev/null || true)
			[ -n "$cache_markers" ] || {
				echo "Termux Julia cache sidecar was not installed" >>"$log"
				rc=1
			}
			for pkg in FFTW FFTW_jll oneTBB_jll JSON StaticArrays StatsBase Unitful DataFrames Roots; do
				for extension in ji so; do
					case "$pkg:$extension" in
						FFTW:ji|FFTW:so|FFTW_jll:ji|FFTW_jll:so|oneTBB_jll:ji|oneTBB_jll:so) ;;
						*:so) continue ;;
					esac
					find "$WORK/factory-depot/compiled/v1.12/$pkg" -type f \
						-name "*.$extension" -print -quit 2>/dev/null | grep -q . || {
						echo "downloaded cache is missing $pkg/*.$extension" >>"$log"
						rc=1
					}
				done
			done
		fi
		if [ "$rc" -eq 0 ]; then
			printf 'PASS  %s\n' "$name"
			pass=$((pass + 1))
		else
			printf 'FAIL  %s (rc=%s)\n' "$name" "$rc"
			printf '        --- log start ---\n'
			sed -n '1,8{s|^|        |;p;}' "$log"
			printf '        --- log end ---\n'
			tail -60 "$log" | sed 's|^|        |'
			fail=$((fail + 1))
		fi
	}
	check_factory_packages
	check pkg_add '
using Pkg
Pkg.activate(mktempdir())
Pkg.add("Example")
using Example
println("greet: ", Example.hello("julia"))
'
	check pkg_instantiate_download '
using Pkg
Pkg.activate(mktempdir())
Pkg.add(PackageSpec(name="JSON", version="0.21"))
using JSON
println(JSON.parse("{\"a\":1}"))
'
	check https_tls '
using Downloads, Test
# MbedTLS was removed as a stdlib in 1.12; TLS runs through OpenSSL/libcurl.
s = strip(read(Downloads.download("https://raw.githubusercontent.com/JuliaLang/julia/master/VERSION"), String))
@test occursin(r"^\d+\.\d+", s)
println("https ok: ", s)
'
else
	echo "SKIP  Pkg network tests (pass --network to run them)"
fi
check sharedarrays_sockets 'using SharedArrays, Sockets, Distributed; println("ok")'
# Unicode and Printf cover the stdlib surface; FFTW's external package and its
# factory-installed bionic artifacts are exercised by --network above.
check unicode_printf '
using Unicode, Printf, Test
@test Unicode.normalize("cafe\u0301") == "café"
@printf("%.6f\n", pi)
println("unicode/printf ok")
'
check interactive_utils '
using InteractiveUtils
println("VERSION=", VERSION, " MACHINE=", Sys.MACHINE)
startswith(Sys.MACHINE, "aarch64") || error("unexpected machine")
# versioninfo() reaches Sys.cpu_info(), which libuv cannot read on Android
# (uv_cpu_info: permission denied, EACCES).  The rest of the report is what this
# asserts on; a failure that is not that environmental read rethrows.
try
    versioninfo(; verbose=false)
catch err
    err isa Base.IOError || rethrow()
    println("versioninfo stopped at cpu_info (Android EACCES), as expected")
end
'
check codegen_llvm '
# exercises libjulia-codegen and the LLVM it links
using InteractiveUtils, Test
f(x, y) = x * y + 1
io = IOBuffer()
code_llvm(io, f, (Int, Int); raw=true)
ir = String(take!(io))
occursin("define ", ir) || error("no LLVM IR was emitted")
@test occursin("mul", ir)
println("llvm emitted ", length(ir), " chars")
'
# bin/juliac is a port addition: upstream 1.12 ships share/julia/juliac/juliac.jl
# and no bin/ entry (Makefile:92), so the name has to be asserted by running it -
# a packaged tool that does not exist is a defect no other check here can see.
if command -v juliac >/dev/null 2>&1; then
	jlog="$WORK/out.juliac.log"
	if run_limited "${TIMEOUT:-900}" juliac --help >"$jlog" 2>&1 && grep -q 'output-exe' "$jlog"; then
		printf 'PASS  juliac_launcher\n'
		pass=$((pass + 1))
	else
		printf 'FAIL  juliac_launcher (juliac --help did not answer)\n'
		sed -e 's|^|        |' "$jlog" | head -15
		fail=$((fail + 1))
	fi
else
	printf 'FAIL  juliac_launcher (no juliac on PATH)\n'
	fail=$((fail + 1))
fi

# ... and that it actually builds.  `--help` only proves the name exists; the point
# of the port shipping this driver is that a phone can compile, and it can, because
# --trim brings the peak down from 6.86 GB to 0.43 GB (measured; 6.45 GB of it was
# where the untrimmed run died here).  A regression in the sysimage - the OpenBLAS
# soname that used to make --trim=safe refuse the stdlib's own __init__, for
# instance - is only visible by compiling something.
#
# JULIA_CC is set because the link needs a linker that can see the Android libc's
# versioned unwind symbols: on a phone with ndk-multilib,
# $PREFIX/aarch64-linux-android/lib/libc.so is a stub without them (0 LIBC_R
# versions against 54 in /system/lib64/libc.so) and clang prefers the stub, so every
# link against libjulia.so dies with `_Unwind_*@LIBC_R undefined`.  The flag is GNU
# ld's default for executables, and juliac takes its compiler from JULIA_CC.
if command -v juliac >/dev/null 2>&1; then
	jtdir="$WORK/juliac-trim"
	mkdir -p "$jtdir"
	cat > "$jtdir/hello.jl" <<'JULIAC_TRIM'
function (@main)(args::Vector{String})
    msg = "trim ok\n"
    n = ccall(:write, Cint, (Cint, Ptr{UInt8}, Csize_t), 1, msg, sizeof(msg) - 1)
    return n == sizeof(msg) - 1 ? Cint(0) : Cint(1)
end
JULIAC_TRIM
	jlog="$WORK/out.juliac_trim.log"
	# Captured, never piped: a pipeline here would make the check's verdict depend on
	# whichever end of it the shell reports (see the SIGPIPE note in the recipe).
	jrc=0
	jout=""
	t0=$(date +%s)
	( cd "$jtdir" && JULIA_CC="${JULIA_CC:-clang -Wl,--allow-shlib-undefined}" \
		run_limited "${JULIAC_TIMEOUT:-600}" juliac --experimental --trim=safe \
		--output-exe hello hello.jl ) >"$jlog" 2>&1 || jrc=$?
	t1=$(date +%s)
	if [ "$jrc" -eq 0 ] && [ -x "$jtdir/hello" ]; then
		# Bionic may write linkerconfig/tzdata notices to stderr in the CI rootfs.
		# The compiled program's contract is its stdout and exit status.
		jout=$(timeout 30 "$jtdir/hello" 2>"$jtdir/run.stderr") || jrc=$?
	fi
	if [ "$jrc" -eq 0 ] && [ "$jout" = "trim ok" ]; then
		printf 'PASS  juliac_trim (%s s, %s bytes)\n' "$((t1 - t0))" "$(stat -c %s "$jtdir/hello")"
		pass=$((pass + 1))
	else
		printf 'FAIL  juliac_trim (rc=%s, output=%s)\n' "$jrc" "${jout:-none}"
		sed -e 's|^|        |' "$jlog" | tail -20
		if [ -s "$jtdir/run.stderr" ]; then
			sed -e 's|^|        |' "$jtdir/run.stderr" | tail -10
		fi
		fail=$((fail + 1))
	fi
fi

if [ "$RUNTESTS" = 1 ]; then
	if [ ! -d "$PREFIX/share/julia/test" ]; then
		echo "FAIL  the installed package ships no test suite ($PREFIX/share/julia/test)" >&2
		fail=$((fail + 1))
	else
		echo "-- running Julia test suite subsets through tcr (tags: $TEST_TAGS) --"
		case " $TEST_TAGS " in
		*" threads "*) ;;
		*) echo "SKIP  runtests:threads (high-RSS stress tag; small thread smoke checks passed above)" ;;
		esac
		for tag in $TEST_TAGS; do
			if [ ! -e "$PREFIX/share/julia/test/$tag.jl" ] && [ ! -d "$PREFIX/share/julia/test/$tag" ]; then
				printf 'SKIP  runtests:%s (not in the installed test suite)\n' "$tag"
				continue
			fi
			log="$WORK/runtest.$tag.log"
			code="Base.runtests([\"$tag\"]; ncores=1)"
			run_limited "${RUNTEST_TIMEOUT:-3600}" julia --startup=no -e "$code" >"$log" 2>&1
			rc=$?
			if [ "$rc" -eq 0 ]; then
				printf 'PASS  runtests:%s\n' "$tag"
				pass=$((pass + 1))
			else
				printf 'FAIL  runtests:%s (rc=%s)\n' "$tag" "$rc"
				tail -20 "$log" | sed -e 's|^|        |'
				fail=$((fail + 1))
			fi
		done
	fi
fi

echo
echo "== summary: $pass pass, $fail fail =="
[ "$fail" -eq 0 ] || exit 6
echo "SMOKE: PASS"
