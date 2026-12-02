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
[`julia-bionic-factory-preview-20261201-r7`](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261201-r7).
Combina descargas de los artefactos nativos FFTW y oneTBB para Bionic con un
sidecar de imágenes Julia `.ji`/`.so` precompiladas para FFTW, oneTBB y sus
dependencias. La primera vez que añadas FFTW/oneTBB con `Pkg.add`, Pkg descargará
ambos componentes con checksums fijados; la caché estricta hace que falle si falta una
imagen en vez de compilarla en el teléfono. Paquetes fuera de este conjunto aún
pueden requerir precompilación, y Julia compila métodos durante la ejecución.

El run de publicación r7 (`46739469834`) reutilizó la caché del runtime y omitió
el build de Julia. El gate ARM, `Pkg.add` en un depot limpio con imágenes
estrictas, la FFT y oneTBB, el empaquetado y la publicación pasaron. La
aceptación completa de r7 pasó **27/27 checks** en un rootfs Bionic ARM64 de
GitHub Actions (`46755101689`), incluida la descarga cache-only de FFTW/oneTBB,
el `Pkg.add` de ejemplo, FFT y los tests Julia seleccionados. El usuario confirmó
también el first-run cache-only en Termux físico. Esa corrida CI no emula el
kernel Android: falta ejecutar la batería completa en el teléfono y validar los
otros 37 overrides y consumidores.

El proyecto de aceptación de las bibliotecas de fábrica también pasó en CI
(`46758088722`): FFTW Float64/Float32, transformadas reales y 2D, plan reusable,
BLAS y allocator escalable de oneTBB, en modo offline y con imágenes compiladas
estrictas. No generó imágenes `.ji` ni `.so` en el depot limpio.

La rama de trabajo prepara la siguiente candidata (r8), todavía sin publicar:
amplía ese proyecto y el sidecar con JSON, StaticArrays, StatsBase, Unitful,
DataFrames y Roots. Añade operaciones reales de esas bibliotecas a la aceptación,
y smoke de GMP/MPFR, zlib, libssh2, curl/OpenSSL/nghttp2 y 7zip, que son parte de
las dependencias Termux declaradas por Julia. Las pruebas estrictas de caché y el
build ARM64 de CI deben pasar antes de considerar r8 instalable.

El workflow manual `Expand Julia factory cache` reutiliza el `.deb` r7 publicado:
ejecuta el gate de receta, genera los cachés de Pkg y paquetes de usuario en el
runner ARM64, y verifica el primer `Pkg.add` desde un depot limpio. No recompila
Julia ni LLVM. Sólo publica r8 si se dispara con `publish=true` y la aceptación
estricta queda verde.

Un AVD x86_64 no sustituye esa prueba: sólo puede ejecutar código ARM cuando la
imagen trae traducción compatible, y no representa el proceso nativo ARM64 de
Termux. Un AVD ARM64 acelerado necesita host ARM64 y KVM; la máquina cloud actual
no expone `/dev/kvm`. Por eso CI conserva el rootfs Bionic sobre CPU ARM64 nativa;
prueba los ejecutables y bibliotecas, pero no el kernel Android. Referencias:
[aceleración del emulador Android](https://developer.android.com/studio/run/emulator-acceleration)
y [notas del emulador](https://developer.android.com/studio/releases/emulator).

| Pieza | Estado |
|---|---|
| Release estable `julia-latest` | Conservada sin cambios; smoke histórico 21/21 |
| Candidata bionic publicada | `julia-bionic-factory-preview-20261201-r7`; `.deb`, pacman, bundle, sidecar y checksums |
| Bibliotecas nativas | Artefactos FFTW y oneTBB Bionic descargados por Pkg con SHA256 fijado |
| Cachés precompiladas | Sidecar Julia 1.12.6/aarch64/generic; carga estricta desde depot limpio |
| Publicación r6 | Run `46598560261`, con cache hit y sin recompilar el runtime |
| Publicación r7 | Run `46739469834`: hit de caché, smoke y bundle pasaron |
| Smoke completo sobre assets r7 | Run `46755101689`: 27 pass / 0 fail en rootfs Bionic ARM64; se omite `threads` por RSS |
| Proyecto de aceptación FFTW/oneTBB/BLAS | Run `46758088722`: modo offline, cachés estrictas y depot limpio; pasó |
| Siguiente base de bibliotecas | r8 en el árbol de trabajo; pendiente del gate de receta en ARM64, build de cachés y smoke cache-only |
| Termux físico | r7 first-run cache-only pasó; falta la batería completa en Android y 37 overrides |
| Otros overrides | 37 consumidores pendientes de validación |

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
nativas y las cachés de las stdlibs construidas en CI. r7 descarga los artefactos
nativos FFTW/oneTBB y las imágenes Julia precompiladas del conjunto fijado; otras
dependencias Julia que se añadan después todavía pueden necesitar precompilarse.

## Descargar e instalar la candidata bionic

En el shell predeterminado de Termux (fish), descarga el `.deb` y sus checksums desde la
[pre-release r7](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261201-r7):

```fish
set BASE https://github.com/Leonisaurov/julia-termux/releases/download/julia-bionic-factory-preview-20261201-r7
curl -fL "$BASE/julia_1.12.6_aarch64.deb" -o julia_1.12.6_aarch64.deb
curl -fL "$BASE/SHA256SUMS.txt" -o SHA256SUMS.txt
grep '  julia_1.12.6_aarch64.deb$' SHA256SUMS.txt | sha256sum -c -
pkg update
apt install --reinstall ./julia_1.12.6_aarch64.deb
julia --version
julia -e 'using Base.BinaryPlatforms; println(Base.BinaryPlatforms.HostPlatform())'
```

Usa `apt install` para que apt instale las dependencias declaradas. r7 ya no
requiere el paquete Termux `libtbb`: Pkg descarga el artefacto Bionic fijado
cuando se instala `oneTBB_jll`. Si apt dice que dependencias como `7zip`,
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

Ese comando cubre el conjunto pequeño que publica r7. Para probar el conjunto
ampliado que prepara r8 —JSON, StaticArrays, StatsBase, Unitful, DataFrames y
Roots además de FFTW/oneTBB— clona esta rama y, una vez publicada la candidata
r8, ejecuta:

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

CI y el usuario pasaron el first-run cache-only de r7; el log físico termina
`FFTW + oneTBB cache-only first-run: PASS`. La batería completa también pasó en
GitHub Actions con `bash scripts/device-smoke.sh <bundle> --network --runtests`
(`46755101689`): **27 pass / 0 fail** sobre un rootfs Bionic ARM64. Limita Julia
a un job; CI fija 2.5 GB de RSS máximo. Se omite el tag de estrés `threads` por
su RSS alto. El rootfs valida Bionic y ARM64, pero no reproduce el kernel del
teléfono. El proyecto `smoke/factory-libraries/acceptance.jl` también pasó en CI
(`46758088722`), con FFTW Float32/Float64, real/2D y plan reutilizable, BLAS,
allocator oneTBB y cero imágenes compiladas nuevas en el depot vacío. El smoke
completo de r7 en Android físico y los otros 37 overrides siguen pendientes.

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
