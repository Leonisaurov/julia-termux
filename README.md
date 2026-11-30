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

## Estado actual (2026-11-30)

La versión publicada `julia-latest` ya produce los tres artefactos y pasó el
smoke en Termux (**21 comprobaciones, 0 fallos**). Esa release todavía reporta
`HostPlatform().tags["libc"] == "glibc"`; los paquetes Julia puros funcionan,
pero un JLL con binarios glibc no se puede cargar en Android.

El soporte para reportar la plataforma real `bionic` se construyó en CI
(`38168561427`), pero no se publicó porque el resolver `Artifacts` aún no podía
elegir una entrada para ese host. Este árbol añade el fallback restringido a
entradas glibc con override explícito y una sonda local/CI para comprobarlo.
La sonda pasa **4/4** con Julia x86_64 y con Julia ARM64 sobre un rootfs bionic
en QEMU. El paquete publicado también pasó en QEMU arranque, BLAS, SuiteSparse
y LibGit2; falta reconstruir con el parche y validar los JLLs en un teléfono.

| Pieza | Estado |
|---|---|
| Release `julia-latest` y smoke de Termux | Publicados; 21/21 comprobaciones pasan |
| Plataforma bionic en `Base.BinaryPlatforms` | Build CI verde; aún no publicado |
| Fallback de `Artifacts` para bionic | Parche local; sonda 4/4 en x86_64 y QEMU ARM64/bionic |
| Rebuild de Julia con el fallback | Pendiente de CI |
| Verificación bionic de JLLs en el dispositivo | Pendiente |

El registro fechado, los run IDs y los límites de lo demostrado están en
`PROGRESS.md` y `PLAN-plataforma-bionic.md`.

## Cómo se construye

### 1. Gate local (obligatorio antes de cualquier run)

Un run de CI cuesta ~49-55 min; el gate responde en segundos.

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

### 4. Por qué nunca se compila Julia en el teléfono

El build pesa ~50 min de runner y con 11 GB de RAM del dispositivo no alcanza.
El teléfono **solo baixa, instala y prueba**.

## Cómo instalar la release actual

La release actual se puede instalar así. Aún no incluye el soporte de JLL para
`HostPlatform() == bionic` descrito arriba.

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

Ambos se corren **en Termux, nunca en CI**: CI construye, el dispositivo prueba.
`scripts/device-smoke.sh` instala el paquete, comprueba checksums y ejecuta
`--version`, `hello`, `dlpath` de los sonames versionados, BLAS/LinearAlgebra,
SparseArrays/SuiteSparse/ARPACK, LibGit2, `Pkg.status()`, PCRE2 JIT, threads,
codegen LLVM y, con `--runtests`, partes de la batería propia de Julia
(`Base.runtests`) vía `tcr`. Su salida `SMOKE: PASS` es la definición de hecho:
"compila" no es "funciona".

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
  ~45-52 min de reconstrucción.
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
