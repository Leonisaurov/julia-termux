# Julia para Termux / Android (paquete verificado aarch64)

Port de **Julia v1.12.6** a Termux/Android usando el build system de
`termux-packages`. El paquete que hoy se distribuye y se ha probado es aarch64.
El build vigente corre en **CI sobre un runner arm64**
(`ubuntu-24.04-arm`) que materializa un prefijo Termux real: es el modo
**on-device** de termux-packages, con **host == target** y el `clang` de Termux
como compilador. **No es cross-compilación.**

Remoto: `https://github.com/Leonisaurov/julia-termux` (rama `main`).

> **Lee primero**: `AGENTS.md` (reglas operativas vigentes) y `PROGRESS.md`
> (estado con evidencia, run IDs y minutos: la única fuente que dice dónde está
> realmente el build). `ARCHITECTURE.md` explica el por qué del sistema de build
> y sus gates.

## Qué es y qué no es

- **Paquete descargable actual: aarch64 (ARM64).** La receta ahora asigna
  triplets Bionic para las cuatro arquitecturas que publica Termux: `aarch64`,
  `x86_64`, `i686` y `arm` (ARMv7). El preflight confirma que sus dependencias
  están disponibles; todavía faltan compilar y pasar smoke de Julia para las
  otras tres antes de ofrecer paquetes para ellas. En `arm` e `i686`, SuiteSparse
  se compila desde la fuente fijada de Julia porque Termux no publica ese
  paquete para esos dos índices. El AVD x86_64 de CI probó el artefacto ARM64
  dentro de un guest Bionic mediante PRoot/QEMU; no es una build x86_64 de Julia.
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

## Estado actual (2026-12-03)

La release estable `julia-latest` sigue intacta. La candidata Bionic más reciente
es la pre-release
[`julia-bionic-factory-preview-20261202-r9`](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261202-r9).
Incluye el runtime Termux, los artefactos nativos FFTW y oneTBB para Bionic y un
sidecar de imágenes Julia `.ji`/`.so` para FFTW, oneTBB, JSON, StaticArrays,
StatsBase, Unitful, DataFrames y Roots, con sus dependencias. En CI, un depot
limpio cargó este conjunto con `--compiled-modules=strict --pkgimages=existing`;
en este modo cache-only, si falta una imagen la prueba falla en vez de generarla.
Fuera de este conjunto aún puede hacer falta precompilar paquetes; Julia también
compila métodos durante la ejecución.

La expansión r8 pasó el gate ARM64/Bionic, compiló 70 dependencias en serie por
debajo del límite de 2.5 GiB, descargó y cargó el conjunto desde un depot limpio
en modo cache-only, verificó checksums y empaquetó el bundle (`46785536446`). La
release se creó desde ese artefacto validado (`46789206641`). La batería completa
de r7 pasó **27/27 checks** en rootfs Bionic ARM64 (`46755101689`), y el usuario
confirmó previamente el first-run cache-only de FFTW/oneTBB en Termux físico.
La expansión r9 añadió 22 raíces y pasó en el run `46811238184`; el AVD Android
pasó la misma aceptación en `47108083434`. Todavía falta ejecutar la batería r9
completa en un teléfono físico y validar los otros 37 overrides y consumidores.

La aceptación ampliada ejercita BLAS, FFTW Float64/Float32 y varios tipos de
transformada, allocator de oneTBB, JSON, StaticArrays, StatsBase, Unitful,
DataFrames y Roots. La receta de Julia también usa librerías nativas Termux como
GMP/MPFR, zlib, libssh2, curl/OpenSSL/nghttp2 y 7zip; los smoke de bajo nivel
correspondientes están en `scripts/device-smoke.sh`.

El workflow `Expand Julia factory cache` reutiliza el runtime publicado: genera
los cachés en un runner ARM64 y verifica el primer `Pkg.add` en un depot limpio.
No recompila Julia ni LLVM. Un publicador ligero recupera el artefacto validado,
comprueba sus sumas y crea la pre-release.

El run [47108083434](https://github.com/Leonisaurov/julia-termux/actions/runs/47108083434)
pasó la batería ARM64/Bionic y, como última etapa, un AVD Android API 35 x86_64
con KVM. Termux x86_64 corrió nativamente en el AVD y PRoot/QEMU ejecutó el
Julia ARM64 publicado dentro del guest Bionic. La aceptación pasó con cachés
estrictas y depot vacío sin generar imágenes de paquetes. Esto prueba la ruta
en un emulador Android; la batería completa r9 aún no se ha ejecutado en un
teléfono físico.

| Pieza | Estado |
|---|---|
| Release estable `julia-latest` | Conservada sin cambios; smoke histórico 21/21 |
| Candidata bionic publicada | `julia-bionic-factory-preview-20261202-r9`; `.deb`, pacman, bundle, sidecar y checksums |
| Bibliotecas nativas | Artefactos FFTW y oneTBB Bionic descargados por Pkg con SHA256 fijado |
| Cachés precompiladas | Sidecar Julia 1.12.6/aarch64/generic; carga estricta desde depot limpio |
| Publicación r6 | Run `46598560261`, con cache hit y sin recompilar el runtime |
| Publicación r7 | Run `46739469834`: hit de caché, smoke y bundle pasaron |
| Smoke completo sobre assets r7 | Run `46755101689`: 27 pass / 0 fail en rootfs Bionic ARM64; se omite `threads` por RSS |
| Proyecto de aceptación FFTW/oneTBB/BLAS | Run `46758088722`: modo offline, cachés estrictas y depot limpio; pasó |
| Smoke de bibliotecas de fábrica | Run `47108083434`: 22 raíces, carga estricta en guest ARM64 Android y depot vacío |
| Arquitecturas Termux | La receta y cierre de dependencias cubren `aarch64`, `x86_64`, `i686` y `arm`; runtime probado/publicado sigue siendo solo `aarch64` |
| Termux físico | El usuario confirmó FFTW/oneTBB en pruebas previas; falta probar la batería completa r9 y otros 37 overrides |
| Otros overrides | 37 consumidores pendientes de validación |

El registro fechado, los run IDs y los límites de lo demostrado están en
`PROGRESS.md` y `PLAN-plataforma-bionic.md`.

## Cómo se construye

### 1. Gate local (obligatorio antes de cualquier run)

Un rebuild nativo completo tardó 66 min; el workflow entero 75 min. Con cache hit,
la corrida de publicación tardó 12 min. El gate estático local responde en segundos.

```bash
bash scripts/lint-workflows.sh    # YAML parseable + bash -n en cada run: + uses: locales
bash scripts/check-architecture-config.sh # triplets y SuiteSparse para los cuatro targets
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
nativas y las cachés de las stdlibs construidas en CI. La candidata r9 descarga
bajo demanda los artefactos nativos FFTW/oneTBB y las imágenes Julia
precompiladas del conjunto fijado; otras dependencias Julia que se añadan
después todavía pueden necesitar precompilarse.

## Descargar e instalar la candidata bionic

En el shell predeterminado de Termux (fish), descarga el `.deb` y sus checksums desde la
[pre-release r9](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261202-r9):

```fish
set BASE https://github.com/Leonisaurov/julia-termux/releases/download/julia-bionic-factory-preview-20261202-r9
curl -fL "$BASE/julia_1.12.6_aarch64.deb" -o julia_1.12.6_aarch64.deb
curl -fL "$BASE/SHA256SUMS.txt" -o SHA256SUMS.txt
grep '  julia_1.12.6_aarch64.deb$' SHA256SUMS.txt | sha256sum -c -
pkg update
pkg install libtbb 7zip libgit2 libopenblas suitesparse
apt install --reinstall ./julia_1.12.6_aarch64.deb
julia --version
julia -e 'using Base.BinaryPlatforms; println(Base.BinaryPlatforms.HostPlatform())'
```

Instala las dependencias de runtime de Termux antes del `.deb`; apt también
resolverá las dependencias declaradas. Si apt dice que dependencias como `7zip`,
`libgit2`, `libopenblas` o `suitesparse` no son instalables, revisa el mirror de
Termux: esos paquetes están en el repositorio `main` actual. Ejecuta
`termux-change-repo`,
selecciona un mirror de **Main repository**, y después `pkg update` y `pkg upgrade`.
Las repos `science` y `game` antiguos se fusionaron en `main`. Si ya ejecutaste
`dpkg -i` y dejó Julia sin configurar, vuelve a ejecutar `apt install` con el
archivo local después de reparar el repositorio. En Termux basado en pacman,
descarga el paquete y comprueba su hash antes de instalarlo:

```fish
curl -fL "$BASE/julia-1.12.6-0-aarch64.pkg.tar.xz" -o julia-1.12.6-0-aarch64.pkg.tar.xz
grep '  julia-1.12.6-0-aarch64.pkg.tar.xz$' SHA256SUMS.txt | sha256sum -c -
pacman -U --overwrite '*' ./julia-1.12.6-0-aarch64.pkg.tar.xz
```

### Probar `Pkg.add` sin precompilar en el teléfono

Este smoke crea un depot de usuario vacío. Pkg descarga los paquetes, los
artefactos nativos Bionic y el sidecar precompilado de la pre-release. Las flags
`--compiled-modules=strict --pkgimages=existing` impiden generar imágenes nuevas:
si falta una caché, el comando falla. Julia aún puede compilar métodos durante
la ejecución; la prueba evita precompilar los paquetes al instalarlos.

```fish
set WORK (mktemp -d "$PREFIX/tmp/julia-factory-smoke.XXXXXX")
mkdir -p "$WORK/depot" "$WORK/project"
env JULIA_DEPOT_PATH="$WORK/depot:$PREFIX/share/julia" \
    JULIA_PKG_PRECOMPILE_AUTO=1 JULIA_CPU_TARGET=generic \
    JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
    julia --startup-file=no --compiled-modules=strict --pkgimages=existing \
    --project="$WORK/project" -e '
using Pkg
@assert Base.BinaryPlatforms.HostPlatform().tags["libc"] == "bionic"
Pkg.add([
    Pkg.PackageSpec(name="FFTW", version=v"1.10.0"),
    Pkg.PackageSpec(name="oneTBB_jll", version=v"2023.1.0+0"),
    Pkg.PackageSpec(name="JLLWrappers", version=v"1.8.2"),
])
using FFTW, oneTBB_jll, LinearAlgebra
@assert [1.0 2.0; 3.0 4.0]^2 == [7.0 10.0; 15.0 22.0]
x = ComplexF64[1, 2, 3, 4]
@assert ifft(fft(x)) ≈ x
@assert oneTBB_jll.libtbb != C_NULL
@assert oneTBB_jll.libtbbmalloc != C_NULL
@assert oneTBB_jll.libtbbmalloc_proxy != C_NULL
depot = first(DEPOT_PATH)
has_ext(path, ext) = any(endswith(file, ext) for (_, _, files) in walkdir(path) for file in files)
for package in ("FFTW", "FFTW_jll", "oneTBB_jll")
    cache = joinpath(depot, "compiled", "v1.12", package)
    @assert has_ext(cache, ".ji") && has_ext(cache, ".so")
end
markers = joinpath(depot, "termux", "cache")
@assert any(endswith(file, ".installed") for file in readdir(markers))
println("Pkg.add + FFTW/oneTBB cache-only first-run: PASS")
'
rm -rf "$WORK"
```

Ese comando cubre el caso mínimo FFTW/oneTBB. Para probar el conjunto ampliado
que publica r9 —JSON, StaticArrays, StatsBase, Unitful, DataFrames y Roots,
además de FFTW/oneTBB— clona el repositorio y ejecuta:

```fish
bash smoke/factory-libraries/run.sh
```

El script usa un depot temporal vacío, fija versiones, limita Julia a un hilo y
1.5 GB de RSS por defecto, y carga con caché estricta. Si falta un sidecar, una
imagen o un artefacto Bionic, falla en lugar de precompilar los paquetes en el
teléfono.

Para una aceptación más completa, el proyecto
[`smoke/factory-libraries`](smoke/factory-libraries/) prueba FFTW en varias
precisiones y dimensiones, una operación BLAS y la API de asignación escalable
de oneTBB. Se ejecuta con cachés estrictas y verifica que no se escriban imágenes
compiladas nuevas en el depot temporal.

El usuario pasó el first-run cache-only mínimo de r7 en Android físico; el log
termina `FFTW + oneTBB cache-only first-run: PASS`. En CI, la batería completa
de r7 pasó con `bash scripts/device-smoke.sh <bundle> --network --runtests`
(`46755101689`): **27 pass / 0 fail** sobre rootfs Bionic ARM64. La aceptación
ampliada r8 pasó en `46785536446`: cargó 70 dependencias cacheadas desde un depot
limpio con carga estricta y sin crear cachés durante el smoke. La aceptación r9
con 22 raíces pasó en `46811238184` y en el AVD de `47108083434`. CI limita Julia
a un job/hilo y 2.5 GB de RSS; se omite el tag de estrés `threads` por su consumo.
Falta la batería completa r9 en un teléfono y validar los otros 37 overrides y
consumidores.

## Cómo instalar la release estable actual

`julia-latest` sigue disponible sin cambios:

```bash
sha256sum -c SHA256SUMS.txt
apt install ./julia_*_aarch64.deb    # Termux basado en apt (resuelve dependencias)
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
- Los paquetes y cachés publicados actualmente son **aarch64**. El gate
  `bash scripts/check-architecture-config.sh` y el workflow
  `preflight-termux-architectures.yml` revisan configuración y dependencias para
  las cuatro arquitecturas de Termux; no sustituyen build ni pruebas de runtime.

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
