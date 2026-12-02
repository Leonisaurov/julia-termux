# Factory library acceptance project

This project exercises Julia Termux's pinned numerical, data, and utility
packages plus the Termux native libraries. The expanded set is prepared for the
next factory build; the currently published r7 still ships only the earlier
FFTW/oneTBB cache set. It uses the exact factory `Project.toml` and `Manifest.toml`
in the factory sidecar of the matching package. It creates a fresh user depot,
uses Pkg to install this pinned set, and verifies that package and native images
are downloaded from the Termux cache rather than generated on the device.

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
ecosystem. Wait for the matching factory release before running it; r7 predates
the expanded package manifest.
