# Julia para Termux (aarch64)

Port de **Julia v1.12.6** a Termux/Android aarch64 usando el build system de
`termux-packages`. El build corre en **CI sobre un runner arm64**
(`ubuntu-24.04-arm`) que materializa un prefijo Termux real: es el modo
**on-device** de termux-packages, con **host == target** y el `clang` de Termux
como compilador. **No es cross-compilación.**

Remoto: `https://github.com/Leonisaurov/julia-termux` (rama `main`).

> **Lee primero**: `AGENTS.md` (reglas operativas vigentes) y `PROGRESS.md`
> (estado con evidencia, run IDs y minutos: la única fuente que dice dónde está
> realmente el build). `ARCHITECTURE.md` explica el por qué del sistema de build
> y sus gates.

## Qué es y qué no es

- Receta declarativa de termux-packages en `packages/julia/build.sh`
  (`TERMUX_PKG_VERSION=1.12.6`, `packages/julia/build.sh:6`), con 28 parches
  `*.patch` junto a la receta y 2 en `packages/julia/patches/deps/`.
- Build nativo bionic: `build-package.sh` se ejecuta en su rama on-device porque
  el action crea `/system/bin/app_process`
  (`.github/actions/termux-builder/action.yml:51-52`), y con host == target el
  **LLVM bundled** (`USE_SYSTEM_LLVM := 0`, `packages/julia/build.sh:84`) es
  compilarable.
- **Ruta muerta, no la uses**: `XC_HOST`, `HOSTCC`, `BUILDING_HOST_TOOLS`,
  `host-flisp`. Era el builder Docker de x86_64: compilaba LLVM 60-76 min para
  morir en `llvm-min-tblgen: Exec format error`. Sus ficheros
  (`scripts/Dockerfile`, `scripts/run-docker.sh`,
  `scripts/build-deps-docker.sh`, `scripts/build-local.sh`,
  `scripts/setup-ccache-docker.sh`, `scripts/patch-fuse-overlayfs.sh`) **fueron
  borrados el 2026-10-09** para que no quede nada que reintroducir; si alguien
  vuelve a escribirlos, esos nombres siguen siendo la ruta muerta. Tampoco existe
  `packages/llvm-julia`: hoy LLVM se compila desde `deps/llvm.mk`.

## Estado actual (2026-12-01)

La release estable `julia-latest` sigue intacta. La candidata para Termux con
`HostPlatform().tags["libc"] == "bionic"` es la pre-release
[`julia-bionic-factory-preview-20261201-r5`](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261201-r5).
Incluye TermuxRegistry, los defaults de FFTW y oneTBB, sus bibliotecas Bionic
con nombres de producto y sonames, el bootstrap de General en Pkg y la caché
compilada de Pkg generada en CI. Así el primer arranque reutiliza la caché y el
teléfono no tiene que compilar Pkg para instalar paquetes.
La Julia del paquete y las bibliotecas nativas llegan preconstruidas. Al añadir
paquetes Julia como FFTW, Pkg aún puede generar sus cachés de paquetes en el
teléfono si no las encuentra en el depot; r5 elimina la compilación fría de Pkg,
pero no trae cachés para todo el ecosistema Julia.

El build y la publicación con caché de Julia fueron correctos ([run
`46562605720`](https://github.com/Leonisaurov/julia-termux/actions/runs/46562605720)).
Después, CI descargó la release pública, verificó los hashes e instaló el paquete
en un rootfs Bionic ARM64: **27 pass / 0 fail** ([smoke
`46564606385`](https://github.com/Leonisaurov/julia-termux/actions/runs/46564606385)),
incluidos el arranque de Pkg desde la caché incluida, `Pkg.add`, FFTW y los tres
productos de `oneTBB_jll`. El tag de estrés `threads` (>2 GB RSS) se omite por
defecto. El usuario confirmó anteriormente el first-run de FFTW y oneTBB en un
teléfono con r3; falta instalar r5 y ejecutar la batería completa en un teléfono.
También faltan los otros 37 overrides y consumidores.

| Pieza | Estado |
|---|---|
| Release estable `julia-latest` | Conservada sin cambios; smoke histórico 21/21 |
| Candidata bionic publicada | `julia-bionic-factory-preview-20261201-r5`; `.deb`, pacman, bundle y checksums |
| Artefacto bionic de oneTBB | Construido e integrado; adapters incluyen nombres de producto y sonames |
| Integración de fábrica | r5: bootstrap, defaults FFTW/oneTBB y caché precompilada de Pkg |
| Fallback de `Artifacts` para bionic | CI 5/5, incluida la plataforma host bionic |
| Rebuild con el fallback | CI verde (`46426037535`); defaults integrados publicados en `46476708196` con cache hit |
| Julia, BLAS, SparseArrays, SuiteSparse y LibGit2 | QEMU ARM64/bionic: pasan |
| FFTW_jll | QEMU: override UUID/nombre, wrapper `-gnu`, `dlopen` y FFT plan/execute pasan |
| Smoke r5 en rootfs Bionic/ARM64 | CI `46564606385`: 27 pass / 0 fail; tag stress `threads` omitido por RSS |
| Termux físico | r3: `FFTW + oneTBB first-run: PASS`; falta instalar r5 y validar otros 37 overrides |

El registro fechado, los run IDs y los límites de lo demostrado están en
`PROGRESS.md` y `PLAN-plataforma-bionic.md`.

## Cómo se construye

### 1. Gate local (obligatorio antes de cualquier run)

Un rebuild nativo completo tardó 66 min; el workflow entero 75 min. Con cache hit,
la corrida de publicación tardó 12 min. El gate estático local responde en segundos.

```bash
bash scripts/lint-workflows.sh    # YAML parseable + bash -n en cada run: + uses: locales
bash scripts/rehearse-recipe.sh   # el gate completo: replay de parches y configure + sondas
```

`scripts/rehearse-recipe.sh` reimprime el stage de parches y el `configure`
contra el tarball real pineado y deriva/verifica sonames y triplet
**preguntándole a `make` y al propio fuente** (`scripts/symlinked-libraries.sh`,
`scripts/embedded-triplet.sh`, `packages/julia/soname-aliases.sh`). Su veredicto
es `GATE: PASS` / `GATE: FAIL` (`exit 5` en FAIL).

### 2. El workflow

`.github/workflows/build-package.yml`, disparado por `push` a `main` (solo sobre
`packages/**`, `scripts/**`, `.github/**`) o por `workflow_dispatch`. DAG:

```
lint (gate estático, ubuntu-24.04-arm)
  └─ build (julia .deb, ubuntu-24.04-arm)
       └─ bundle (.pkg.tar.xz + julia-termux-aarch64.tar.gz + SHA256SUMS.txt)
            └─ publish (solo con input publish=true)
```

- El job `build` clona `termux-packages`, copia `packages/julia` encima y ejecuta
  `./build-package.sh -s --format debian -j "$(nproc)" -o "$GITHUB_WORKSPACE/output" julia`
  desde un script generado en `$RUNNER_TEMP/run-build.sh`, con shebang del prefijo
  (`build-package.yml:224-231`).
- `bundle` convierte el `.deb` con `scripts/make-pacman-pkg.sh` y verifica que
  ambos formatos lleven los mismos bytes.
- **Publicar es explícito**: `workflow_dispatch` con `publish=true`
  (`build-package.yml:444`; **off por defecto**). Un build verde no publica nada
  ni mueve el puntero `julia-latest`.

### 3. Inspeccionar un run

```bash
gh run list --limit 3 --json databaseId,status,conclusion,createdAt
gh run view <id> --json status,conclusion          # fuente de verdad
gh run view <id> --json jobs -q '.jobs[] | {name, conclusion}'
```

Ejemplo real (leído el 2026-10-08):

```json
[{"conclusion":"failure","createdAt":"2026-10-08T23:55:41Z","databaseId":37862103015,"status":"completed"},
 {"conclusion":"failure","createdAt":"2026-10-08T23:30:44Z","databaseId":37859841658,"status":"completed"},
 {"conclusion":"failure","createdAt":"2026-10-08T22:12:16Z","databaseId":37851961397,"status":"completed"}]
```

Los tres murieron en el mismo mensaje (`could not load library "libgmp.so.10"`)
por causas distintas y cada uno falsificó la hipótesis del anterior:
37851961397 pidió los sonames versionados que no existían, 37859841658 los creó
demasiado tarde (después de `make`, que es donde arranca la sysimage) y
37862103015 los creó ocho, antes de `make`, pero en `usr/lib/julia` — el
directorio que el loader no mira. El detalle con marcas de tiempo está en
`PROGRESS.md`. No uses `gh run watch`: devolvió 0 en runs fallidos
(`PROGRESS.md` "Notas").

### 4. Por qué Julia se construye en CI

El rebuild nativo tardó 66 min en el runner y el workflow completo 75 min; con
cache hit, la corrida de publicación tardó 12 min. Un teléfono de 11 GB no
alcanza para compilar Julia desde fuentes. El paquete lleva Julia, sus bibliotecas
nativas y las cachés de las stdlibs construidas en CI. Pkg puede precompilar las
dependencias Julia que se añadan después; r5 incluye la caché de Pkg parcheado y
evita ese primer coste para el propio Pkg.

## Descargar e instalar la candidata bionic

En el shell predeterminado de Termux (fish), descarga el `.deb` y sus checksums desde la
[pre-release r5](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261201-r5):

```fish
set BASE https://github.com/Leonisaurov/julia-termux/releases/download/julia-bionic-factory-preview-20261201-r5
curl -fL "$BASE/julia_1.12.6_aarch64.deb" -o julia_1.12.6_aarch64.deb
curl -fL "$BASE/SHA256SUMS.txt" -o SHA256SUMS.txt
grep '  julia_1.12.6_aarch64.deb$' SHA256SUMS.txt | sha256sum -c -
apt install ./julia_1.12.6_aarch64.deb
julia --version
julia -e 'using Base.BinaryPlatforms; println(Base.BinaryPlatforms.HostPlatform())'
```

Usa `apt install` para que apt instale las dependencias declaradas, incluido
`libtbb`. Si ya ejecutaste `dpkg -i` y dejó Julia sin configurar por esa
dependencia, termina la instalación con `apt install -f`. En Termux basado en
pacman, descarga el paquete y comprueba su hash antes de instalarlo:

```fish
curl -fL "$BASE/julia-1.12.6-0-aarch64.pkg.tar.xz" -o julia-1.12.6-0-aarch64.pkg.tar.xz
grep '  julia-1.12.6-0-aarch64.pkg.tar.xz$' SHA256SUMS.txt | sha256sum -c -
pacman -U --overwrite '*' ./julia-1.12.6-0-aarch64.pkg.tar.xz
```

La candidata r5 incluye el bootstrap, FFTW y oneTBB. Para probar la FFT nativa
sin ejecutar `Pkg.add` ni precompilar paquetes Julia, usa este smoke. La opción
`--compiled-modules=existing` exige que Pkg use la caché incluida:

```fish
env JULIA_DEPOT_PATH="$PREFIX/share/julia" julia --startup-file=no --compiled-modules=existing -e '
using Pkg, Libdl, LinearAlgebra
@assert Base.BinaryPlatforms.HostPlatform().tags["libc"] == "bionic"
@assert [1.0 2.0; 3.0 4.0]^2 == [7.0 10.0; 15.0 22.0]

prefix = ENV["PREFIX"]
fftw = Libdl.dlopen(joinpath(prefix, "share/julia/termux/artifacts/fftw-bionic/lib/libfftw3.so"))
@assert ccall(Libdl.dlsym(fftw, :fftw_init_threads), Cint, ()) == 1
plan_fn = Libdl.dlsym(fftw, :fftw_plan_dft_1d)
execute_fn = Libdl.dlsym(fftw, :fftw_execute_dft)
destroy_fn = Libdl.dlsym(fftw, :fftw_destroy_plan)
input = ComplexF64[1, 2, 3, 4]
spectrum, restored = similar(input), similar(input)
forward = ccall(plan_fn, Ptr{Cvoid}, (Cint, Ptr{ComplexF64}, Ptr{ComplexF64}, Cint, Cuint), 4, input, spectrum, -1, Cuint(64))
@assert forward != C_NULL
ccall(execute_fn, Cvoid, (Ptr{Cvoid}, Ptr{ComplexF64}, Ptr{ComplexF64}), forward, input, spectrum)
ccall(destroy_fn, Cvoid, (Ptr{Cvoid},), forward)
backward = ccall(plan_fn, Ptr{Cvoid}, (Cint, Ptr{ComplexF64}, Ptr{ComplexF64}, Cint, Cuint), 4, spectrum, restored, 1, Cuint(64))
@assert backward != C_NULL
ccall(execute_fn, Cvoid, (Ptr{Cvoid}, Ptr{ComplexF64}, Ptr{ComplexF64}), backward, spectrum, restored)
ccall(destroy_fn, Cvoid, (Ptr{Cvoid},), backward)
restored ./= 4
@assert isapprox(input, restored; atol=1e-12)

tbb = [Libdl.dlopen(joinpath(prefix, "lib", name)) for name in ("libtbb.so", "libtbbmalloc.so", "libtbbmalloc_proxy.so")]
@assert length(tbb) == 3
println("Pkg cache + BLAS: PASS")
println("FFTW native round-trip: PASS")
println("oneTBB native libraries: PASS")
'
```

Este smoke solo carga stdlibs ya precompiladas y bibliotecas nativas; no descarga
paquetes ni usa `~/.julia`. Para probar además el `Pkg.add` frío de FFTW/oneTBB,
la CI pasó el first-run de r5. También puedes ejecutar la batería acotada del
repositorio con `bash scripts/device-smoke.sh <bundle> --network`; limita Julia a un job y 1.5 GB
de RSS por defecto. CI ejecuta `--network --runtests` sobre un rootfs Bionic; allí
el límite de la precompilación fría se eleva a 2.5 GB. El first-run FFTW/oneTBB
fue confirmado en el teléfono con r3. El smoke completo de r5 en Android físico
y los otros JLLs siguen pendientes.

## Cómo instalar la release estable actual

`julia-latest` sigue disponible sin cambios:

```bash
sha256sum -c SHA256SUMS.txt
dpkg -i julia_*_aarch64.deb          # Termux basado en apt
pacman -U julia-*.pkg.tar.xz         # Termux basado en pacman (repo: repo.json)
```

Dependencias de runtime declaradas en la receta (`packages/julia/build.sh:17`):
`7zip, curl, libc++, libgit2, libgmp, libmpfr, libnghttp2, libopenblas, libssh2,
openssl, pcre2, suitesparse, zlib`. La lista de build
(`packages/julia/build.sh:31`) añade `clang`, `cmake`, `llvm`, `lld`, `python`,
`patchelf`, `blas-openblas` y otras herramientas; `blas-openblas` es solo
dependencia de build (el symlink que crea `julia-base` apunta en runtime a
`$PREFIX/lib/libopenblas.so`, ya cubierto).

## Cómo se prueba en el dispositivo

```bash
bash scripts/device-smoke.sh <ruta-o-URL-del-bundle>              # instala y asserts
bash scripts/device-smoke.sh <bundle> --network --runtests        # + descargas Pkg + test/
bash scripts/device-diag.sh                                       # diagnóstico de lo ya instalado
```

Estos comandos se ejecutan en Termux. El workflow `probe-native-termux.yml` también
corre `device-smoke.sh` sobre un rootfs Bionic ARM64 materializado en CI; ese
resultado no equivale a una prueba en el kernel de Android.
`scripts/device-smoke.sh` instala el paquete, comprueba checksums y ejecuta
`--version`, `hello`, `dlpath` de los sonames versionados, BLAS/LinearAlgebra,
SparseArrays/SuiteSparse, LibGit2, `Pkg.status()`, PCRE2 JIT, threads,
codegen LLVM y, con `--runtests`, partes de la batería propia de Julia
(`Base.runtests`) vía `tcr`. Su salida `SMOKE: PASS` es la definición de hecho:
"compila" no es "funciona".

El conjunto por defecto de `--runtests` omite el tag completo `threads`: en el
smoke ARM64 superó 2 GB de RSS. Los checks pequeños `gemm_threads`,
`threads_spawn` y `SharedArrays` sí corren dentro del límite. Para incluir el
stress test completo en un dispositivo con memoria suficiente, pásalo explícitamente:
`TEST_TAGS="ccall llvmcall regex sysinfo threads" TCR_RSS_LIMIT_MB=2304`.

ARPACK se marca como `SKIP` porque ya no forma parte de las stdlibs de Julia 1.12.

El smoke incluye `scripts/tcr` (vendorizado desde
[`Leonisaurov/tcr`](https://github.com/Leonisaurov/tcr)): todas las llamadas a
Julia y `juliac` corren con prioridad `nice 19`, un job/hilo, un límite de RSS de
1536 MB y una reserva mínima de 512 MB de memoria disponible. Si tu teléfono
tiene más memoria, puedes ajustar los límites; por ejemplo:

```bash
TCR_RSS_LIMIT_MB=2048 TCR_MIN_RAM_MB=768 bash scripts/device-smoke.sh <bundle>
```

`TCR_JOBS` ajusta el número máximo de jobs e hilos. `TCR_NICE` también permite
cambiar la prioridad. Si se alcanza un límite de memoria, `tcr` detiene el
proceso de prueba para proteger el resto del sistema.

## Limitaciones y terreno minado

- **Termux no tiene FHS**: `PREFIX=/data/data/com.termux/files/usr`,
  `TMPDIR=$PREFIX/tmp`; nunca `/tmp`, `/usr/bin`, `/etc`; shebangs absolutos y no
  existe `/usr/bin/env`.
- El shell interactivo del usuario es **fish**: envuelve `VAR=val cmd` en
  `sh -c '…'`.
- **`concurrency` con `cancel-in-progress: true`** (`build-package.yml:35-37`):
  empujar con un run en curso **lo cancela**.
- **Caché**: la clave del artefacto incluye `hashFiles('packages/julia/**')`
  (`build-package.yml:182,336`). Tocar la receta o cualquier `*.patch` paga
  un rebuild completo (66 min medidos en el último run).
- **SONAMEs**: Termux publica librerías sin versión en el SONAME, mientras el
  fuente de Julia pide nombres glibc-style como literales (`base/gmp.jl:32` →
  `"libgmp.so.10"`) y `dlopen` de Android empareja el nombre de fichero. Lo
  resuelve `packages/julia/soname-aliases.sh`, enlazado **antes** de `make`
  (`termux_link_soname_aliases`, `packages/julia/build.sh:157-174`, llamado en
  `build.sh:192` dentro de `termux_step_make`). El **directorio** también se
  deriva, no se escribe a mano: es el `$(build_shlibdir)` de make (donde vive
  `libjulia-internal.so`, cuyo `RUNPATH` es solo `$ORIGIN`) en el árbol de build y
  `$(private_libdir)` en el instalado — `scripts/runtime-library-dir.sh` se lo
  pregunta a make y `rehearse-recipe.sh` confronta la respuesta con la receta.
- Salida del teléfono: no hay `libgcc_s`/`libgfortran`/`libstdc++` (Termux usa
  clang + libc++), así que `JULIA_PRECOMPILE := 1` y el precompile paralelo son
  terreno todavía no medido en Android.
- Solo **aarch64**.

## Índice del repo

```
packages/julia/          receta + 28 parches + patches/deps/ + soname-aliases.sh
scripts/                 gates locales (lint-workflows.sh, rehearse-recipe.sh),
                         derivaciones (symlinked-libraries.sh, embedded-triplet.sh,
                         runtime-library-dir.sh),
                         make-pacman-pkg.sh, device-smoke.sh, device-diag.sh
.github/workflows/       build-package.yml (lint → build → bundle → publish)
.github/actions/         termux-builder/ (materializa el prefijo en el runner),
                         zram/ (swap comprimido del job build, tolerante a fallo)
.github/scripts/         termux-closure-resolver.py (cierre de dependencias)
repo.json                formato de paquete publicado (pacman/termux-main)
PROGRESS.md              fuente fechada del estado con evidencia
AGENTS.md                reglas operativas para agentes
ARCHITECTURE.md          por qué del build system y sus gates
```

Restos que aún existen y conviene no seguir: `ndk-patches/` (vacío), `trace-dl/` y
`tasks/` (notas y trazas de sesiones anteriores). Los ficheros del builder Docker
ya están borrados (§ "Qué es y qué no es"). `.github/actions/zram/` **sí se usa**:
es la red de swap comprimido del job `build`.

## Licencia y créditos

Este repo es una **fork de trabajo de `termux-packages`**
(https://github.com/termux/termux-packages), cuyo build system se usa tal cual.
Julia es software **MIT** (`packages/julia/build.sh:4`); este repo **no incluye
ningún fichero `LICENSE` propio** y no se afirma lo contrario. Gracias a
Termux (https://termux.dev) y a JuliaLang (https://julialang.org).
