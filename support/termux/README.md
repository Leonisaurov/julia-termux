# Termux Julia package defaults

`build-package.yml` first restores the cached Julia `.deb`, then injects the
Termux registry and a small Pkg hook. It rebuilds the patched Pkg cache on the
ARM/Bionic runner and creates a separate Julia package-cache sidecar. Before
the `.deb` is bundled, FFTW, oneTBB, their optional Julia sources and compiled
images, the factory environment, and the build-only artifact overrides are
removed from the base package.

- `TermuxRegistry/` carries the Bionic-aware `JLLWrappers` 1.8.2 fork and
  `BionicArtifacts.toml`. The artifact entries pin the Bionic native release
  URL, SHA256, and Git tree hash. CI inserts the matching cache sidecar URL and
  SHA256 into the catalog inside the release package.
- `Pkg-Registry.jl.patch` makes Pkg add `General` on first use when the bundled
  Termux registry is already visible. It matches the Termux registry UUID so
  Pkg's synthetic registry in its precompile workload stays offline.
- `Pkg-BionicArtifacts.jl.patch` and `TermuxBionicArtifacts.jl` install the
  matching native artifact and Julia cache into the first user depot before
  Pkg's automatic precompile. Both downloads are SHA256-checked; the cache
  archive is fetched and unpacked through `Pkg.PlatformEngines`, and filesystem
  cleanup uses `Base.rm` to avoid Pkg's `rm` API. Missing or incompatible cache
  metadata fails the `Pkg.add` operation instead of asking the phone to generate
  the cache. The registry-wide cache can be fetched by a curated package root,
  including pure Julia packages such as Tables that have no Bionic artifact
  mapping of their own. An unrelated package add does not fetch that sidecar.
- `inject-termux-defaults.sh` exposes Termux's installed `zlib` through an
  artifact-shaped symlink for `Zlib_jll`. Its override includes the pinned
  aarch64 glibc tree hash used by the Bionic wrapper fallback, because an
  Overrides.toml name mapping alone cannot select an artifact for a platform
  absent upstream. The base `.deb` retains only this runtime-library override;
  FFTW and oneTBB remain on-demand native artifacts.
- The base retains Pkg, the Bionic-aware `JLLWrappers`, and `Preferences`
  sources/caches. FFTW, oneTBB, and the remaining optional JLL stack arrive on
  demand from their library and cache releases.

The injection happens after Julia's long build, so it does not change the
`packages/julia/**` cache key or require rebuilding Julia. The acceptance job
uses a fresh user depot and the real system-depot path, temporarily hiding the
build-only optional files so Julia's own cache identity stays valid. It runs
normal `Pkg.add` with strict existing-cache loading and checks the FFTW
transform and oneTBB products before a release can be published.
