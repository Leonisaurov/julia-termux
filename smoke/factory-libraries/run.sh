#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
JULIA_BIN="${JULIA:-$PREFIX/bin/julia}"
FACTORY_DEPOT="$PREFIX/share/julia"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TCR_BIN="$REPO_ROOT/scripts/tcr"

[ -x "$JULIA_BIN" ] || {
	echo "Julia not found at $JULIA_BIN" >&2
	exit 2
}
[ -f "$FACTORY_DEPOT/registries/TermuxRegistry/BionicArtifacts.toml" ] || {
	echo "Termux factory registry missing; install the Julia Termux factory package first" >&2
	exit 2
}
[ -f "$TCR_BIN" ] || {
	echo "resource limiter missing: $TCR_BIN (clone the complete repository)" >&2
	exit 2
}

mkdir -p "$PREFIX/tmp"
WORK="$(mktemp -d "$PREFIX/tmp/factory-libraries.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/project" "$WORK/bootstrap" "$WORK/depot"
cp "$SCRIPT_DIR/Project.toml" "$WORK/project/Project.toml"
cat > "$WORK/bootstrap/Project.toml" <<'EOF'
[deps]
Tables = "bd369af6-aec1-5ad0-b16a-f7cc5008161c"

[compat]
julia = "1.12"
EOF

export JULIA_DEPOT_PATH="$WORK/depot:$FACTORY_DEPOT"
unset JULIA_COMPILED_CACHE_PATH
export JULIA_PKG_PRECOMPILE_AUTO=1
export JULIA_CPU_TARGET=generic
export JULIA_NUM_THREADS="${JULIA_NUM_THREADS:-1}"
export JULIA_NUM_PRECOMPILE_TASKS="${JULIA_NUM_PRECOMPILE_TASKS:-1}"
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
export TMPDIR="$WORK"
export TERMUX_FACTORY_PROJECT="$WORK/project"
export TERMUX_FACTORY_BOOTSTRAP_PROJECT="$WORK/bootstrap"
export TERMUX_FACTORY_ACCEPTANCE="$SCRIPT_DIR/acceptance.jl"

echo "== Julia factory package set: strict cache-only first run"
echo "limits: jobs=1 rss=${TCR_RSS_LIMIT_MB:-1536}MB reserve=${TCR_MIN_RAM_MB:-512}MB"
timeout "${FACTORY_SMOKE_TIMEOUT:-900}" bash "$TCR_BIN" \
	-n "${TCR_NICE:-19}" -j 1 \
	-m "${TCR_RSS_LIMIT_MB:-1536}" -r "${TCR_MIN_RAM_MB:-512}" -- \
	"$JULIA_BIN" \
		--startup-file=no \
		--project="$WORK/project" \
		--compiled-modules=strict \
		--pkgimages=existing \
		-e '
using Pkg
include(joinpath(dirname(ENV["TERMUX_FACTORY_ACCEPTANCE"]), "FactorySet.jl"))
Pkg.activate(ENV["TERMUX_FACTORY_BOOTSTRAP_PROJECT"])
FactoryLibrarySet.add!(names=["Tables"])
using Tables
table_rows = [(a=1, b=2)]
@assert Tables.istable(typeof(table_rows))
@assert first(Tables.rows(table_rows)) == table_rows[1]
Pkg.activate(ENV["TERMUX_FACTORY_PROJECT"])
FactoryLibrarySet.assert_project()
FactoryLibrarySet.add!()
FactoryLibrarySet.assert_versions()
include(ENV["TERMUX_FACTORY_ACCEPTANCE"])
'

find "$WORK/depot/termux/cache" -type f -name '*.installed' \
	-print -quit 2>/dev/null | grep -q . || {
	echo "FAIL: Pkg did not download a verified factory cache sidecar" >&2
	exit 3
}
for package in FFTW FFTW_jll oneTBB_jll JSON StaticArrays StatsBase Unitful DataFrames Roots CSV Tables CategoricalArrays DataStructures Distances FiniteDiff Graphs Interpolations PrettyTables QuadGK StableRNGs BenchmarkTools; do
	find "$WORK/depot/compiled/v1.12/$package" -type f -name '*.ji' \
		-print -quit 2>/dev/null | grep -q . || {
		echo "FAIL: precompiled cache is missing for $package" >&2
		exit 3
	}
done
for package in FFTW FFTW_jll oneTBB_jll; do
	find "$WORK/depot/compiled/v1.12/$package" -type f -name '*.so' \
		-print -quit 2>/dev/null | grep -q . || {
		echo "FAIL: native package image is missing for $package" >&2
		exit 3
	}
done

echo "PASS: strict factory cache-only first run; no package precompile occurred"
