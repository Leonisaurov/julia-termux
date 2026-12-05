# AGENTS.md — guía operativa para agentes

> Lee esto antes de tocar nada. Para el estado con evidencia (qué falló, qué
> corre, qué queda por demostrar), lee `PROGRESS.md`: es la fuente fechada y la
> única que dice dónde está realmente el build. Este archivo solo fija las
> reglas; `ARCHITECTURE.md` explica el por qué del sistema de build y sus gates.

## Habilidades locales del repositorio

Para tareas de ampliación del stack, compatibilidad Bionic o cachés
precompiladas, lee primero [`.agents/AGENTS.md`](.agents/AGENTS.md) y la skill
específica bajo [`.agents/skills/`](.agents/skills/). Esas guías documentan los
pasos para agregar paquetes, aportar artefactos nativos y validar/publicar un
sidecar.

## La arquitectura vigente (no la vuelvas a buscar en otro lado)

El build estable corre **on-device en modo nativo de termux-packages** sobre un
runner `ubuntu-24.04-arm`, orquestado por `.github/workflows/build-package.yml`.
La expansión experimental por ABI usa `.github/workflows/build-multiarch-packages.yml`
y el mismo prefijo materializado por `.github/actions/termux-builder/action.yml`.

El pipeline que publica y valida el paquete sigue limitado a **aarch64**. La
receta mapea además `x86_64`, `i686` y `arm` (ARMv7), y
`preflight-termux-architectures.yml` resuelve sus dependencias; ese preflight no
demuestra que Julia compile o funcione en esas arquitecturas. No cambies el
estado de soporte ni publiques esos binarios sin build y smoke nativos/QEMU por
arquitectura.

- `build-package.sh` activa su rama on-device porque el action crea
  `/system/bin/app_process` (`action.yml:51-52`). El compilador del paquete y
  LLVM siguen siendo el clang/LLVM de Termux para el ABI Bionic de destino.
- Los jobs experimentales `x86_64` e `i686` ejecutan herramientas Bionic en un
  runner Ubuntu x86_64. Las pruebas mostraron que Perl y `flisp` Bionic se caen
  allí antes de generar Julia. Solo esos generadores usan Perl y `flisp`
  nativos del host; el job selecciona `USE_CROSS_FLISP` para el generador,
  verifica que produzca `julia_flisp.boot` antes de compilar LLVM y no instala
  esos ejecutables en el paquete. Esto no cambia el compilador ni la ABI del
  runtime de destino.
- No reutilices el builder Docker/cross-LLVM de x86_64 que terminaba en
  `llvm-min-tblgen: Exec format error`. Sus ficheros (`scripts/Dockerfile`,
  `scripts/run-docker.sh`, `scripts/build-deps-docker.sh`,
  `scripts/build-local.sh`, `scripts/setup-ccache-docker.sh`,
  `scripts/patch-fuse-overlayfs.sh`) se **borraron el 2026-10-09**.
- `packages/llvm-julia` **no es la ruta**: es solo la contingencia cacheada si el
  LLVM bundled resultara no cacheable (PROGRESS "Pendientes" §4). Hoy la receta
  compila LLVM desde `deps/llvm.mk`.

## Termux/Android aarch64 (sin root, sin systemd, sin FHS)

- `PREFIX=/data/data/com.termux/files/usr`, `TMPDIR=$PREFIX/tmp`. **Nunca**
  `/tmp`, `/usr/bin`, `/etc`. Shebangs absolutos; `/usr/bin/env` no existe.
- El shell interactivo del usuario es **fish**: `VAR=val cmd` no es válido y
  `VAR=val tmux …` mata la sesión; envuelve en `sh -c '…'`.
- En el runner, `libtermux-exec` reescribe `/usr`, `/bin`, `/etc`, `/lib`, `/var`
  en `execve`/`open` (`action.yml` "Publish the prefix environment"). Las
  herramientas del host solo se invocan desde una ruta **no aliasada**
  (`~/.termux-builder-hostbin`, `action.yml:208`) y con `unset LD_PRELOAD`
  (`action.yml:241`): un `LD_PRELOAD` bionic dentro de una herramienta glibc la
  mata (`invalid ELF header`). El script que arranca el build usa el shebang del
  prefijo: `#!/data/data/com.termux/files/usr/bin/bash`
  (`build-package.yml:224`).

## Presupuesto de la sesión (la regla cara)

- **Ningún run de CI sin pasar antes el gate estático local.** Un run cuesta
  hasta 75 min sin caché (66 min de build medidos) o 12 min con el artefacto
  cacheado; el gate responde en segundos.
- **Un run = una hipótesis.** Declara la hipótesis en el commit y no mezcles
  cambios.
- Ante un fallo: **diagnóstico completo antes de tocar código.** No recompiles a
  ciegas.
- El teléfono no compila Julia/LLVM desde fuentes: solo descarga e instala el
  runtime ya compilado. Pkg puede precompilar paquetes Julia descargados durante
  su primer uso. La candidata r9 incluye cachés precompiladas de Pkg y del set
  FFTW/oneTBB/JSON/StaticArrays/StatsBase/Unitful/DataFrames/Roots; no contiene
  cachés para todo el ecosistema Julia. El último
  rebuild del runner tardó 66 min (75 min el workflow); el hit de caché tardó
  12 min. Un teléfono de 11 GB no alcanza para compilar Julia.

### Gate local obligatorio

```bash
bash scripts/lint-workflows.sh   # YAML parseable + bash -n en cada run: + uses: locales
bash scripts/check-architecture-config.sh # triplets y SuiteSparse para las cuatro arquitecturas
bash scripts/rehearse-recipe.sh  # el gate completo; replay de parches y configure + sondas
```

`rehearse-recipe.sh` es el que importa: reimprime el stage de parches y el
`configure` contra el tarball real, y deriva y verifica los sonames y el triplet
**preguntándole a `make` y al propio fuente**, no a una lista a mano. Su salida
`GATE: PASS` / `GATE: FAIL` es el semáforo; `exit 5` en FAIL. Cada gate existe
por un fallo medido (ver `ARCHITECTURE.md` "Gates" y el "Cadena de modos de
fallo" de `PROGRESS.md`).

## Concurrency y caché (léelas antes de empujar)

- `concurrency.group = ${{ github.workflow }}-${{ github.ref }}` con
  `cancel-in-progress: true` (`build-package.yml:35-37`). **Empujar con un run en
  curso lo cancela.** No canceles "para limpiar la cola": mata el run que estás
  validando.
- La clave de caché del artefacto es
  `julia-deb-v2-aarch64-<hashFiles('packages/julia/**')>-<tp_sha>-<repo_stamp>`
  (`build-package.yml:182,336`). Tocar la receta o cualquier `*.patch` suele
  pagar un rebuild completo (66 min medidos); solo usa un restore-key de un
  artefacto anterior cuando la configuración binaria es demostrablemente
  idéntica y los gates posteriores vuelven a validar el payload. Mientras un
  run esté midiendo una hipótesis, no modifiques `packages/**`.

## Publicación y salida

- La salida esperada es **triple**: `.deb` y `.pkg.tar.xz` (el usuario gestiona
  Termux con pacman; ver `repo.json`) más un bundle `.tar.gz` + `SHA256SUMS.txt`.
- **Publicar es explícito**: solo `workflow_dispatch` con input `publish=true`
  (`build-package.yml:444`). **Un build verde no publica nada ni mueve el puntero
  `julia-latest`.**
- Inspección de un run: `gh run view <id> --json status,conclusion` es la fuente
  de verdad; `gh run watch` devolvió 0 en runs fallidos (PROGRESS "Notas").
- La aceptación está en `scripts/device-smoke.sh`. CI la corre en un rootfs
  Bionic ARM64; la prueba final de compatibilidad con Android requiere correrla
  también en el dispositivo. "Compila" no es "funciona".

## Reglas del árbol de paquetes

- `packages/<pkg>/build.sh` es la receta declarativa (API de termux-packages:
  `termux_step_pre_configure`, `termux_step_configure`, `termux_step_make`,
  `termux_step_make_install`, `termux_step_post_make_install`,
  `termux_step_pre_massage`). No tiene vocabulario de cross.
- Los parches viven como ficheros `packages/julia/*.patch` (28) y contenido de
  deps en `packages/julia/patches/deps/*.patch` (2); `termux_step_patch_package`
  los aplica antes de configure. La receta los revalida en cada gate contra el
  tarball real.
- **Un gate nunca mantiene su propia copia de lo que el build hace.** Si necesita
  una lista (sonames que `base/Makefile` pedirá, el triplet que se empotra, los
  nombres versionados que el fuente dlopen'ea, **el directorio que el loader
  busca** para esos nombres), la **deriva** con `make`/`grep` sobre el árbol
  parcheado: `scripts/symlinked-libraries.sh`,
  `scripts/embedded-triplet.sh`, `packages/julia/soname-aliases.sh`,
  `scripts/runtime-library-dir.sh`. Una lista a
  mano ya costó un run de 44 min mirando `libopenblas.so` mientras el build moría
  por `libblas.so` (run 37823556050), y un directorio escrito a mano otro de 54 min
  con los 8 alias creados en un sitio que `libjulia-internal.so` no lee (run
  37862103015).
- **Un parche arregla la capa que produce el valor, no la que lo consume.** El
  `base-binaryplatforms.jl.patch` viejo reescribía el mensaje de error de
  `contrib/normalize_triplet.py` una capa demasiado abajo; hoy lo canoniza
  `packages/julia/contrib-normalize_triplet.py.patch` y
  `scripts/embedded-triplet.sh` lo verifica por round-trip.
- Cada `sed` en un script va protegido (`|| echo "Warning: …" >&2` o
  `2>/dev/null || true`); un `sed -i` pelado bajo `set -e` aborta sin huella.

## Commits

`<type>(<scope>): <summary>` — tipos: `fix|feat|docs|refactor|chore|ci|test|vendor`.
Ejemplos reales del repo: `fix(julia): link the versioned sonames before make
starts`, `test(gate): demand an answer for every versioned soname the source
dlopens`.

## Estado actual

`PROGRESS.md` es la fuente fechada para releases, commits, run IDs y pruebas. La
pre-release de fábrica más reciente es r9; registra una nueva expansión sólo
después de completar CI y publicar sus assets. CI valida ELF Bionic ARM64 en
rootfs con kernel Linux, no en un teléfono Android. La aceptación física y los
overrides aún no validados deben permanecer como pendientes hasta tener evidencia.

## Dónde mirar

| Quiero saber… | Archivo |
|---|---|
| qué falló, en qué minuto, qué gate lo cerró, qué queda | `PROGRESS.md` |
| por qué el build es así y qué hace cada gate | `ARCHITECTURE.md` |
| la receta y sus flags reales | `packages/julia/build.sh` |
| el DAG real (lint → build → bundle → publish) | `.github/workflows/build-package.yml` |
| cómo se materializa el prefijo en el runner | `.github/actions/termux-builder/action.yml` |
| el gate local completo | `scripts/rehearse-recipe.sh` |
| derivación de sonames / triplet / alias versionados / directorio buscado por el loader / guardas de `dlopen` | `scripts/symlinked-libraries.sh`, `scripts/embedded-triplet.sh`, `packages/julia/soname-aliases.sh`, `scripts/unguarded-dlopen.sh`, `scripts/runtime-library-dir.sh` |

## El prefijo del runner no tiene el `libm.so` del teléfono

`libjulia.so` pide `$PREFIX/lib/julia/libm.so`.  En un teléfono eso lo responde
`$PREFIX/lib/libm.so -> /system/lib64/libm.so` (symlink del **bootstrap**, ningún `.deb` lo
posee) y un prefijo armado solo con `.deb` —el del runner— no tiene ninguno de los dos.
Cualquier paso, de la receta o del workflow, que **ejecute la julia instalada** tiene que
darle ese nombre y quitarlo después, para no cambiar el payload.  Los pasos que lo hacen:
`termux_step_post_make_install` (chequeo del parche de `Pkg`) y el paso `juliac compiles
with --trim=safe` del workflow.  Costó el run `38130225817`: 58 min de build que murieron en
el chequeo, con el parche ya aplicado.

## El lint del CI corre shellcheck; el gate local no

`build-package.yml` corre `shellcheck -S error scripts/*.sh packages/*/*.sh` y **falla** con eso,
pero `scripts/rehearse-recipe.sh` no lo invoca (shellcheck no está instalado en el teléfono), así
que hay una clase de error que pasa local y muere en CI a los 2 minutos.  Caso medido: escribir
`BUILD_TRIPLET_OVERRIDE := BB_TRIPLET_LIBGFORTRAN_CXXABI=…` en `packages/julia/build.sh` — una
asignación con sintaxis **de Makefile** dentro de un script de shell — da
*"This is interpreted as a command name containing '='. Bad assignment"* (run 38167513434).
Antes de empujar algo que toque un `build.sh`, correr `shellcheck -S error` si está disponible, o
mirar que ninguna línea nueva use `X := Y` (y que los backticks en comentarios no abran nada).

## En la receta, `X := Y` es contenido de `Make.user`, no shell

Las líneas `ALGO := valor` de `packages/julia/build.sh` viven dentro del heredoc
`cat > Make.user <<-EOF` de `termux_step_configure`, así que son **Makefile**.  Una variable de
shell para pasarle a `make` en la línea de comandos tiene que estar en el **nivel superior** del
script (antes de las funciones), o no existe cuando `termux_step_make` la usa: con `set -u` eso
aborta el build.  Verificado con `grep -n` que la definición quede por encima de
`cat > Make.user`, no con un chequeo contra el `EOF` (el heredoc *empieza* antes, y comparar
contra el `EOF` da un falso OK).
