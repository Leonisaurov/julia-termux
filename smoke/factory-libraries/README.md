# Factory library acceptance project

This project exercises a broad starter set for numerical work, data analysis,
tabular I/O, graphs, interpolation, and utility code. The checked-in project
pins 22 direct dependencies. Their expanded cache sidecar is included in the
published [r9 prerelease](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261202-r9),
so this acceptance project can now be run against that release. It creates a
fresh user depot, installs these exact package versions with Pkg, and verifies
that Julia package and native images come from the Termux cache rather than
being compiled on the device.

The runner puts a fresh empty depot first in `JULIA_DEPOT_PATH` and starts Julia
with `--compiled-modules=strict --pkgimages=existing`. Missing package caches
therefore fail the `Pkg.add` instead of being generated. It checks:

- FFTW complex Float64 and Float32 transforms, real transforms, a 2D transform,
  and a reusable FFT plan.
- oneTBB's three JLL products and its `scalable_malloc`/`scalable_free` API,
  including writing and reading allocated memory.
- A BLAS matrix multiplication through Julia's BLAS interface.
- JSON encode/decode, StaticArrays arithmetic, StatsBase summaries, Unitful
  conversion, DataFrames construction, and Roots root finding.
- FiniteDiff's derivative, QuadGK integration, DataStructures stack operations,
  PrettyTables output, and a reproducible StableRNG stream.
- CSV/Tables/CategoricalArrays data handling and a zlib compression round-trip
  through Julia's standard-library `Zlib_jll` and Termux's system zlib.
- Graphs path finding, Distances metrics, Interpolations, and one short
  BenchmarkTools trial.
- The wider `device-smoke.sh` battery checks GMP/MPFR, zlib, libssh2,
  curl/OpenSSL/nghttp2, 7zip, libgit2, PCRE2, SuiteSparse, and the Julia stdlibs.
- That Pkg installed a verified cache sidecar and `.ji`/native images for the
  package roots into the temporary user depot.

From Termux, clone this branch and run the project:

```sh
git clone --branch codex/bionic-artifacts-20261130 https://github.com/Leonisaurov/julia-termux.git
cd julia-termux
bash smoke/factory-libraries/run.sh
```

The test is intentionally small and single-threaded. It validates this pinned
factory set and native libraries; it does not certify every package in the Julia
ecosystem. ForwardDiff and Distributions remain outside this layer because they
depend on `OpenSpecFun_jll`, which has no upstream Android artifact yet.
