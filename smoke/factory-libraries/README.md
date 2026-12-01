# Factory library acceptance project

This small project exercises the FFTW and oneTBB stack shipped by Julia
Termux r6, plus the Termux OpenBLAS library. It uses the exact factory
`Project.toml` and `Manifest.toml` installed by the package. It does not resolve
packages, download artifacts, or precompile them.

The runner puts a fresh empty depot first in `JULIA_DEPOT_PATH` and starts Julia
with `--compiled-modules=strict --pkgimages=existing`. Missing package caches
therefore fail the run instead of being generated. It checks:

- FFTW complex Float64 and Float32 transforms, real transforms, a 2D transform,
  and a reusable FFT plan.
- oneTBB's three JLL products and its `scalable_malloc`/`scalable_free` API,
  including writing and reading allocated memory.
- A BLAS matrix multiplication through Julia's BLAS interface.
- That the fresh depot received no compiled Julia package images.

From Termux, clone this branch and run the project:

```sh
git clone --branch codex/bionic-artifacts-20261130 https://github.com/Leonisaurov/julia-termux.git
cd julia-termux
bash smoke/factory-libraries/run.sh
```

The test is intentionally small and single-threaded. It validates these pinned
factory packages and native libraries; it does not certify every package in the
Julia ecosystem.
