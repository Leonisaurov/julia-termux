# Termux Julia package defaults

`scripts/inject-termux-defaults.sh` adds these files to the distributable Julia package
after the cached Julia build completes:

- `TermuxRegistry/` is a snapshot of
  `Leonisaurov/TermuxRegistry` at `7bdd6e06073d8a76aa1da1314a57e69e65277762`.
  It provides the bionic `JLLWrappers` 1.8.2 fork.
- `Pkg-Registry.jl.patch` targets the Pkg source commit pinned by Julia 1.12.6
  (`2060a4342550eb25d235f48282c98c882e25aa45`). It makes Pkg add `General` on
  first use when the bundled Termux registry is already visible. The check keys
  on the Termux registry UUID so Pkg's synthetic registry in its own precompile
  workload does not trigger a network clone.
- `FFTW` is fetched from the public `fftw-bionic` release and verified against
  SHA256 `3c3e8f5081a111befb7f68d46e9aa1f8dd8168cde43d35f64bb62a4918907ec0`.
  The package writes its UUID/name override to the read-only system depot and
  stores the artifact alongside that depot.
- `oneTBB_jll` uses Termux's prebuilt `libtbb` package. The factory adds `libtbb`
  to the final package dependencies and ships adapters for both the JLL's
  unversioned product names and versioned sonames, pointing to Termux's
  prebuilt libraries. The older separately compiled oneTBB artifact is no longer
  needed.

The injection runs before pacman conversion so the `.deb` and `.pkg.tar.xz`
carry identical runtime files. It does not modify the long Julia build cache.
The build then regenerates and packages Pkg's compiled cache against the patched
stdlib source. This avoids making the phone recompile the Pkg standard library
on first use.
