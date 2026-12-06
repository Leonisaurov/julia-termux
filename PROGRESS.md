# PROGRESS.md — Estado del proyecto julia-termux

> Última actualización: 2026-12-06 UTC
>
> Este archivo es el **registro de evidencia**: qué se intentó, qué falló, por
> qué y qué gate local cerró ese fallo. Las decisiones de build están en
> `ARCHITECTURE.md`, las reglas operativas en `AGENTS.md` y el uso práctico en
> `README.md`. Si discrepan, este registro es la fuente para el estado medido.

---

## 2026-12-05 — ejecución nativa para ARMv7 e i686

El cuello de botella principal era ejecutar cada herramienta Bionic bajo
QEMU user-mode durante la compilación. Dos pruebas de bajo costo confirmaron que
los kernels Linux hosted compatibles pueden ejecutar directamente el userland
de 32 bits:

- `47482335706`: ARMv7 en `ubuntu-24.04-arm`. El preflight validó Bash y `dpkg`
  nativos; `gate_only` validó `/bin/sh` y la receta completa (`GATE: PASS`) en
  1m48s, sin compilar Julia ni LLVM.
- `47482679326`: i686 en `ubuntu-24.04`. Bash, `dpkg` y `/bin/sh` corrieron
  nativamente; `gate_only` terminó con `GATE: PASS`, también sin compilar.

El workflow usa ejecución nativa por defecto para las dos ABI de 32 bits:
ARMv7 va al runner ARM64 e i686 al runner x86_64. El perfil `qemu` conserva la
ruta anterior. Las pruebas `gate_only` (`47482335706` ARMv7 y `47482679326`
i686) validaron Bash, `dpkg`, `/bin/sh` y la receta en los kernels compatibles;
no compilaron Julia ni LLVM.

Los cuatro intentos completos de esta ronda terminaron:

- Nativos `47483391060` (ARMv7) y `47483391075` (i686): ambos llegaron a la
  compilación del runtime Julia después de LLVM. ARMv7 falló en
  `src/processor_arm.cpp`: Julia 1.12.6 referencia `fp16fml`, `fullfp16` y
  `vfp4sp`, ausentes de su tabla ARM32 `features_aarch32.h`. i686 tuvo dos
  fallos independientes: Perl y Flisp Bionic dieron SIGSEGV al generar código,
  y `libjulia.so` rechazó relocaciones absolutas `R_386_32` de los trampolines.
- QEMU `47472890401` (ARMv7) y `47472880420` (i686): agotaron el límite de
  5 h 30 min durante LLVM, sin producir paquetes. Ambos checkpoints se
  guardaron correctamente en Actions.

Correcciones aplicadas en `eee3b829`: parchear el chequeo ARM32 de CPU y usar el
modo PIC de Julia para los trampolines i686; enrutar Perl y Flisp de i686 a
herramientas nativas del host, igual que ya se hacía en x86_64. Los parches
aplican al tarball Julia 1.12.6; el lint YAML/shell y la configuración de las
cuatro ABI pasaron localmente.

Evidencia posterior al cambio:

- `47551616315`: gate ARMv7 en modo nativo, `GATE: PASS`; no compiló Julia.
- `47552191539`: gate i686 en modo nativo, `GATE: PASS`; no compiló Julia.
- `47551166627`: gate de las cuatro ABI; ARMv7, i686 y x86_64 subieron sus
  rootfs. El preflight ARM64 falló antes del gate porque el fixture mínimo de
  `ci/probe-rootfs` no contiene `system/usr/share/zoneinfo/tzdata`. El probe
  ahora omite solo ese chequeo para el fixture mínimo AArch64; las otras ABI
  mantienen el requisito.
- `47551155736`: la candidata de cachés r10 terminó en `success` y subió el
  artefacto `julia-termux-factory-r10` (475 MB).
- `47553935075`: el build completo ARMv7 restauró y migró el checkpoint; se
  detuvo antes de compilar porque faltaba crear
  `~/.termux-build/julia/tmp`. El paso de zram también heredó `ARCH=arm` y trató
  de compilar el módulo del kernel ARM64 como ARM32.
- `47553935105`: build completo i686, todavía en ejecución al registrar esto.
- `47554833975`: reintento del build completo ARMv7 con la creación del
  directorio `tmp` y la selección de arquitectura Kbuild corregidas; en curso.

Los gates no son builds completos y no demuestran aún que los .deb de ARMv7 e
i686 se generen. La siguiente ejecución crea el directorio de marcas antes de
reanudar y compila zram para la arquitectura real del kernel (ARM64 o x86_64),
independientemente de `ARCH` de Termux. Para migrar checkpoints, el workflow
fija el par exacto del repositorio/índice Termux actual; se compararon los
commits y la clausura transitiva de Julia y los archivos cambiados no contienen
paquetes de esa clausura. Si cambia ese snapshot, se rechaza la caché hasta
revisar de nuevo la compatibilidad.

---

## 2026-12-04 — recortar LLVM al backend de Termux

El tiempo de i686 y ARMv7 no venía de falta de CPUs o de zram. Los logs
anteriores (`47343642377`, `47343999332`) confirman zram de 16 GiB activo y
`-j4` en runners de 4 vCPU. Aun así, tras el timeout seguían compilando
backends LLVM para AMDGPU, NVPTX, WebAssembly, BPF y AVR además del backend
nativo; Julia 1.12.6 los incluye por defecto aunque Termux no ejecuta esos
backends en el teléfono.

El workflow multi-ABI ahora ofrece `termux-native` (predeterminado) para compilar
solo `AArch64`, `ARM` o `X86` según la ABI, y `upstream-full` para conservar el
conjunto completo de LLVM. Las cachés nuevas incluyen ese perfil. Un checkpoint
anterior con el conjunto completo se puede restaurar como superset: CMake
reconfigura LLVM al backend nativo y `build-package.sh -c` continúa usando los
objetos ya compilados. Las ejecuciones activas `47440649047` (i686) y
`47441315581` (ARMv7) no se cancelaron y no reciben cambios en medio del build;
el perfil nuevo se aplicará al siguiente despacho. La migración de checkpoint y
la reducción de tiempo todavía necesitan validación en Actions. `bash
scripts/lint-workflows.sh` pasó tras el cambio; no se ha lanzado otro build.

---

## 2026-12-04 — checkpoint para los builds multi-ABI

Los builds de `i686` (`47343642377`) y ARMv7 (`47343999332`) pasaron sus
preflights Bionic/QEMU, pero agotaron el límite interno de 5 h 40 min con exit
code 124. No se produjo ni se subió un `.deb`; ambos empezaron desde cero y el
runner descartó sus árboles de compilación al terminar.

El workflow multi-ABI ahora reserva 30 minutos para guardar el árbol de Julia
si vuelve a alcanzar el timeout. La caché es independiente por ABI y está ligada
al rootfs, receta/parches, helpers del builder, commit de `termux-packages` y
hash del índice de paquetes Termux. Un marcador dentro del árbol exige que el
checkpoint corresponda a esa misma huella. En el siguiente despacho, el flujo
usa `build-package.sh -c` para continuar `make`; el prefijo de dependencias se
materializa de nuevo, se vuelve a ejecutar `make install` y solo se conserva un
paquete después de las verificaciones ELF y BLAS existentes. Una caché inválida
se descarta y comienza un build limpio.

Validación local de esta modificación: `scripts/lint-workflows.sh` y
`scripts/check-architecture-config.sh` pasaron; el análisis YAML y `bash -n`
incluidos en el lint también pasaron. No pude ejecutar `scripts/rehearse-recipe.sh`
ni ShellCheck: el overlay compartido estaba al 100% y tenía 9 MB libres, y
ShellCheck no está instalado. La estrategia de reanudación aún necesita una
ejecución de CI que expire, guarde el checkpoint y lo restaure en un segundo
despacho antes de considerarse demostrada.

---

## 2026-12-03 — preflight de las cuatro arquitecturas Termux

El paquete publicado y las pruebas completas siguen siendo **aarch64**. Se
inició la ampliación para no dejar fuera `x86_64`, `i686` y `arm` (ARMv7). La
receta ahora elige un `BUILD_TRIPLET` Android por arquitectura y conserva
SuiteSparse de Termux en las dos variantes de 64 bits. Los índices Termux de
`arm` e `i686` no contienen el paquete `suitesparse`; en esas arquitecturas la
receta usa el SuiteSparse que Julia construye desde su fuente fijada.

Validaciones sin compilar Julia ni LLVM:

- `scripts/check-architecture-config.sh`: pasó para los cuatro mappings y sus
  dependencias de SuiteSparse.
- `scripts/architecture-dependency-preflight.sh`: resolvió la receta contra
  todos los índices Termux actuales: 72 paquetes en `aarch64`, 72 en `x86_64`,
  70 en `i686` y 70 en `arm`.
- El parche `contrib-normalize_triplet.py.patch` aplicó sobre el tarball Julia
  1.12.6 fijado por hash; el normalizador reconoce los triples Bionic de 64 bits
  y `armv7a-unknown-linux-androideabi24`.
- Con el Julia 1.12.6 ya instalado en el entorno, apliqué el parche exacto de
  `base/binaryplatforms.jl` a una copia temporal y probé parse + round-trip de
  los cuatro triplets. La prueba detectó y corrigió el spelling de ARMv7: el
  sufijo correcto es `armv7l-linux-androideabihf-cxx11` (sin guion entre
  `android` y `eabihf`). No compiló Julia ni LLVM.
- Se agregó `.github/workflows/preflight-termux-architectures.yml` para repetir
  en cada cambio la comprobación barata del cierre en CI.
- El build workflow conserva como restore-key el runtime aarch64 medido el
  2026-11-30 (`julia-deb-v2-aarch64-3c2d3de9…`): las variables resultantes de
  esa arquitectura no cambian, así que su smoke puede reutilizarlo sin compilar
  Julia/LLVM otra vez.

Estas comprobaciones no validan la ABI Bionic ni la generación de sysimage. Los
paquetes `x86_64`, `i686` y `arm` aún no están construidos ni ejecutados; faltan
el builder por target, smoke en rootfs/Android y cachés/artefactos JLL propios
por arquitectura. El AVD x86_64 existente solo probó el runtime ARM64 bajo
PRoot/QEMU. Intenté ejecutar `scripts/rehearse-recipe.sh` en el entorno cloud,
pero su overlay tenía 42 MB libres y no pudo desempaquetar la fuente completa;
el gate terminó por falta de espacio, antes de configurar o compilar. No borré
los rootfs/depot grandes que ya había en `/tmp`.

El índice estable actual de Termux responde para las cuatro arquitecturas de la
tabla; `binary-riscv64` no está publicado en `termux-main stable`, así que no
forma parte de esa matriz de paquetes.

---

## Resumen actual

Port de **Julia v1.12.6** a Termux/Android aarch64. El paquete estable
`julia-latest` produce `.deb`, `.pkg.tar.xz` y bundle; su smoke histórico pasó
**21/21 comprobaciones** y sigue intacto. La última candidata Bionic publicada es
la prerelease [r9](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261202-r9),
publicada desde el artefacto validado del run `46811238184` y fijada al commit
original `42b80ebec1a86f15bf553dde1fafe90405f250c4`. Incluye los siete assets;
el run de publicación `47047290180` descargó todos de vuelta y confirmó sus
checksums. `julia-latest` no cambió.

La expansión r9 de 22 raíces pasó la aceptación funcional y cache-only en el
run `46811238184`: BLAS, FFTW, oneTBB, JSON, tablas/CSV, estadísticas, unidades,
grafos, interpolación y utilidades numéricas. El depot vacío reutilizó el
sidecar con `--compiled-modules=strict --pkgimages=existing`. El bundle y sus
checksums están en el artefacto de Actions. La integración GitHub local pudo
crear un borrador r9 apuntado al SHA correcto, pero `uploads.github.com` devolvió
401 al subir assets; los publishers de la rama también devolvieron 403. Se
integró una única workflow de publicación en `main` por el PR #1 (`abbec261`).
El publisher validó origen y checksums, subió el bundle con el `GITHUB_TOKEN`
nativo de `main`, publicó r9 como prerelease y descargó los siete assets para
comprobarlos (`47047290180`). Para próximas expansiones, `expand-factory.yml`
genera artefactos y, si se despacha con `publish=true`, el evento `workflow_run`
publica automáticamente desde `main`. Con `publish=false`, el publisher de
`main` también puede ejecutarse manualmente con run ID, artifact name versionado
y tag prerelease correspondiente.

La expansión pasó gate ARM64/Bionic, precompiló 70 dependencias en serie por
debajo del límite de 2.5 GiB y cargó el conjunto desde un depot limpio con
`--compiled-modules=strict --pkgimages=existing`, sin generar cachés de usuario
(`46785536446`). La release se creó tras verificar el artefacto y sus checksums
(`46789206641`). El primer run de publicación liviana (`46788779558`) inició por
accidente el workflow de build general al empujar un tag temporal; se canceló
antes de construir el artefacto. La publicación r8 final está intacta y no usó
ese run.

La batería completa de r7 pasó **27/27 checks** en un rootfs Bionic ARM64
(`46755101689`); el usuario confirmó antes el first-run cache-only de FFTW y
oneTBB en Termux físico. La aceptación r9 pasó 22 raíces desde un depot limpio
en rootfs Bionic (`46811238184`) y en un AVD Android API 35 x86_64 con el guest
ARM64 bajo PRoot/QEMU (`47108083434`). Falta probar la batería r9 en un teléfono
físico y validar los otros 37 overrides y consumidores. La aceptación r8 amplió el stack
con BLAS, FFTW Float64/Float32 y varias transformadas, allocator de oneTBB,
JSON, StaticArrays, StatsBase, Unitful, DataFrames y Roots. Los smokes nativos de
GMP/MPFR, zlib, libssh2, curl/OpenSSL/nghttp2 y 7zip están en
`scripts/device-smoke.sh`.

El entorno local de desarrollo no tiene `/dev/kvm`, `emulator` ni `adb`; la
validación Android se ejecuta en GitHub Actions, donde sí se habilitó KVM. El
rootfs ARM64 en runner y el guest ARM64 en AVD validan ABI/usuariospace, pero
no sustituyen una instalación en un teléfono físico. El workflow de expansión
reutiliza el runtime publicado y limita la precompilación a un job para controlar
RSS; no reconstruye Julia ni LLVM.

La primera corrida r7 (`46752665138`) falló antes del smoke porque la suma de
release incluía el sidecar y el workflow no lo descargaba. Tras descargar todos
los assets enumerados en `SHA256SUMS.txt`, la siguiente corrida
(`46753787711`) alcanzó Julia: 26 checks pasaron y `factory_fftw_onetbb` falló
porque el rootfs no resolvía `release-assets.githubusercontent.com`, destino
del redirect de GitHub. El workflow ya incluye y comprueba ese host. La corrida
final (`46755101689`) verificó los assets y pasó 27/27, incluidos
`factory_pkg_cache`, `factory_fftw_onetbb`, `Pkg.add`, TLS, `juliac --trim=safe`
y los tags `ccall`, `llvmcall`, `regex` y `sysinfo`. El stress `threads` se
omite por su alto RSS; hay checks de hilos más pequeños.

El job de r7 usó un runner ARM64 con rootfs Termux/Bionic, un solo job/hilo y límite
de 2.5 GB RSS; no compiló Julia desde fuentes. Esto validó la ABI Bionic sobre el
kernel Linux del runner, no el kernel Android. El gate de receta también pasa dentro del prefijo materializado de CI;
en el contenedor de desarrollo local no puede ejecutarse con el prefijo Android
predeterminado. Al añadir la suite dedicada, la primera corrida (`46757244532`)
se detuvo porque el gate detectó un `find | grep -q` en el nuevo check; se
reemplazó por captura directa y la corrida final `46758088722` pasó ambos jobs.

El piloto r7 quedó en el commit `e918d7c`. Su publicación reutilizó la caché del
runtime: el paso de compilar Julia se omitió. El smoke confirmó que Pkg obtiene
las bibliotecas Bionic y las imágenes Julia precompiladas del sidecar; pasó el
checksum, la descarga y la FFT round-trip. La publicación incluye `.deb`,
paquete pacman, bundle, sidecar de caché y checksums.

La r6 publicada combina el artefacto FFTW Bionic construido para este port,
`libtbb` de Termux con adapters para Julia y cachés precompiladas incluidas para
Pkg y el conjunto de fábrica FFTW/oneTBB/JLLWrappers.
El smoke carga esas cachés con `--compiled-modules=strict --pkgimages=existing`
y un depot de usuario vacío, y confirma que no se generan caches Julia nuevas
para ese conjunto. Esto evita la precompilación fría de esos paquetes; no significa
que todo el ecosistema Julia venga precompilado ni que Julia deje de compilar
métodos durante la ejecución.

El build y publicación r6 (`46598560261`) reutilizaron la caché del runtime:
no reconstruyeron el runtime Julia desde fuentes. El smoke sobre la release
pública (`46600908537`) verificó
hashes, instaló el `.deb` con `apt` y pasó **27 pass / 0 fail**, incluidos
`factory_pkg_cache`, `factory_fftw_onetbb`, `Pkg.add`, `juliac --trim=safe` y los
tags Julia `ccall`, `llvmcall`, `regex` y `sysinfo`. El tag de estrés `threads`
(>2 GB RSS) se omite por defecto; los checks pequeños de hilos pasan.

La causa final del error de instalación rootless también quedó corregida. dpkg
extrae ficheros de caché con modo 0444 bajo nombres `.dpkg-new` y después los
reabre para `fsync`; la app Termux no podía escribirlos con su UID. El empaquetado
ahora habilita escritura del dueño para los ficheros del depot incluido, conservando
el resto de permisos acotados. El smoke de assets públicos confirma la instalación
con `apt` de principio a fin.

La iteración de fábrica r4 pasó **25 checks** en rootfs Bionic ARM64; la prueba
first-run de FFTW/oneTBB llegó al límite de 300 s porque compilaba Pkg desde el
teléfono/rootfs. La causa fue una caché compilada separada del smoke, más el
patch de Pkg inyectado después del build. El workflow ahora genera esa caché en
el runner y la empaqueta. El primer intento (`46554389614`) encontró que el
patch impedía compilar Pkg sin red; la corrección local identifica
TermuxRegistry por UUID y ya pasó aplicación upstream e inyección idempotente.
El build cacheado `46556546338` pasó y el `.ji` de Pkg cargó sin compilar. Su
smoke confirmó la caché y 26 checks; detectó que `oneTBB_jll` necesita también
el nombre de producto `libtbb.so`, además del soname versionado. El build
corregido `46559773058` y el smoke de su bundle `46561560891` pasaron: **27 pass
/ 0 fail**. Solo se omitió el stress `threads` de alto RSS. Es una prueba de
rootfs Bionic ARM64, no del kernel de un teléfono Android.

La pre-release r5 se publicó en el run `46562605720` como
`julia-bionic-factory-preview-20261201-r5`; `julia-latest` no se movió. El smoke
posterior descargó los assets publicados y volvió a verificar sus hashes. Pasó
**27 pass / 0 fail** en `46564606385`, incluidos `factory_pkg_cache`,
`factory_fftw_onetbb`, `Pkg.add`, las pruebas de red/TLS y los tags Julia
`ccall`, `llvmcall`, `regex` y `sysinfo`. Se omite `runtests:threads` por su alto
RSS; los checks pequeños de hilos sí pasan. r5 aún no se ha probado en un
teléfono físico. La descarga e instalación se documentan en `README.md`.

El fallback fail-closed de `Artifacts` quedó integrado en el paquete candidato:
una entrada glibc solo se acepta en bionic cuando su hash tiene override explícito.
El rebuild CI pasó (`46426037535`), con `Artifacts` **5/5** y `juliac`; la corrida
de publicación (`46439790432`) reutilizó la caché sin recompilar y publicó la
pre-release `julia-bionic-preview-20261130`. El paquete estable `julia-latest`
sigue intacto.

El `.deb` exacto de la primera pre-release pasó en Docker/QEMU ARM64 con rootfs Termux:
arranque, host bionic, BLAS, SparseArrays/SuiteSparse, LibGit2, `FFTW_jll` con
override y wrapper `-gnu`, carga de `libfftw3.so` y ejecución de un FFT por la API
C. En el teléfono real ya pasan el smoke base y `Pkg.add("FFTW")` con una FFT
real, después de sincronizar las librerías de Termux y configurar el artefacto
bionic publicado. Esa versión requirió configuración manual de FFTW. La release
actual `julia-bionic-factory-preview-20261130-r2` ya lleva esos defaults integrados;
la generación usó cache hit, verificó el contenido de `.deb` y pacman, y publicó
los assets en el run `46476708196`. La primera candidata de fábrica se sustituyó
por `r2` para corregir la detección de General. El usuario confirmó que el primer
`Pkg.add("FFTW")` con un depot vacío termina en `FFTW first-run: PASS` y que
`ifft(fft(x)) ≈ x`. La salida también marcó `oneTBB_jll` con fallo de
precompilación; no bloqueó FFTW. La causa es que oneTBB_jll 2023.1.0+0 no define
un artefacto Android y su wrapper intenta cargar tres productos que no
están disponibles para Bionic. El artefacto Bionic propio pasó la aceptación nativa
(run `46509227678`); la integración en el paquete y candidata r3 pasó CI y se publicó
en el run `46510315034`. El usuario confirmó después en el teléfono el first-run
limpio de FFTW y oneTBB. Falta ejecutar la batería completa en Android físico,
además de validar los otros 37 overrides y consumidores.

| Pieza | Estado |
|---|---|
| Release estable `julia-latest` | Sin cambios; smoke histórico 21/21 |
| Candidata Bionic actual | r9; `.deb`, pacman, bundle, sidecar y checksums en la [release](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261202-r9) |
| Paquetes con caché incluida | FFTW, oneTBB, JSON, StaticArrays, StatsBase, Unitful, DataFrames y Roots, incluidos en r9 |
| Artefactos nativos Bionic | FFTW y oneTBB con URLs y SHA256 fijados; otros runtime nativos vienen de Termux |
| Aceptación ampliada | r9 pasó en rootfs ARM64/Bionic (`46811238184`) y AVD Android API 35 (`47108083434`), con depot limpio y carga estricta |
| Smoke completo de dispositivo | r7 pasó 27/27 en rootfs ARM64/Bionic (`46755101689`); falta probar r9 en teléfono físico |
| First-run físico | El usuario confirmó r7 cache-only para FFTW/oneTBB; la batería r9 física sigue pendiente |
| Arquitecturas Termux | La receta y cierre de dependencias cubren las cuatro; runtime validado/publicado sigue solo aarch64 |
| Overrides restantes | 37 consumidores pendientes de validación |

## 2026-12-01 — Implementar piloto de cachés bajo demanda

El piloto mueve las bibliotecas nativas FFTW/oneTBB y las imágenes Julia de
paquetes opcionales desde el paquete base a descargas bajo demanda de Pkg. Un
catálogo en TermuxRegistry fija versiones, URL, SHA256 y Git tree hash de los
artefactos Bionic. El sidecar de cachés fija Julia 1.12.6, aarch64 y CPU genérico;
Pkg valida el checksum y manifiesto, instala los `.ji` antes de la precompilación
automática y deja los dos binarios nativos en el depot de usuario. Se elimina la
dependencia opcional `libtbb` del `.deb` base.

La aceptación nueva revisa el `.deb`, usa la ruta real del depot de sistema y
aparta temporalmente de ella los archivos opcionales que el build dejó en el
runner. Así conserva la identidad de las cachés como en Termux, con un depot de
usuario nuevo. Ejecuta `Pkg.add` con carga estricta de imágenes existentes y
prueba FFTW/oneTBB. La prueba de dispositivo también verifica el marcador y las
imágenes del sidecar en su depot limpio. El run final `46739469834` pasó el gate
ARM, el smoke de `Pkg.add`, el empaquetado pacman/bundle y la publicación. El
runtime tuvo cache hit y el paso `Build the package` se omitió. Se publicó el
sidecar junto con `.deb`, pacman, bundle y checksums en el prerelease r7;
`julia-latest` queda sin tocar.

Después de publicar, el usuario ejecutó el smoke documentado en un teléfono
Termux con depot de usuario vacío. `FFTW + oneTBB cache-only first-run: PASS`:
`Pkg.add` descargó el sidecar y los dos artefactos, verificó los SHA256 y cargó
las bibliotecas. Los mensajes `Failure artifact` reflejan el primer intento al
servidor genérico de artifacts; Pkg usó después las URLs Bionic fijadas, cuyos
hashes coinciden, y reportó `Downloaded artifact`. La batería completa en Android
y los otros 37 overrides siguen pendientes.

Gates locales: `scripts/lint-workflows.sh`, `bash -n`, `git diff --check`, parseo
del catálogo TOML, aplicación en seco del patch contra el commit exacto de Pkg,
inyector sobre un `.deb` fixture con SHA256 reales y prueba dirigida con Julia
1.12.6 Linux sobre descarga `file://`, checksum, extracción, instalación y
reinstalación desde un marcador obsoleto. El gate local de receta requiere el
prefijo Android absoluto y no está disponible en esta máquina; el runner ARM lo
pasó. Los runs iniciales `46731577832` y `46736388074` sirvieron para corregir el
path del depot y las colisiones de nombres (`PlatformEngines.download/unpack`,
`Base.rm`). El run final `46739469834` pasó de punta a punta: cache hit del
runtime, smoke cache-only de Pkg, FFTW y oneTBB, bundle coherente y publicación.
El usuario confirmó después el mismo first-run desde un Termux físico. Falta la
batería completa en Android y validar los otros 37 overrides.

## 2026-12-01 — Candidata r6: dpkg rootless y smoke sobre la release pública

La r5 ya cargaba las cachés de Pkg, FFTW y oneTBB, pero la instalación del `.deb`
fallaba en Termux rootless con `Permission denied` al crear un archivo
`.dpkg-new`. Revisar dpkg 1.22.6 mostró el ciclo exacto: extrae el archivo con
su modo archivado, luego lo reabre para sincronizarlo (`fsync`). Las entradas del
depot Julia estaban en modo 0444; el UID de la app no podía reabrirlas para
escritura. Los directorios ya eran escribibles, por lo que abrirlos globalmente
no resolvía el problema.

`scripts/precompile-factory-packages.sh` ahora da permiso de escritura al dueño
para los ficheros del depot empaquetado y rwx al dueño de sus directorios. Esto
permite la instalación rootless y mantiene los permisos limitados al propietario.
El build/publicación del tag
[`julia-bionic-factory-preview-20261201-r6`](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-factory-preview-20261201-r6)
corrió en `46598560261`: la restauración de caché tuvo hit y se omitió compilar
Julia; el bundle y el `.deb` pasaron verificación.

Después se lanzó smoke usando los assets **descargados de la release pública**
(`46600908537`), y no solo el artefacto interno de build. La descarga verificó
`julia_1.12.6_aarch64.deb: OK`; `apt install` terminó correctamente y el resumen
fue **27 pass / 0 fail**. Pasaron `factory_pkg_cache`, `factory_fftw_onetbb`,
`pkg_add`, `juliac_trim` y los tags `ccall`, `llvmcall`, `regex` y `sysinfo`.
Se omite el tag de estrés `threads` por su consumo alto de memoria. La prueba está
en rootfs Bionic ARM64; la validación de r6 en un Termux físico y los otros 37
overrides siguen pendientes. `julia-latest` no se movió.

## 2026-11-30 — Empaquetar la caché de Pkg parcheado

La primera prueba completa de fábrica r4 pasó 25 checks y agotó el límite de
300 s en la comprobación fría de `FFTW + oneTBB`. Se eliminó la caché de módulos
separada del smoke para que reutilice la caché del paquete y añadí una comprobación
`--compiled-modules=existing` para exigir que `Pkg` arranque sin compilar en el
teléfono. Como el patch de General cambia el stdlib después del build de Julia,
el workflow regenera la caché de Pkg en el runner Bionic y la incluye en el `.deb`
antes de crear el paquete pacman.

El primer run de esa generación (`46554389614`) reveló una incompatibilidad real:
el workload de precompilación de Pkg crea un registry sintético sin red, pero el
patch anterior interpretaba cualquier registry que no fuera General como el de
Termux e intentaba clonar General. El patch ahora compara el UUID exacto de
TermuxRegistry: conserva la instalación automática de General para el caso real
del teléfono y permite que el workload de Pkg use su registry de prueba offline.
En ese momento aún faltaban el build cacheado y el smoke; el siguiente apartado
registra el resultado del build.

El segundo run (`46556546338`, commit `19f70d3`) pasó el gate ARM64, restauró la
caché de Julia y generó la caché de Pkg parcheado sin red. También cargó Pkg con
`--compiled-modules=existing` y verificó los payloads de `.deb`, pacman y bundle.
El smoke acepta ahora un `build_run_id` para probar el artefacto de Actions
directamente, sin publicarlo antes de validar el first-run completo. La prueba
detectó que el adapter solo llevaba nombres versionados y no el nombre
`libtbb.so` declarado por `oneTBB_jll`; la corrección añade y valida ambos
nombres de cada producto. El build cacheado y smoke corregidos pasaron en
`46559773058` y `46561560891`; la pre-release r5 está lista para publicación.

## 2026-11-30 — Smoke r3 en rootfs Bionic

El workflow `probe-native-termux.yml` pasó contra los assets publicados de r3 en
un rootfs ARM64 Bionic materializado en CI (**22 pass / 0 fail**). Se verificaron
hashes, instalación, Julia/BLAS/SparseArrays/SuiteSparse/LibGit2, `Pkg.status()`,
PCRE2 JIT, `juliac --help`, `juliac --trim=safe` y los tags `ccall`, `llvmcall`,
`regex` y `sysinfo`. Los checks `gemm_threads`, `threads_spawn` y `SharedArrays`
pasaron; se omite el tag upstream completo `threads` porque excedió 2 GB RSS en
runner ARM64. El límite de CI es 2.5 GB para la precompilación fría de Pkg; el
valor predeterminado de `device-smoke.sh` en Termux permanece en 1.5 GB. El workflow
ejecuta `--runtests`, no activa `--network`; el first-run de FFTW/oneTBB sigue
respaldado por la prueba física confirmada por el usuario.

La primera corrida limpia fallaba por la redirección de `pkg.julialang.org` hacia
`us-east.pkg.julialang.org` y luego `storage.julialang.net`; el smoke Bionic ahora
resuelve esos destinos con un shim local de hosts. También se corrigió un falso
negativo de `juliac_trim`: el ejecutable retornaba 0 y producía `trim ok`, pero el
assert mezclaba los avisos del linker en stderr con stdout. CI y Android físico
siguen siendo gates distintos.

## 2026-11-30 — Preparar el bootstrap de paquetes de fábrica

El paquete publicado no incluía los pasos que hicieron pasar la prueba física de
`Pkg.add("FFTW")`: TermuxRegistry, `JLLWrappers` 1.8.2, el artefacto FFTW bionic y
su override. La generación del bundle ahora inyecta esos archivos en el `.deb`
antes de convertirlo a pacman, sin cambiar `packages/julia/**` ni invalidar la
caché del build largo.

El paquete lleva el registry en el depot de sistema y el artefacto en
`share/julia/termux/artifacts`. Un patch pequeño de Pkg hace que el primer
`Pkg.add` instale `General` si solo encontró el registry de Termux. El override
usa el prefijo final `/data/data/com.termux/files/usr`, no el directorio temporal
que el workflow usa para editar el `.deb`.

Verificado hasta ahora: `scripts/inject-termux-defaults.sh` pudo modificar e
inspeccionar un `.deb` fixture, validar el SHA256 del FFTW publicado, aplicar el
patch de Pkg y repetirse sin duplicar el registry. `scripts/device-smoke.sh
--network` ahora reserva un depot limpio y comprueba el primer `Pkg.add("FFTW")`.
En este punto la prueba Julia en el dispositivo y la nueva release seguían pendientes;
el tag `julia-bionic-preview-20261130` no fue modificado.

## 2026-11-30 — Publicar defaults de Termux de fábrica

El workflow `46472499351` tuvo cache hit y no recompiló Julia. El job de bundle
inyectó TermuxRegistry, `JLLWrappers` 1.8.2, el patch de Pkg para instalar General,
el artefacto FFTW verificado por SHA256 y su override en el `.deb`; generó el
paquete pacman y comprobó que ambos formatos tienen el mismo payload. La
pre-release `julia-bionic-factory-preview-20261130` se publicó y luego se marcó como
sustituida por el error en la comparación de UUIDs de General. `julia-latest` no se
movió. La instalación limpia y el primer `Pkg.add("FFTW")` en Termux físico siguen
pendientes en ese momento; el PASS anterior usó configuración manual. La confirmación
con `r2` aparece en el registro posterior.

## 2026-11-30 — Publicar r2 con detección de General corregida

El patch obtiene las UUIDs de los objetos `RegistryInstance` antes de comprobar si
General ya está instalado. `scripts/device-smoke.sh` usa solo un depot de usuario
vacío y el depot del paquete, sin heredar `~/.julia`. El workflow
`46476708196` pasó la puerta estática, recuperó caché sin reconstruir Julia,
compiló `juliac --trim=safe`, verificó la comparación exacta de UUIDs en el bundle,
comprobó que `.deb` y pacman tienen el mismo payload y publicó
`julia-bionic-factory-preview-20261130-r2`. La primera prueba física se registra
debajo.

---

## Arquitectura vigente (desde 2026-10-08)

Se abandonó la cross-compilación en Docker/x86_64: compilaba LLVM 60–76 min para
morir en `llvm-min-tblgen: Exec format error`. Hoy:

- **Modo on-device de termux-packages sobre un runner arm64.** `build-package.sh`
  activa su rama on-device porque existe `/system/bin/app_process`; con
  host == target, Termux `clang` es el compilador real y el LLVM **bundled**
  (`USE_SYSTEM_LLVM := 0`) es compilable. El empaquetado es
  `tar -N "$TERMUX_BUILD_TS_FILE"` sobre el prefijo vivo + `termux_step_pre_massage`.
- **`.github/actions/termux-builder`** materializa el prefijo: `/system` desde la
  rama `ci/probe-rootfs` (es un *asset* del build, borrarla rompe todo job), una
  única closure de paquetes `.deb` bajada con el `curl` del host, y un
  `dpkg/status` sembrado para que el `apt install -y termux-elf-cleaner` de
  `termux_step_start_build.sh:125` se resuelva sin red.
- **DAG**: `lint` (gate estático) → `build` (.deb) → `bundle` (.pkg.tar.xz +
  tar.gz) → `publish`. La publicación es *input explícito* del
  `workflow_dispatch` (`publish`); un run verde no mueve ningún puntero de
  release.
- **Contrato de caché del artefacto**:
  `julia-deb-v2-aarch64-${hashFiles('packages/julia/**')}-${sha}-${repo_stamp}`.
- **Salida triple** (el usuario gestiona Termux con pacman): `.deb`,
  `.pkg.tar.xz` y un bundle.

### Flags de la receta

`USE_SYSTEM_LLVM := 0` (LLVM 18.1.7-4 con los parches de Julia, symver
`JL_LLVM_18.1`) · `USE_SYSTEM_LLD := 1` · `USE_SYSTEM_PATCHELF/P7ZIP := 1` ·
libuv/utf8proc/dSFMT/libwhich/LBT bundled · `USE_BLAS64 := 0` ·
`DISABLE_LIBUNWIND := 1` · `JULIA_PRECOMPILE := 1` · `FC := $PREFIX/bin/clang`.

---

## Regla de trabajo aplicada en cada run

Ningún run de CI empieza sin pasar los gates locales, y cada run declara
**una** hipótesis. Gates:

- `scripts/lint-workflows.sh` — YAML parseable, cada `run:` pasa `bash -n`,
  rechaza `and/or/not` en expresiones de GitHub, resuelve `uses: ./ruta`.
- `scripts/rehearse-recipe.sh` — replay del stage de parches contra el tarball
  real, decisión de endianness del árbol parcheado, `termux_step_pre_configure`
  + `termux_step_configure`, `Make.inc` acepta el `Make.user` generado,
  cada `USE_SYSTEM_* := 1` respaldado por una librería/binario real, los
  `patches/deps/*.patch` aplican al commit que `deps/*.mk` descarga, cada
  paquete declarado existe en el repo de Termux, y la sonda de resolución corre
  sobre **la lista que `base/Makefile` va a pedir**, no sobre una lista propia.
- `scripts/symlinked-libraries.sh` — le pide a `make` los nombres que
  `base/Makefile` resolverá vía `libwhich`: extrae el bloque de symlinks del
  árbol **parcheado** (condicionales incluidos), lo incluye sobre `Make.inc` con
  el `Make.user` generado y reemplaza `symlink_system_library` por una grabadora,
  de modo que `versioned_libname`, `LIBMNAME`/`LIBBLASNAME`/`LIBLAPACKNAME`,
  los guardas `USE_SYSTEM_*` y los `ALLOW_FAILURE` se resuelven como en el build.
  `scripts/probe-library-resolution.sh` solo trabaja con esa lista (el job lint
  se la pasa al job build por output del job); un nombre ausente del prefijo es
  `FAIL`, porque `julia-base` aborta justo ahí.
- `scripts/embedded-triplet.sh` — le pide a `make` el valor que `base/Makefile:85`
  va a empotrar como `const BUILD_TRIPLET` (`$(BB_TRIPLET_LIBGFORTRAN_CXXABI)`,
  salida de `Make.inc:1380`) y exige que ese valor sobreviva un round-trip por
  `contrib/normalize_triplet.py` invocado con el propio `$(PYTHON)`/`invoke_python`
  de Make.inc.  No se compara contra una expectativa escrita: la pregunta es si la
  cadena que se empotra es expresable en la gramática que
  `base/binaryplatforms.jl` tiene que parsear, y eso lo responde el mismo script
  que la produce.
- `packages/julia/soname-aliases.sh` — lee los literales de librería que el propio
  fuente pide al loader (`base/*.jl`, `stdlib/*/src/*.jl`) y veredicta cada nombre
  contra el prefijo como `native`/`alias`/`built`/`absent`.  El `built` ya no sale
  de una lista: filtra `deps/*.mk` con la respuesta de
  `make -C deps --eval='print-deplibs: ; @echo "DEPLIBS=$(DEP_LIBS)"' print-deplibs`
  sobre el árbol **configurado** (exige `Make.user` y aborta si make no responde),
  así que un dep apagado por `USE_SYSTEM_*`/`DISABLE_LIBUNWIND` no puede acreditar
  un nombre.  Lo consume `termux_link_soname_aliases` en la receta (antes de `make`
  y tras `install`) y la sección `dlopen'ed versioned sonames` del gate, que cruza
  los `absent` con la lista REQUIRED de `symlinked-libraries.sh`.
- `scripts/unguarded-dlopen.sh` — para cada nombre que nada responde, busca sus
  sitios de `dlopen` en los mismos ficheros que lee el helper anterior y veredicta
  `guarded`/`unguarded`.  Es la pieza que faltaba: un `absent` cargado sin
  `throw_error = false` aborta el precompile dentro de `make`
  (`pkgimage.mk:28`, run 37876520515) y el gate lo llamaba `note`.
- `scripts/runtime-library-dir.sh` — le pide a `make` el **directorio** donde el
  loader va a buscar esos alias: `$(build_shlibdir)` (donde `src/Makefile` enlaza
  `libjulia-internal.so`, el objeto que emite el `dlopen`) y `$(private_libdir)`
  (donde `make install` lo mueve), y aborta si `$(RPATH_LIB)` deja de mencionar
  `$ORIGIN`, porque esa es la premisa de todo el razonamiento.  El gate confronta
  la respuesta con los destinos de cada `termux_link_soname_aliases` de la receta.
- `.github/scripts/termux-closure-resolver.py` — cierre de dependencias del
  índice de Termux (roots = bootstrap recortado + Tier 1 de
  `scripts/setup-termux.sh` + `termux-elf-cleaner` + `TERMUX_PKG_*DEPENDS` de la
  receta).

**Hipótesis del run cerrado (37851961397, 2026-10-08 22:12→23:05 UTC)** — el
bootstrap pasa de `binaryplatforms.jl`: **confirmada**.  `Unmatchable` aparece 0
veces en el log, `julia` arranca y `sysimage.mk` llega a invocar el bootstrap que
produce `sysbase-o.a`.

**Hipótesis del run cerrado (37862103015, 2026-10-08 23:55 → 2026-10-09 00:49 UTC,
~54 min)** — «los 8 alias existen antes de `make`, así que el bootstrap pasa de
`gmp.jl`: **FALSIFICADA**.  El run creó los ocho (`build.log:350`, 23:59:48) y no
tiene ni un `ln: failed` en 12 128 líneas; a las 00:49:48 murió en el mismo sitio
con el mismo texto: `LoadError("gmp.jl", 0, ErrorException("could not load library
\"libgmp.so.10\"\ndlopen failed: library \"libgmp.so.10\" not found"))` →
`sysimage.mk:129: usr/lib/julia/sysbase-o.a Error 1`.  Falló la premisa espacial, no
la temporal: el objeto que emite el `dlopen` de un nombre sin barra es
`src/dlload.c:376`, que vive dentro de `libjulia-internal.so`, y en el árbol de build
esa librería se enlaza en `$(build_shlibdir)` = `usr/lib` con `RPATH_LIB` =
`-rpath,'$ORIGIN'` (`Make.inc:1475,1472`; `src/Makefile:417`) — su conjunto de
búsqueda es **su propio directorio**, y `usr/lib/julia` no está en él.  El `RUNPATH`
del ejecutable (`$ORIGIN/../lib`, `$ORIGIN/../lib/julia`) no cubre ese `dlopen` porque
`--enable-new-dtags` hace RUNPATH, no RPATH, y quien busca es la librería.  Medido en
el teléfono dos veces: (a) con el paquete ya instalado, `readelf -d
$PREFIX/lib/julia/libjulia-internal.so` → `RUNPATH [$ORIGIN:$ORIGIN/..]`, por eso el
alias instalado en `lib/julia` **sí** es correcto (`make install` mueve el objeto a
`$(private_libdir)` y `Makefile:481` le fija ese RUNPATH); (b) reproduciendo el layout
del árbol de build (`$PREFIX/tmp/ororigin-probe`: librería en `usr/lib` con
`RUNPATH=$ORIGIN` que hace `dlopen("libgmp.so.10")`), alias en `usr/lib/julia` → el
mensaje exacto de CI, alias en `usr/lib` → resuelto.

**Hipótesis del run cerrado (37870492832, 2026-10-09 01:35 → 02:34 UTC, ~59 min)**
— con los alias en el directorio que el loader busca, el bootstrap pasa de `gmp.jl`:
**confirmada**.  `could not load library` aparece **0** veces en 13 394 líneas y el
propio bootstrap imprime su timing de carga (`Stdlibs total ─ 14,48 s`,
`Total ─ 54,34 s`): Base y las 14 stdlibs se cargaron con los 8 alias versionados
resueltos desde `usr/lib`.  El directorio ya no es un literal: lo deriva
`scripts/runtime-library-dir.sh` preguntándole a `make` y el gate confronta esa
respuesta con los destinos de la receta (rojo→verde: `FAIL nothing links the
aliases into usr/lib (the build tree)` → `OK the aliases for the build tree go to
usr/lib, the directory make names`).

**Hipótesis del run cerrado (37876520515, 2026-10-09 02:52 → 03:56 UTC, ~62 min)**
— «el abort de `sysbase-o.a` es un muro de memoria del runner»: **FALSIFICADA**, y
por el instrumento que se añadió para medirla.  Con `vm.max_map_count` en 1 048 576 y
186 muestras del watchdog, el peor `MemAvailable` del run fue **8 458 692 kB** (≈8 GB
libres de los 15 947 del runner), no hubo `St9bad_alloc` ni `signal 6`, y el build
llegó a emitir **`sysbase-o.a` y `sys-o.a`**.  Las tres candidatas (pico de RSS, VMAs,
overcommit) quedan descartadas como *causa del abort*: los 68 avisos `scudo` siguen
ahí, pero cruzados con el run anterior (34 avisos muriendo por otra causa) son ruido
crónico de LLVM, no el fallo.  El zram, además, **no** aportó swap: `modprobe zram`
respondió `Exec format error` y el job siguió con el `/swapfile` de 3 G.  Lo que sí
mató el run es el siguiente tramo, y no era memoria: `pkgimage.mk:28 stdlib/release.image`
con `FieldError: type Nothing has no field major` dentro del precompile de
`CompilerSupportLibraries_jll`.

**Hipótesis del próximo run** — el muro es que **el stub de `CompilerSupportLibraries_jll`
da por existente un runtime GCC**: con el parche que lo hace opcional (`libgfortran`
queda `""` si `libgfortran_version()` responde `nothing`, y los cuatro `dlopen` se
vuelven tolerantes vía `load_runtime_library`) y con la centinela `nothing` corregida
en los otros dos `_jll`, `pkgimage.mk` precompila esa stdlib y el precompile de las
stdlibs avanza.  Es **una** hipótesis y medible en dos sentidos: si el run llega más
lejos, el tramo nuevo queda abierto; si vuelve a caer en `pkgimage.mk:28`, el `LoadError`
dirá qué stdlib sigue pidiendo algo que Android no tiene.  Riesgo declarado: los
nombres que el stub arma por interpolación (`libgfortran.so.<major>`) no los ve
ningún gate porque no son literales —los descarta el mismo parche—, y `dSFMT_jll`
carga sin guarda pero su nombre sí lo produce `deps` en `$(build_shlibdir)`
(`deps/dsfmt.mk:32,45,51`, y `dsfmt` está en el `$(DEP_LIBS)` que contesta make), así
que no es el muro.  `LibUnwind_jll` **sí** lo era: la derivación filtrada por
`$(DEP_LIBS)` lo deja `absent` y `scripts/unguarded-dlopen.sh` lo marcó
`unguarded …LibUnwind_jll.jl:25`, así que el parche de guarda entró en el mismo run
(una hipótesis, dos sitios de la misma clase: `dlopen` sin guarda de un nombre que
nada responde).  Como `packages/**` y
`.github/**` cambian, la clave de caché no hit y el run vuelve a pagar la compilación
completa (~45-50 min hasta LLVM, ~62 min hasta el tramo nuevo).

Riesgo residual declarado: después de `pkgimage.mk:28` vienen el resto de
`julia-sysimg-*`, `make install` y el empaquetado, territorio que todavía no corrió en
Android; si el run cae ahí, la nueva línea de `make` y el `LoadError` dicen desde
dónde ampliar el gate.

---

## Cadena de modos de fallo (evidencia fechada, 2026-10-08 → 2026-10-09)

El mismo entorno falló de maneras distintas; cada una se cerró con un run y se
convirtió en gate local cuando era reproducible fuera del runner.

| Run | UTC | Síntoma | Causa raíz | Cierre |
|---|---|---|---|---|
| 37716844030 | — | nada bionic ejecuta | ELFs PT_INTERP `/system/bin/linker64` | `ci/probe-rootfs` + action lo descomprime (checksum fijado) |
| 37782123436 | 13:09 | `No address associated with hostname` | el resolver bionic no tiene DNS en el runner; el `curl` del host sí | toda la closure se baja con el host y `apt update` desaparece (`bcd822b`) |
| 37784767638 | 13:29 | el job muere en un *diagnóstico* | `set -e` sobre un reporte (`du` de un directorio que el build fallido nunca creó) | los reportes van con `|| true`; solo las aserciones fallan (`bb2f0e0`) |
| 37786844653 | 13:45 | `/usr/bin/curl` "no existe" | `libtermux-exec` reescribe `/bin`, `/etc`, `/lib`, `/usr`, `/var` en `execve`/`open` | herramientas del host copiadas a `~/.termux-builder-hostbin` (ruta no aliasada, `d5e227a`) |
| 37788134488 | 13:54 | `invalid ELF header` | `LD_PRELOAD` de una librería bionic dentro de una herramienta glibc (`df`) | `unset LD_PRELOAD` en el hijo y `LD_PRELOAD` fuera de `GITHUB_ENV` (`53b8a49`) |
| 37789690789 | 14:06 | rc 127 a los 12 ms, sin una línea | `build-package.sh` empieza con `#!/bin/bash`: el kernel ejecuta el bash glibc del runner con el preload bionic en el entorno y su loader aborta | el build se arranca con un script cuyo shebang es el del prefijo (`2915554`) |
| 37790992541 | 14:15 | `build-package.sh:64: /usr/bin/jq: cannot execute` | el aliasado vuelve inalcanzable el `jq` del runner y faltaban las herramientas del Tier 1 de `setup-termux.sh` en la closure | `jq`, `unzip`, `lzip` en los roots + shim `$PREFIX/bin/curl` que ejecuta el `curl` del host (`12f31be`, `bd781c6`) |
| 37795904301 | 14:51 | `Make.inc:1434 … without a functioning fortran compiler!` | `Make.inc:541` fija `FC := gfortran`; Termux no trae `gfortran` y OpenBLAS usa `-DC_LAPACK=ON` | `FC := $PREFIX/bin/clang` en `Make.user` + sonda `-dM -E/__GNUC__` (`755fab0`) |
| 37801929253 | 15:34 | CMake: `/usr/bin/gmake: no such file or directory` | CMake ancla `CMAKE_MAKE_PROGRAM` a la ruta del host; `make` de Termux no provee `gmake` | `$PREFIX/bin/gmake -> make` + sonda que configura **y compila** un proyecto (`e2802de`) |
| 37803324627 | 15:45 | 4 errores en `src/flisp/flisp.c:991` | ciclo de macros: `BYTE_ORDER → __BYTE_ORDER` (dtypes.h) y `__BYTE_ORDER → BYTE_ORDER` (`sys/endian.h`); el preprocessor corta la recursión, ambos valen 0 y `#if BYTE_ORDER == BIG_ENDIAN` es `0 == 0`, así que se compila la rama big-endian, cuyo `#define` en `flisp.c:990` carece de barra de continuación (bug latente de upstream) | `#ifndef` alrededor de los tres `#define` de dtypes.h + sección "endianness macros" en el gate (`f1f9638`) |
| 37811196090 | 16:44 | `System library symlink failure: Unable to locate libpcre2-8.so on your system!` → `Makefile:93: julia-base` a los ~47 min; flisp y LLVM ya estaban compilados | el `libwhich` parcheado **moría al responder**, no era el `dlopen` del soname: su rama sin `dlinfo` re-`dlopen`ea cada imagen que `dl_iterate_phdr` reporta para comparar el handle, y la primera es `/system/bin/linker64`. En el teléfono ese pedido se rechaza por namespace y devuelve `NULL` inofensivamente; en el runner, sin `/linkerconfig/ld.config.txt`, `/system/bin` sí es ruta de búsqueda y bionic se niega a cargarse a sí mismo (`error: linker cannot load itself`) matando el proceso **con stdout sin flush** → `libwhich -p` respondió `""` con rc=1 y el `2>/dev/null` de `base/Makefile:166` se llevó la única pista | `RTLD_LAZY \| RTLD_NOLOAD` al sondear el mapa (la rama Apple de libwhich ya lo usa) + saltar las entradas sin `/` inicial, en `patches/deps/termux-libwhich-dlinfo-android.patch`; verificado con el tool real en el gate: 18/18 `loader bound …` y 18 `TOOL` |
| 37820685855 | 18:00 | `GATE: FAIL` con `resolution=1` en el job lint: el build ni empezó | la sonda nueva heredaba el algoritmo fatal de libwhich, así que reproducía el síntoma sin poder explicarlo: `FAIL  libpcre2-8.so` con el detalle vacío, porque el proceso moría antes de imprimir | la sonda reporta por etapas (`CTRL` de arranque, `LOAD <soname> ok` con `flush`, `NEEDED` del binario, stderr completo): un stdout vacío ahora significa "no llegó a `main()`" y un `LOAD … ok` prueba que el loader encontró la librería |
| 37823556050 | 18:20 | `GATE: PASS` y `PROBE: PASS` (`18 soname(s) probed, 0 failure(s)`) en el runner, pero a los ~44 min `System library symlink failure: Unable to locate libblas.so on your system!` → `Makefile:250` → `Makefile:93: julia-base`; el fix de libwhich sí había funcionado (`ln -sf $PREFIX/lib/libpcre2-8.so usr/lib/julia/libpcre2-8.so` en el build real) | el nombre que faltaba no era el que se verificaba: con `USE_SYSTEM_BLAS := 1`, Make.inc fija `LIBBLASNAME := libblas` / `LIBLAPACKNAME := liblapack` y `base/Makefile` pregunta por **esos alias**, que en Termux pertenecen al paquete split `blas-openblas` (dueño de `libblas.so`, `libblas.so.3`, `liblapack.so*`) — la receta solo declaraba `libopenblas`. Y tanto el gate como la sonda llevaban la lista escrita a mano con `libopenblas.so`, así que `resolution=0` mediía otra cosa | `blas-openblas` en `TERMUX_PKG_BUILD_DEPENDS` (el symlink que crea `julia-base` es absoluto a `$PREFIX/lib/libopenblas.so`, ya cubierto en runtime); `scripts/symlinked-libraries.sh` deriva los 19 nombres con `make` sobre el árbol parcheado y `rehearse-recipe.sh`/el job build los consumen (`PROBE_LIBS` del output `lint.probe_libs`); `MISS` pasó a ser `FAIL`: un nombre que el prefijo no tiene es exactamente el abort de `julia-base` |
| 37833826111 | 19:41 | el job build **nunca arrancó**: `GATE: PASS` con la lista derivada (`19 name(s) must resolve`, `-- 19 soname(s) probed, 0 failure(s) --`, `PROBE: PASS` sobre el prefijo del runner) y en cambio falló el paso nuevo que le pasa esa lista al job build | `tr '\n' ' '` convierte el último salto de línea en un espacio **final**, y la validación anclada `^[A-Za-z0-9_.+-]+( [A-Za-z0-9_.+-]+)*$` del propio paso lo rechaza — el guard era correcto; quien normalizaba mal era el join | `paste -sd' '` (sin separador colante). Reproducido en el teléfono antes de tocar nada: `old join: REJECTED`, `paste join: VALID (19 names)`. La hipótesis de `libblas.so` sigue sin medir en el build: este run es el primero que llega a `make` con la lista buena |
| 37841320064 | 21:33 | `GATE: PASS` + `PROBE: PASS` y **la hipótesis de `libblas.so` confirmada en el build real**: `System library symlink failure` aparece 0 veces en el log y se crean 19 `ln -sf /data…`, entre ellos `libblas.so → $PREFIX/lib/libopenblas.so` y `liblapack.so → …`; `julia-base` termina y el run muere ~47 min después en `sysimage.mk:129: usr/lib/julia/sysbase-o.a Error 1` → `Makefile:114: julia-sysimg-release Error 2`, con `LoadError("binaryplatforms.jl", 0, ArgumentError("Platform \`ERROR: Unmatchable platform string 'aarch64-unknown-linux-gnu24'!-julia_version+1.12.6\` is not an officially supported platform"))` | `base/Makefile:85` empotra `$(BB_TRIPLET_LIBGFORTRAN_CXXABI)` como `const BUILD_TRIPLET`, y esa variable es el stdout de `contrib/normalize_triplet.py $(BUILD_MACHINE)` invocado en `Make.inc:1380` **sin mirar el rc**. `clang -dumpmachine` en Termux es `aarch64-unknown-linux-android24` (medido en el teléfono; en el runner: `checking host system type... aarch64-unknown-linux-android24`, línea 4306 del log) y las tablas del script no conocen android, así que el script imprimió su queja y **ese texto se convirtió en la constante**; `binaryplatforms.jl:958` le añade `-julia_version+1.12.6` y `parse` (línea 769) aborta el bootstrap. El parche que había (`base-binaryplatforms.jl.patch`, `replace("-android" => "-gnu")` dentro de `parse`) actuaba una capa más abajo: reescribía el mensaje de error — de ahí la `24` escrita como `gnu` — y no podía arreglar nada. Verificado con el `triplet_regex` de `base/binaryplatforms.jl:678-695` transcrito a Python: ni la cadena cruda, ni la reescrita, ni el triple crudo matchean; `aarch64-linux-gnu-cxx11(-julia_version+1.12.6)` sí | `packages/julia/contrib-normalize_triplet.py.patch` en dos hunks: canoniza `-android<api>` → `-gnu` donde nace la cadena y deja de reclamar `-libgfortran5` (con el triple arreglado el default "sin versión → libgfortran5" habría añadido la etiqueta, `Make.inc:1385` la convierte en `LIBGFORTRAN_VERSION=5` y `base/Makefile:239` pide `libgfortran.so.5` **sin** `ALLOW_FAILURE`: la lista derivada pasó de 19 a 20 nombres y la sonda lo marcó como `MISS` antes de gastar un run); se elimina `base-binaryplatforms.jl.patch`; `USE_BINARYBUILDER := 0` de `Make.user` sigue ganando al `?=` de `Make.inc:1366`, así que arreglar el script no activa las descargas de BinaryBuilder. Gate nuevo `scripts/embedded-triplet.sh` + sección `embedded platform triplet` en `rehearse-recipe.sh`: pregunta a `make` el valor que se va a empotrar y exige que sobreviva un round-trip por el propio `contrib/normalize_triplet.py` con el `$(PYTHON)`/`invoke_python` de Make.inc. Rojo→verde en el teléfono: gate13 `triplet=1` (FAIL), gate14 `triplet=0 resolution=1` (libgfortran), gate15 `triplet=0 resolution=0`, 19 nombres, `PROBE: PASS` |

| 37851961397 | 22:12→23:05 | **hipótesis del triplet confirmada en el build real**: `Unmatchable` aparece 0 veces en el log y `julia-base` termina; ~49 min después el run aborta otra vez en `sysimage.mk:129: usr/lib/julia/sysbase-o.a Error 1`, ahora con `LoadError("sysimg.jl", 0, LoadError("Base.jl", 0, LoadError("gmp.jl", 0, ErrorException("could not load library \"libgmp.so.10\"\ndlopen failed: library \"libgmp.so.10\" not found"))))` (líneas 15842-15847 del log, 23:05:03Z) | causa distinta, una capa más abajo: `base/gmp.jl:32` y `base/mpfr.jl:40` piden al loader nombres versionados estilo glibc como **literales** (upstream no lo nota porque compila su propio GMP, cuyo SONAME sí lleva la versión) y `dlopen` de Android empareja el **nombre de fichero**, así que `$PREFIX/lib/libgmp.so` no responde `libgmp.so.10` — medido con `readelf -d` sobre el prefijo: ningún SONAME de Termux lleva versión. El alias de `base/Makefile` (`symlink_system_library`, línea 162) no puede ayudar: crea el nombre **sin** versión en `usr/lib/julia` y `libwhich -p libgmp.so.10` no resuelve. Y la receta creaba los symlinks en `termux_step_post_make_install`, **después** de `make`: por eso `pacman -Qo` atribuye `libgmp.so.10`/`libmpfr.so.6` al paquete julia instalado mientras el build nunca los vio | `packages/julia/soname-aliases.sh` lee los nombres pedidos del fuente (`base/*.jl`, `stdlib/*/src/*.jl`) y veredicta cada uno `native`/`alias`/`built`/`absent` contra el prefijo; `termux_link_soname_aliases` en la receta los enlaza en `usr/lib/julia` **antes** de `make` y de nuevo en `$PREFIX/lib/julia` tras install, borrando la lista a mano de tres pares. Sección `dlopen'ed versioned sonames` en `rehearse-recipe.sh`: cruza los `absent` con la lista REQUIRED de `symlinked-libraries.sh` (un nombre letal para `julia-base` y sin respuesta = FAIL) y exige que `termux_step_make` invoque la derivación antes de su `make`. Rojo→verde: gate16 `sonames=1` (`FAIL build.sh never creates the aliases the source demands`, rc=5) → gate17 `sonames=0`, 8 alias (`libcurl.so.4`, `libgit2.so.1.9`, `libgmp.so.10`, `libgmpxx.so.4`, `libmpfr.so.6`, `libnghttp2.so.14`, `libpcre2-8.so.0`, `libssh2.so.1`), 21 `native`, `libblastrampoline.so.5` `built` y 8 `absent` inocuos |

| 37859841658 | 23:30→23:35 | `GATE: PASS` en el runner (`sonames=0`) y **la hipótesis de `libgmp.so.10` no llegó a medirse**: el job build murió a los 4 min 21 s, antes de entrar a `make`, con `ln: failed to create symbolic link 'usr/lib/julia/libcurl.so.4': No such file or directory` (línea 1478 del log, 23:35:01Z) y `build rc=1`.  La tabla de veredictos sí se imprimió completa en el runner: los mismos 8 `aliased` que en el teléfono | el fix estaba roto, no la hipótesis: `termux_link_soname_aliases` enlazaba en `usr/lib/julia` **antes** de `make`, y ese directorio lo crea `make`; con `set -e` del harness el primer `ln` abortó el build.  El gate verde no lo veía porque su chequeo nuevo era estático (¿`termux_step_make` llega a la derivación antes de su `make`?) y no preguntaba si el destino existe.  Detalle honesto adicional: en el prefijo del runner `libopenlibm.so.4` sale `left absent` (en el teléfono es `native` porque el julia instalado lo dejó ahí) y no es un fallo — `USE_SYSTEM_OPENLIBM` no está en 1, así que `make` no pide ese nombre; el veredicto del helper describe el prefijo, no el árbol de build **(Corrección 2026-10-09: el veredicto era el bueno y la exculpación no.  Quien apaga openlibm es `USE_SYSTEM_LIBM := 1`, porque `deps/Makefile:89-91` lo añade a `DEP_LIBS` sólo si *ambas* flags valen 0, y el nombre sí se pide: `stdlib/OpenLibm_jll/src/OpenLibm_jll.jl:28` lo `dlopen`ea sin guarda en el precompile.  Ese `note` del gate era un muro mal llamado inocuo y costó el run 37886407453; ver su fila.)** | `mkdir -p "${_dir}"` en la función, demostrado en el teléfono: la misma invocación contra un directorio inexistente ahora devuelve `rc=0` con 8 enlaces.  Gate: el chequeo de wiring pasó a exigir también que **quien enlaza antes de `make` cree el directorio de destino** (`FAIL  %s links into a directory it never creates`); discrimina — con la receta corregida `OK`, con la misma receta sin la línea de `mkdir` `FAIL` |

| 37862103015 | 23:55→00:49 (~54 min) | **hipótesis de los sonames FALSIFICADA**: la tabla del helper se imprimió completa con los 8 `aliased` (línea 350, 23:59:48.5715505Z) y no hay ni un `ln: failed` entre las 12 128 líneas del log, así que los enlaces existieron durante todo el build; y aun así el bootstrap aborta idéntico — `LoadError("gmp.jl", 0, ErrorException("could not load library \"libgmp.so.10\"\ndlopen failed: library \"libgmp.so.10\" not found"))` (línea 12121, 00:49:48.7302374Z) → `sysimage.mk:129: usr/lib/julia/sysbase-o.a Error 1`, `build rc=2`. Marcadores: `could not load library`=1, `sysbase-o.a`=2, `sys-o.a`=0, `generate_precompile`=0, `Killed`=0 | el fichero no faltaba: **estaba donde el loader no mira**. El `dlopen` de un nombre sin barra lo emite `src/dlload.c:376`, dentro de `libjulia-internal.so`, y esa librería se enlaza en `$(build_shlibdir)` = `usr/lib` (`src/Makefile:417`; `Make.inc:729,328,320`) con `RPATH_LIB := RPATH_ORIGIN = -Wl,-rpath,'$ORIGIN'` (`Make.inc:1475,1472`): su conjunto de búsqueda es **su propio directorio** y nada más. `usr/lib/julia` —donde `julia-base` deja sus symlinks sin versión y donde la receta puso los alias— no figura en ese RUNPATH, y en todo el log no aparece un solo `LD_LIBRARY_PATH`, así que tampoco entró por la variable de entorno. Nota de capa: `base/gmp.jl:35` no usa `Libdl.dlopen`, usa `cglobal` a nivel top-level, que es exactamente la ruta de `jl_load_library` | Reproducido y discriminado en el teléfono con el mismo layout (`$PREFIX/tmp/ororigin-probe`: una librería en `usr/lib` con `RUNPATH=$ORIGIN` que hace `dlopen("libgmp.so.10")`): alias en `usr/lib/julia` → `dlopen failed: library "libgmp.so.10" not found`, el mismo mensaje que CI; el mismo alias en `usr/lib` → resuelto. Fix: el call site del árbol de build pasa a `usr/lib`. El instalado se queda en `$PREFIX/lib/julia` porque `make install` **mueve** `libjulia-internal` ahí y le reescribe el RUNPATH a `$ORIGIN:$ORIGIN/../` (`Makefile:468-481`) — el mismo dato confirma que la aserción `lib/julia/libblastrampoline.so.5` es correcta, porque `Makefile:223` la clasifica de librería privada con `USE_SYSTEM_LIBBLASTRAMPOLINE := 0`. Para que un directorio escrito a mano no vuelva a costar un run: `scripts/runtime-library-dir.sh` le pregunta a make `$(build_shlibdir)`, `$(private_libdir)`, `$(RPATH_LIB)` y `$(reverse_private_libdir_rel)` (rechaza el resultado si `RPATH_LIB` ya no menciona `$ORIGIN`) y la sección `dlopen'ed versioned sonames` del gate exige que los destinos de `termux_link_soname_aliases` sean exactamente esa respuesta |

| 37870492832 | 01:35→02:34 (~59 min) | **hipótesis del directorio CONFIRMADA**: `could not load library` aparece **0 veces** en 13 394 líneas, el bootstrap llega hasta el final de la carga —`Stdlibs total ─ 14.479918 seconds`, `Total ─ 54.337887 seconds` (líneas 13267-13271, 02:33:40Z), `Allocations: 338327679 (Pool: 338324218; Big: 3461); GC: 68`— y aborta un paso más allá, al **emitir** el fichero: 49× `scudo: Can't populate more pages for size class N` (primera línea 3163 a 01:45:11Z, última 13300 a 02:33:40Z), 2× `libc++abi: terminating due to uncaught exception of type St9bad_alloc: std::bad_alloc` (13302-13303), `[23944] signal 6 (-1): Aborted` (13305) → `sysimage.mk:129: …/usr/lib/julia/sysbase-o.a Error 1`, `Makefile:114: julia-sysimg-release Error 2`, `build rc=2`. El OOM-killer **no** intervino: el único `Killed` del log (13333) es el patrón `grep` que el paso *Where the time went* se imprime a sí mismo | causa abierta, y no es "falta de RAM en reposo": a 01:39:32Z el action reportó `Mem: 15947 total / 12528 free / 14621 available` y `Swap: 3071 0 3071` (líneas 706-707). Tampoco es un síntoma del tramo final: los avisos scudo son **crónicos** —34 en 37862103015, que murió por otra causa— y aquí se agrupan en 01:45-01:46 (33 avisos, LLVM compilando con `-j4`) y 02:33 (16, el abort). Tres candidatas sin discriminar: pico real de RSS (4 × `cc1plus`/`as` + el `julia` del precompile sobre 15,9 GB), agotamiento de VMAs (scudo fragmenta su arena en muchos mappings y el límite del runner aún no está medido —`/proc/sys/vm/max_map_count` no es legible en el teléfono, así que lo imprime el propio run—), o `overcommit_memory=2`/heurística que rechaza el `mmap` grande haciendo que `malloc` devuelva NULL → `operator new` lance → `abort()`. El log no permite elegirlas porque **no contiene ninguna medición durante el build** | Este run no cierra una causa: **instrumenta**. El job build recibe red y medidor a la vez — `.github/actions/zram` (swap comprimido) y `sudo sysctl -w vm.max_map_count=1048576`, ambos con `continue-on-error` porque son mejora, no requisito; un watchdog que cada 20 s anota `MemAvailable/Committed_AS/CommitLimit/SwapTotal/Writeback`, los 3 procesos de mayor RSS y los `vmas`+`VmRSS` de cada `julia`; y un paso `if: always()` que reporta nº de muestras, mínimo de `MemAvailable`, el `vm.max_map_count` y `ulimit -v` vigentes y el `dmesg` filtrado por `oom|mmap|vmalloc`. La hipótesis declarada del próximo run es la memoria, y su salida debe **clasificarla**, no solo sobrevivir a ella |

| 37876520515 | 02:52→03:56 (~62 min de build: 02:54:51→03:56:49Z) | **la hipótesis de la memoria queda FALSIFICADA por el propio instrumento**: el watchdog tomó 186 muestras y el `MemAvailable` **mínimo** fue 8 458 692 kB (líneas 22129-22130), `vm.max_map_count` pasó de 262 144 a 1 048 576 (3816-3818) y aun así el build **emitió** los dos objetos —`JULIA usr/lib/julia/sysbase-o.a` (16389, 03:46:37Z) y `JULIA usr/lib/julia/sys-o.a` (16608, 03:50:51Z)—.  Los `scudo: Can't populate more pages` siguen (68) pero con **cero** `St9bad_alloc` y cero `signal 6`.  El run muere un tramo más allá: `Failed to precompile CompilerSupportLibraries_jll [e66e0078-…]` (21999, 22047) con `ERROR: LoadError: FieldError: type Nothing has no field major` (22042, 22090) → `pkgimage.mk:28: stdlib/release.image Error 1` (22093), `Makefile:120: stdlibs-cache-release Error 2`, `build rc=2` (22095) | el stub *dummy* de upstream `stdlib/CompilerSupportLibraries_jll/src/CompilerSupportLibraries_jll.jl` **da por existente un runtime GCC que Termux no tiene**: `libgfortran_version(HostPlatform()).major` (`base/binaryplatforms.jl:454` es `VNorNothing(tags(p), …)` y está documentada como nullable) desreferencia `nothing` porque el triple ya no lleva la etiqueta, y `__init__` hace `dlopen` **sin guarda** de `libgcc_s.so.1` (57), `libstdc++.so.6` (61) y `libgomp.so.1` (63).  Medido en el teléfono: `$PREFIX/lib` no tiene `libgfortran*`, `libgcc_s*`, `libstdc++*`, `libgomp*`, `libssp*` y `pacman -Qo` responde `No package owns`.  La capa que *debería* producirlos es `deps/csl.mk:49-101`, que las copia de `$(FC) -print-search-dirs` con `[ -n "$SRC_LIB" ] && cp`: con `clang` como `FC` esa copia es un no-op **silencioso**.  Segundo defecto, este propio: 330 líneas de `MethodError: no method matching dlpath(::Nothing)` vienen de **mis** parches `_jll`, que comprobaron `handle === C_NULL` cuando `dlopen(…; throw_error = false)` devuelve `nothing` (`base/libdl.jl:119-125`; `C_NULL` es `dlopen_e`, línea 160) | Parche nuevo `packages/julia/stdlib-CompilerSupportLibraries_jll.jl.patch`: el nombre queda `""` si la versión es `nothing`, un helper `load_runtime_library` convierte la centinela `nothing` → `C_NULL`, envuelve `dlpath` en `try` y deja `LIBPATH` en `dirname(Sys.BINDIR)/lib` si nada cargó.  Centinela corregida a `nothing` en `stdlib-libblastrampoline_jll.jl.patch` y `stdlib-OpenBLAS_jll.jl.patch`.  **Brecha de gate cerrada** (es lo que permitió que esto costara un run): `scripts/unguarded-dlopen.sh` lee los *call sites* de cada nombre `absent` —dos saltos: `dlopen(ident)` y `helper(ident)`, y al helper lo juzgan sus propios `dlopen`— y `rehearse-recipe.sh` vuelve **FAIL** todo `absent` cargado sin guarda, lo exija `julia-base` o no; `soname-aliases.sh` ya no mantiene la lista a mano de `built` sino que la deriva de `deps/*.mk` (`libX.$(SHLIB_EXT)` y el paquete `$(SRCCACHE)/libX-*`), así que `libdSFMT.so`/`libunwind.so.8` pasan a `built` y no son falsos positivos.  **(Corrección del mismo día: la derivación sin más era generosa —acreditaba todo lo que un `deps/*.mk` menciona, incluidas las deps apagadas— y con ella `libunwind.so.8` pasaba a `built`, tapando un muro real.  Filtrada por `$(DEP_LIBS)` de make, `libdSFMT.so` sigue `built` y `libunwind.so.8` vuelve a `absent`, donde el cruce con `unguarded-dlopen.sh` lo nombra; ver el bullet de `Tramo siguiente`.)**  Rojo→verde en el teléfono: sin el parche `GATE: FAIL` rc=5 con tres FAIL nombrando las líneas 57/61/63; con él rc=0, los cuatro `guarded` (dos `via load_runtime_library()`) y `patches_applied=23`.  Dos notas honestas: el zram **no** tuvo efecto (`modprobe zram` → `Exec format error`, 3798, rc=1 tolerado; el swap siguió siendo el `/swapfile` de 3 G del runner) y el paso `Report what stopped the build` se cayó a sí mismo (rc=1: `grep -h '^julia pid='` sin coincidencias bajo el `-e` del runner —el medidor nunca vio un proceso `julia`—), ya corregido con `|| true` y respuesta explícita |

| 37886407453 | 04:59→05:01 (2 min 24 s, **sin tocar `make`**) | el gate pasó 24 parches y **falló en el runner**: `left absent libopenlibm.so.4` (1744), `unguarded libopenlibm.so.4 stdlib/OpenLibm_jll/src/OpenLibm_jll.jl:28` (1967), `FAIL … is loaded without a guard` (2106), `patches_applied=24 … sonames=1`, `GATE: FAIL` (2420-2421) → `build` y `bundle`/`publish` `skipped`.  En el teléfono el mismo gate estaba `GATE: PASS` con `native libopenlibm.so.4` | dos cosas a la vez, y la segunda es la que costó el run.  (a) El muro es real: la receta fija `USE_SYSTEM_LIBM := 1` y `deps/Makefile:89-91` sólo construye openlibm si **ambas** `USE_SYSTEM_OPENLIBM` y `USE_SYSTEM_LIBM` valen 0, así que `DEPLIBS` no lo incluye (medido idéntico en los dos árboles) y `Make.inc:1321-1324` enlaza contra `-lm`; el stub *dummy* de upstream pide `libopenlibm.so.4` (`OpenLibm_jll.jl:24`) y lo `dlopen`ea sin guarda en `__init__` (`:28`), y el módulo está en `INDEPENDENT_STDLIBS` (`stdlib/stdlib.mk:12`) → habría abortado el precompile de `pkgimage.mk:28`, igual que `LibUnwind_jll`.  (b) El **gate local no podía verlo**: `native`/`absent` se pregunta al prefijo del host que ejecuta `soname-aliases.sh`, y en el teléfono `libopenlibm.so.4` es un fichero dejado por el `julia 1.12.6-1` publicado (`pacman -Qo`), o sea por el paquete que este build reconstruye.  La nota de 37859841658 había llamado inocua esa divergencia con un razonamiento equivocado (`USE_SYSTEM_OPENLIBM` no es la flag que manda) | (a) `packages/julia/stdlib-OpenLibm_jll.jl.patch`: guarda `throw_error = false` + `return` si responde `nothing`, misma forma que `stdlib-LibUnwind_jll.jl.patch`; descartado `USE_SYSTEM_LIBM := 0` (compilar openlibm para bionic por un módulo que nadie usa) y descartado enlazar el nombre a `$PREFIX/lib/libm.so` (otra librería respondiendo por un nombre ajeno).  (b) `rehearse-recipe.sh` pregunta ahora a una copia de `$PREFIX/lib` **sin los ficheros que posee el paquete que se construye** (`pacman -Ql`/`dpkg -L` + `cp -as`; si el paquete no está instalado o no hay gestor, no quita nada y lo dice).  Rojo→verde medido aquí con el prefijo modelado: sin el parche `absent` + `unguarded …:28`; con él `guarded …:33`, `patches_applied=25`, `sonames=0`, `GATE: PASS` (`rehearse-openlibm2.log`).  Único `native` local de dueño `julia`: ver el bullet de `Tramo siguiente` |

| 37891178350 | 05:59→07:02 (~1 h 3 min de build: 06:01→07:02:14Z) | **el precompile de stdlibs sale entero y el muro se mueve a `make install`**: `JULIA stdlib/release.image` (13049, 06:59:13Z) y tras él las stdlibs con sus dos configuraciones —`✓ OpenLibm_jll`, `✓ CompilerSupportLibraries_jll`, `✓ Pkg` en 117 537 ms, `✓ Test`— sin un solo `Failed to precompile`; `FieldError` 0 veces, `dlpath(::Nothing)` 0 veces.  El abort es `make[2]: *** [Makefile:47: html] Error 1` ← `make[1]: *** [Makefile:125: docs] Error 2` ← `make: *** [Makefile:66: …/doc/_build/html/en/index.html] Error 2` (14282-14285) con `RequestError: Could not resolve host: pkg.julialang.org` (14272) y `GitError(… failed to resolve address for github.com)` (14278), `build rc=2` | la hipótesis declarada —los tres stubs que cargan librerías inexistentes— **se confirmó y se cerró**: esto ya no es la recipe fallando en el port sino en lo que la recipe le pide a make.  `install:` (línea 312 del `Makefile` de Julia) tiene por prerequisito `$(BUILDROOT)/doc/_build/html/en/index.html`, y la regla de ese fichero (línea 65, *"Build the HTML docs (skipped if already exists, notably in tarballs)"*) recursiona a `docs` → `doc/Makefile:47 html` → `doc/make.jl`, que instancia un entorno suyo contra el registro General: red y versiones que esta recipe no fija.  Y no es "el runner no tiene red": **dos minutos antes** ese mismo paso bajó 2 124 kB con `curl` (UnicodeData.txt, el `deps` de `doc/Makefile`, 14258-14265).  Lo que falla es la resolución de nombres dentro de bionic para hosts que publican AAAA, el síntoma exacto que `probe-ondevice-builder.yml:104` ya documentó para `apt` ("No address associated with hostname") y que allí se cerró con `Acquire::ForceIPv4` | Parche nuevo `packages/julia/Makefile.patch`: `install` deja de pedir los docs y su `cp -R -L $(BUILDROOT)/doc/_build/html` pasa a ser tolerante (`-`), que es la forma en que el propio Makefile ya soporta "docs no construidos" y deja `make docs` intacto para quien sí los quiera.  **Gate nuevo, discrimina**: la sección `goals and their prerequisites` lee de la recipe los objetivos que entrega a make (derivado: `goals      install`), pregunta al Makefile **ya parcheado** qué prerequisitos tienen y qué regla los construye, y vuelve FAIL si alguno sale de `$(MAKE) docs`; exige además que toda copia de `doc/_build` dentro de una receta esté tolerada.  Rojo→verde medido aquí: sin el parche `FAIL  $(BUILDROOT)/doc/_build/html/en/index.html is built by \`make docs\`, so install would need the network`, `goals=1`, `GATE: FAIL` rc=5 (`rehearse-docs-red.log`); con él `OK    Makefile:413 copies the docs tree tolerantly`, `patches_applied=26`, `goals=0`, `GATE: PASS` (`rehearse-docs-green2.log`).  Gate entero sobre el árbol ya commiteado, 2026-10-09 ~08:20 UTC: `patches_applied=26 patch_failures=0 goals=0 … sonames=0`, `GATE: PASS` (`$PREFIX/tmp/rehearse-final-20261009.log`).  Consecuencia declarada: **el `.deb` no traerá HTML docs**, a diferencia del `julia 1.12.6-1` publicado (`pacman -Ql julia` → `share/doc/julia/html/en/…`) |
| 37904805726 | 08:24:57→09:28:25Z (~63 min) | **`make -j1 install` termina por primera vez en la historia del port** y el job muere cinco segundos después con `ERROR: libLLVM-18jl.so lacks the JL_LLVM_18.1 symbol version` (19192), `build rc=1` (19195), `total 0` (19196) y Publish/bundle `skipped`: **no hay `.deb`**.  Del install: patchelf de `libjulia-internal.so`, `libjulia-codegen.so` y `libLLVM.so` (19117-19128) y el `stringreplace` de `libjulia.so.1.12.6` (19130) ejecutados; el bucle de libs privadas (18970) solo reportó `cp: cannot stat` en `libunwind` (18997), o sea `libLLVM-18jl.so` **sí** pasó a `$PREFIX/lib/julia`.  Gate en el runner: `patches_applied=26 goals=0 … GATE: PASS`; la hipótesis declarada (install sin docs) **confirmada** | Ni la LLVM ni el build: **la aserción de la receta, falsa por la forma del shell**.  `build-package.sh:21` es `set -euo pipefail` y el hook corre en ese shell, así que `readelf -V f 2>/dev/null` \| `grep -q PAT` no prueba nada sobre `f`, compite con él: `grep -q` sale en el primer match (línea 85 de la salida), `readelf` aún está escribiendo sus 35 056 entradas de `.gnu.version` y recibe SIGPIPE, pipefail propaga **141** y el `||` lo lee como "ausente".  Medido aquí contra la `libLLVM-18jl.so` del paquete publicado (`→ libLLVM.so.18.1jl`, con su `Name: JL_LLVM_18.1`): la tubería vieja da `rc=141`; sin pipefail el mismo patrón matchea.  Y el `2>/dev/null` era justo lo que impedía distinguir "no llegó el fichero" de "llegó sin symver" | `packages/julia/build.sh`: capturar (`_vers=$(readelf -V … 2>&1 \|\| true)`) y decidir con `case`; las tres ramas verificadas aquí bajo `set -euo pipefail` —buena: pasa; sin symver: aborta; ausente: aborta nombrando el fichero— (`$PREFIX/tmp/pipetest.sh`).  La misma forma estaba en **Inspect the artifact** (`set -euo pipefail`): un `grep -q` alimentado por tubería se lee como "ausente" cuando le da SIGPIPE, o sea un TEXTREL o un `libLLVM-21` reales habrían pasado **en silencio**, y `readelf -V` \| `grep -c` \| `sed` abortaba el reporte con recuento 0; los tres pasaron a output capturado + `case`.  Gate nuevo `pipes into grep -q` (`rehearse-recipe.sh:187-223`): une continuaciones `\`, ignora líneas de comentario (el gate se pilló a sí mismo citando el patrón —primer intento `pipes=2` FAIL, corregido `pipes=0` PASS—) y vuelve FAIL ante cualquier grep -q alimentado por tubería en la receta o en un workflow.  Rojo→verde del detector: sobre `git show HEAD:packages/julia/build.sh` señala la línea 234 (el bug real); sobre los ficheros corregidos, limpio |
| 37919869465 | 10:48:39→11:52:55Z (~62 min de build: 10:52:26→11:52:51Z) | **`make -j1 install` sin docs sale entero y el empaquetado arranca por primera vez**: `pre_massage` poda el árbol al footprint de Julia y `termux-elf-cleaner` reemplaza los `DF_1_*` en `bin/julia`, `libexec/julia/{lld,dsymutil}`, `lib/libjulia.so.1.12.6` y los dos `libjulia-*` (19448-19453).  El run muere en el chequeo NDK#1614 de `termux_step_massage`: `ERROR: ./share/julia/compiled/v1.12/<Mod>/<hash>.so contains undefined symbols:` con `NOTYPE  GLOBAL DEFAULT   UND memset/memcpy/memmove/sigsetjmp` (32 ficheros, 19620-19690), `INFO: Found 32 ELF files with undefined symbols after exclusion` (19690), `ERROR: Refer above` (19692), `build rc=1` (19693), `total 0` (19694) → sin `.deb`; `bundle`/`publish` `skipped`.  Gate en el runner: `patches_applied=26 goals=0 pipes=0 … GATE: PASS` | **falso positivo del chequeo, no del port**: los 32 son **pkgimages** (`share/julia/compiled/v1.12/*/*.so`) que emite el **JIT de Julia**, no el toolchain C, y por eso sus llamadas a libc quedan `NOTYPE ... UND` en vez de `FUNC ... UND memset@LIBC`; `termux_step_massage` las lee como irresolubles (`termux/termux-packages#9944`) aunque el proceso Julia las resuelve al `dlopen`ear cada pkgimage (el ámbito global incluye libc).  Medido en el dispositivo: `lib/julia/sys.so`, `libjulia-internal.so` y `lib/libjulia.so.1.12.6` traen `memset@LIBC` y/o tipo `FUNC`, así que el patrón `NOTYPE ... UND` no las toca — la lista flagueada es **solo** el cache compilado, ningún `lib/julia/**` ni `bin/julia` | `packages/julia/build.sh`: `TERMUX_PKG_UNDEF_SYMBOLS_FILES` declara `./share/julia/compiled/*/*/*.so` como "puede tener indefinidos", el mismo mecanismo que usa `termux-user-repository/tur-on-device/julia`, y acotado a lo medido en vez del superconjunto de TUR (añadir `sys.so`/`libjulia-*` taparía un indefinido real de esas capas).  Match de `termux_step_massage` reproducido localmente (`[[ "$file" == $pattern ]]`): excluye los pkgimages y deja pasar `bin/julia`, `libexec/julia/lld`, `lib/julia/sys.so` y `libjulia-internal.so`.  Gate local: `patches_applied=26 patch_failures=0 … sonames=0`, `GATE: PASS` |
| 37930497581 | 12:30:35→13:44:07Z (~62 min) | **el job `build` da `success` por primera vez: el `.deb` se produce y `Inspect the artifact` lo acepta** (artefacto `julia-deb`, 84 648 115 B, `Upload the artifact` success).  El run falla en el job **Repackage for pacman and bundle**: `make-pacman-pkg.sh` corre, imprime `[make-pacman-pkg] incoming/julia_1.12.6_aarch64.deb -> bundle/julia-1.12.6-0-aarch64.pkg.tar.xz` y su `ls -lh` ve 81M, pero el paso siguiente muere con `tar: julia-*.pkg.tar.xz: Cannot stat: No such file or directory`, `##[error]Process completed with exit code 2` (20246-20248).  `Publish` `skipped` | **bug de ruta relativa en el conversor, no del build**: `scripts/make-pacman-pkg.sh` resolvía `$OUTPUT_DIR` **después** de `cd "$PAYLOAD"`, así que el `bundle` relativo del workflow se creaba y escribía dentro de `$WORK` (el temp de `dpkg-deb -x`), y el `trap 'rm -rf "$WORK"' EXIT` borraba el `.pkg.tar.xz` al salir: el script salía rc=0 y el fichero que `ls` listaba ya no existía cuando el `tar` del paso siguiente corría.  Reproducido en el teléfono con un `.deb` sintético (`dpkg-deb -b`): con `OUTPUT_DIR=bundle` el `.pkg` aparece bajo `$WORK/pkg/bundle/` y el `bundle/` del cwd solo tiene el `.deb` | `scripts/make-pacman-pkg.sh`: `mkdir -p "$OUTPUT_DIR"` + `OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"` antes de cualquier `cd`, y se quita el `mkdir -p "$OUTPUT_DIR"` tardío.  Rojo→verde local con el escenario exacto del job: sin el fix el `bundle/` no recibe el `.pkg`; con él el `.deb` **real** de este run (84 622 276 B, descargado del artefacto) produce `julia-1.12.6-0-aarch64.pkg.tar.xz` (82M) y el `tar.gz` del bundle (163M), `sha256sum -c SHA256SUMS.txt` OK, y el payload del `.deb` y del `.pkg.tar.xz` es idéntico (diff de `find` excluyendo `.PKGINFO`/`.BUILDINFO`/`.MTREE`), con `.PKGINFO` correcto (`pkgver = 1.12.6-0`, `size = 550268348`, las 13 dependencias) |

Hallazgo estático que no costó un run (medido antes de pushear, 2026-10-09
~03:10 UTC): el parche `_jll` de libblastrampoline pedía la librería **solo** en
`$PREFIX/lib/julia` con `error()` duro, y en el árbol de build esa ruta no existe.
`deps/blastrampoline.mk` instala con `DESTDIR=` en un staging que `staged-install`
(`deps/tools/common.mk:159`) untarrea sobre `$(build_prefix)`, así que durante el
build la librería vive en `$(build_shlibdir)` = `usr/lib` (`usr/lib/libblastrampoline.so{,.5,.5.15.0}`);
`make install` la copia después a `$(private_libdir)` porque `Makefile:223`
(`JL_PRIVATE_LIBS-$(USE_SYSTEM_LIBBLASTRAMPOLINE) += libblastrampoline`) la
clasifica de privada y la receta fija `USE_SYSTEM_LIBBLASTRAMPOLINE := 0`
(`build.sh:122`).  Y `base/Makefile:249` (`symlink_system_library,…,libblastrampoline`)
**solo** se añade cuando `USE_SYSTEM_$1 != 0`, así que tampoco existía
`usr/lib/julia/libblastrampoline.so.5` que buscar.  Habría matado el precompile en
el primer `__init__` de una stdlib, justo el tramo que este port necesita medir.
Fix: `stdlib-libblastrampoline_jll.jl.patch` intenta los tres candidatos (privada
del árbol, privada instalada, nombre desnudo para que decida el `RUNPATH`) y solo
`error()` si ninguno carga; el mismo motivo cualificó `Base.@warn` ahí y en
`stdlib-OpenBLAS_jll.jl.patch`, porque esos stubs son `baremodule` y `@warn` no
está importado sin `using Base`.  `soname-aliases.sh` llevaba un comentario que
afirmaba que las librerías construidas por uno mismo "aparecen en `usr/lib/julia`":
eso es falso en el árbol de build y se corrigió para que el helper no vuelva a
inducir a error a nadie.


Ruido conocido, presente en todo log de este runner: `WARNING: linker: Warning: failed to find generated
linker configuration from "/linkerconfig/ld.config.txt"`,
`__bionic_open_tzdata: …`, `bionic-icu: couldn't open libicu.so`,
`expr: syntax error: unexpected argument 'Warning:'` (el anterior se cuela en
una sustitución de comando de `configure`; autoconf cae a su default y sigue),
y `Warning: git information unavailable`.  NO es ruido `error: linker cannot load
itself`: ese era la causa de 37811196090, y aparecerá igual en todo proceso que
pida `dlopen` del linker del runner.

### El primer JLL bionic: FFTW (2026-10-11)

`FFTW_jll` era el único `needs-jll` del seed clasificado: el artefacto oficial es glibc (no
carga: `libm.so.6`) y el `fftw` de Termux usa el layout de upstream (threads en
`libfftw3_threads.so`, sin codelets NEON) mientras el JLL y su consumidor esperan el layout
oficial (threads fusionado en `libfftw3`).

`scripts/build-fftw-bionic.sh` + `.github/workflows/build-bionic-artifact.yml` (separado a
propósito: minutos en vez de una hora, y no toca `packages/julia/**`, así que no puede
invalidar la caché del artefacto de julia) construyen la librería nativa con el clang
bionic y la empaquetan como el oficial:

- dos pasadas de configure (fftw construye **una precisión por vez**): `--enable-shared
  --disable-static --enable-threads --with-combined-threads --enable-neon --disable-fortran`,
  la segunda con `--enable-float`;
- el layout se arma a mano porque **libtool ignora `-version-info` en este host** (su
  `config.guess` no conoce el triplete Android; medido: el `.la` salió
  `library_names='libfftw3.so libfftw3.so'` aunque el Makefile tenía
  `SHARED_VERSION_INFO = 10:11:7`): archivo real `.so.3.7.11`, `patchelf --set-soname
  libfftw3.so.3` y los dos symlinks;
- el test de aceptación no es "compiló": un programa bionic que carga la librería **por
  soname**, llama `fftw_init_threads()`, pone 2 threads y hace una DFT — las tres cosas que
  FFTW.jl hace y que fallaban.

Medido en el dispositivo, con el artefacto instalado y el artefacto glibc **apartado del
depot**:

```
libfftw3_path = .../fftw-bionic/lib/libfftw3.so
fft/ifft ok = true   rfft ok = true   FFTW.get_num_threads() = 2
depot: sin descarga
```

y el test en C: `dc[1] = -4.000 9.657` (el binomio 1 de la DFT de 0..7).

Publicado y verificado con el **artefacto publicado**, no con el build a mano (run
`38153266624`, release `fftw-bionic`): 1.555.734 B, sha256
`3c3e8f5081a111befb7f68d46e9aa1f8dd8168cde43d35f64bb62a4918907ec0`.  Bajado en el teléfono,
verificado, instalado en `~/.local/opt/fftw-bionic` y vuelto a medir: `libfftw3_path` y
`libfftw3f_path` apuntan ahí, `fft/ifft`, `rfft`, `plan/apply` y `dct/idct` dan correcto, y el
depot queda con solo `Overrides.toml` — o sea, **no bajó nada**.  El workflow tarda ~4 min
(dos pasadas de configure de ~2 min) y publica el tarball con su `.sha256`.

El workflow que lo construye es ahora **uno solo para los tres artefactos**:
`build-bionic-artifact.yml` con un input `recipe` (fftw, lerc, gettext-runtime) resuelto en un
paso que mapea script, directorio de salida, tag y nota de release, con concurrencia **por
receta** (un dispatch de lerc no cancela un fftw en curso) y sin tocar `packages/julia/**`.
`scripts/build-lerc-bionic.sh` (Esri LERC 4.2.0, sha256 `a1fb593e…`) y
`scripts/build-gettext-runtime-bionic.sh` (gettext 1.0, sha256 `85d99b79…`) se sumaron al de
FFTW, cada uno con su test de aceptación: LERC hace un round trip por la API C y gettext-runtime
llama `gettext`/`dgettext` desde un programa bionic.  Las tres releases están publicadas
(`fftw-bionic`, `lerc-bionic`, `gettext-runtime-bionic`) y las tres se verificaron **bajándolas
al dispositivo**.

Dos trampas nuevas del entorno del runner, las dos de la primera corrida del workflow
generalizado: cmake agarra el **ninja del host** (`/usr/local/bin/ninja`, glibc) y muere con el
`LD_PRELOAD` bionic (`invalid ELF header`) —el mismo muro que `/bin/sh`, un nivel más abajo—, y
el prefijo del CI no tiene `gettext`, así que los symlinks del dir compuesto colgaban (el input
`packages` de la acción, pedido desde un paso de resolución que ahora corre **antes** de
materializar el prefijo, lo resuelve).

Antes fallaron tres corridas, todas por el entorno del runner y ninguna por el build (las tres
quedaron en `AGENTS.md`): normalizar el outdir antes de crearlo, el `/bin/sh` glibc con el
`LD_PRELOAD` bionic (*invalid ELF header*, rc=127), y la caché del tarball recomputada tras el
re-exec —que la hacía re-bajar usando el curl del host ya con el preload—; más un `tar | head`
bajo `pipefail` que mató una corrida **después** de construir y subir el artefacto.

Lo que **no** tiene: los wrappers Fortran (`dfftw_*`/`sfftw_*`), que fftw genera con un
compilador Fortran y este entorno no tiene.  Son los 102 símbolos que el clasificador
reporta como único gap contra el artefacto oficial, y ningún consumidor de Julia los usa
(FFTW.jl va por el API C).

### El lado del consumo: `Pkg` honra los overrides por UUID+nombre (2026-10-11)

Con el override **por hash** un JLL se resuelve contra la librería bionic del sistema sin
bajar su artefacto glibc.  El problema es que ese hash cambia con cada versión del JLL, así
que no se puede publicar una vez.  La forma **estable** (UUID+nombre) **no** evitaba la
descarga, y la causa está en el código de `Pkg`:

`Pkg/src/Operations.jl:download_artifacts()` recorre el manifest y guarda **solo la ruta**
(`pkg_roots::Vector{String}`), así que al llamar `collect_artifacts(pkg_root)` →
`Artifacts.select_downloadable_artifacts(artifacts_toml; platform, include_lazy)` **se
pierde el uuid**: `process_overrides()` nunca corre, no se genera la entrada de hash, y
`ensure_artifact_installed()` ve `artifact_exists(hash) == false` → baja.

Medido en el dispositivo, A/B con el mismo override y el mismo JLL (`libpng_jll`, con el
artefacto apartado del depot con `mv`):

| | resultado |
|---|---|
| `Pkg` original + `[uuid]` / `libpng = "…/usr"` | `Installing 1 artifacts` / `Installed artifact libpng 316.6 KiB` → **bajó** |
| `Pkg` parcheado, mismo override | **no bajó** |

`packages/julia/patches/Pkg-Operations.jl.patch` pasa el `pkg_uuid` a `collect_artifacts`
y de ahí a `select_downloadable_artifacts`, y guarda el uuid junto a la raíz.  Verificado:
aplica con el comando exacto de la receta, el archivo parcheado **parsea** (`Meta.parseall`)
y el `Pkg` parcheado resuelve el override.

**El build lo cazó, y por una razón de entorno** (run `38130225817`, 58 min): el parche
aplicó (`patching file Pkg/src/Operations.jl`) y el chequeo falló con

```
ERROR: Unable to load dependent library /data/data/com.termux/files/usr/lib/julia/libm.so
ERROR: the patched Pkg does not run
```

porque el paso corre la **julia instalada** en el runner, cuyo prefijo no tiene el `libm.so`
que en el teléfono pone el bootstrap (el mismo muro que el paso de juliac del workflow ya
resolvía).  El paso ahora crea el nombre, corre el chequeo y **lo quita**, así el payload
queda como el de upstream.  Fail-closed: el build se detuvo en vez de publicar un `Pkg`
roto.

**Dónde se aplica y por qué no es un `*.patch` del nivel superior**: `Pkg` es un
**submodule** — el tarball de la release trae solo `stdlib/Pkg.version` — así que cuando
`termux_step_patch_package()` corre **no hay archivo que parchear** (medido: `can't find
file to patch`).  Se aplica en `termux_step_post_make_install`, sobre la copia instalada
(que es lo que se shipa), y después corre `julia -e 'using Pkg; Pkg.activate(mktempdir())'`:
si el parche rompió algo el **build falla** en vez de publicar, y la caché precompilada que
lleva el paquete no queda vieja.  El gate local no rehereza `post_make_install`, así que
este paso se verifica en el build; el conteo del nivel superior sigue en 26 y el gate sigue
`PASS`.

### Un stall, dos bugs de chequeo y el costo de verificarlos (2026-10-11)

Tres runs seguidos para publicar un launcher que ya funcionaba, y la lección no está en
la receta sino en **cuánto cuesta que falle un test**.

**El stall fue del runner, no del build.**  El run `38105032022` clavó `Build the
package` más de dos horas con el build ya compilado.  El `build.log` que se sube al
cancelar (5,4 MB) termina en la **precompilación de stdlibs**: 106 pkgimages y ahí se
corta.  Comparando con un build verde, los dos únicos que faltan son `REPL -O3` y
`Pkg → REPLExt -O3` - o sea, se colgó en REPL, el más pesado (su hermana tardó 69,8 s).
Los seis builds completos del workflow tardan **57,0 / 58,3 / 58,4 / 59,8 / 61,0 /
62,2 min** (spread ±5%, mismo pool de 4 vCPU / 15,9 GB / 3 GB de zram), y el run
`38115541330` completó **la misma receta** en 62 min: la receta no es lo que se cuelga.
El sampler tomó **578 muestras** y midió `lowest MemAvailable = 8.976.276 kB` (~9 GB
libres) y `no OOM line in dmesg`: nada de memoria, el workload quedó idle.

**Dos bugs míos costaron dos builds de 60 min**, los dos en pasos *de verificación*, no
en el artefacto:

| run | qué pasó | causa |
|---|---|---|
| `38101288622` | build ✅ + inspección ✅, perdió la caché | mi paso de juliac falló por `TERMUX_PREFIX` (variable que no existe ahí) **y el `Save the artifact cache` estaba después del chequeo** |
| `38115541330` | build ✅ (62 min) + inspección ✅, falló a los 2 s | `dpkg-deb -x "$DEB" /` → `tar: .: Cannot utime: Operation not permitted`.  En el teléfono el mismo tar responde `tar: /: Cannot open: Permission denied`: la opinión de tar sobre la raíz de extracción no la da ninguno de los dos entornos |

Lo que quedó, y es lo que evita que vuelva a pasar:

- **La caché se guarda entre la inspección y el chequeo de juliac.**  La inspección es
  la guarda fail-closed sobre el payload (lo que hace que valga la pena cachear); el
  chequeo de juliac es un contrato de *comportamiento* que además corre con caché, así
  que un bug suyo no puede tirar el build que estaba verificando.  Un chequeo en rojo
  sigue bloqueando la publicación (el job publish depende de éste).
- **El chequeo ya no extrae nada.**  En un build completo `make install` dejó julia en
  el prefijo; en un cache hit el reempaquetado copia el payload desde el árbol que ya
  tenía desempacado (`cp -a "$W/$P/." "$PREFIX/"`).  Verificado en el teléfono corriendo
  el texto exacto de los dos pasos del YAML: rc=0 y `juliac --trim=safe built a 1627000
  byte binary and it ran`.
- **El sampler nombra al culpable.**  Nunca pudo decir qué proceso se colgó: `pgrep -x
  julia` no matcheó nada en 578 muestras y la última muestra no tiene ni salida de `ps`,
  mientras que en el teléfono ambos responden bien.  Ahora lee `/proc/<pid>/stat` directo
  y anota `utime+stime`, que es lo que separa un **spin** (el número crece con el
  intervalo de muestreo) de una **espera** (no se mueve).  Verificado: `comm` y `rss_kb`
  coinciden con `ps`, y un busy loop de 3 s va de 95 a 269 ticks.
- **`Upload the artifact` es `always()`** con `if-no-files-found: warn`: el `.deb` de un
  run fallido es justo lo que hay que mirar, y se perdió dos veces con el run.
- **El chequeo le da al prefijo el `libm.so` que el bootstrap le da al teléfono.**  Un
  prefijo armado solo con `.deb` no tiene `$PREFIX/lib/libm.so -> /system/lib64/libm.so`
  ni el `/linkerconfig/ld.config.txt` que en el teléfono responde `libm.so` por nombre, y
  `libjulia.so` pide `julia/libm.so`: en el runner el artefacto no arranca
  (`ERROR: Unable to load dependent library .../lib/julia/libm.so`, run `38119700706`).
  Los `probe-*` ya lo hacían, por el mismo motivo y con la misma guarda.

### Tramo siguiente (`sys-o.a` + precompile): riesgos ya medidos

> **Cerrado el 2026-10-09.**  `sysbase-o.a` y `sys-o.a` se emiten (37876520515,
> líneas 16389 y 16608) y el precompile de `pkgimage.mk:28` pasa de las tres
> stdlibs que cargaban librerías inexistentes (37891178350: `stdlib/release.image`
> + `✓ Pkg`, sin `Failed to precompile`, `FieldError` ni `dlpath(::Nothing)`).  El
> frontier se movió a `make install` y el empaquetado; el muro medido allí fue la
> construcción de los docs HTML (fila 37891178350 arriba) y lo levanta
> `packages/julia/Makefile.patch`.  Los bullets siguientes se quedan como están
> porque son la evidencia de riesgos ya resueltos, no una predicción.

- **`RTLD_DEEPBIND` no rompe nada.** `contrib/generate_precompile.jl:231` hace
  `dlopen("libjulia", RTLD_LAZY | RTLD_DEEPBIND)` y `base/libdl.jl:30` define
  `RTLD_DEEPBIND = 0x40` como constante hardcodeada, así que parecía un abort
  seguro: medido en el teléfono (2026-10-08 ~22:20 UTC), `dlopen("libz.so",
  RTLD_LAZY|0x40)` sobre la libc devuelve `invalid flags to dlopen: 41`. Pero el
  `dlopen` de Julia no pasa la bandera cruda: `src/dlload.c:210` la envuelve en
  `#if defined(RTLD_DEEPBIND)` y bionic **no** la define (probe con
  `#ifdef`: `RTLD_NODELETE` sí, `RTLD_DEEPBIND`/`RTLD_FIRST` no), así que
  `jl_dlopen` la descarta y `default_rtld_flags = RTLD_LAZY|RTLD_DEEPBIND`
  (`base/libdl.jl:49`) es inofensivo en Android. La falla solo aparece al
  llamar a la libc directamente, que es lo que sondeé primero.
- **Las stdlibs externas ya se bajaron bien en CI.** 15 de las 66 entradas de
  `stdlib/` son ficheros `*.version` (`Pkg`, `LinearAlgebra`, `SparseArrays`,
  `Distributed`, `LibCURL`, `StyledStrings`, …) que `deps/tools/stdlib-external.mk`
  descarga de `api.github.com/repos/…/tarball/$SHA`. En 37841320064 el log no
  tiene ni una línea de `Pkg` (GitHub omitió la ventana 21:25→21:33), pero
  `Makefile:113` hace a `julia-stdlib` prerequisito de `julia-sysimg-release` y
  el recipe de ese target fue el que corrió `sysimage.mk`, así que la descarga
  terminó con éxito: el límite de tasa anónimo de `api.github.com` no es un
  bloqueo observado.

- **La derivación de `built` pregunta a make desde 2026-10-08 ~22:40 UTC.**  La
  lista a mano que decidía `built` (`built_by_us="libblastrampoline libLLVM"`) ya no
  existe: `soname-aliases.sh` lee dos grafías de `deps/*.mk`
  (`libNAME.$(SHLIB_EXT)` en una regla, `$(SRCCACHE)/NAME-$(VER)` para un dep cuyo
  install es el `make install` de upstream) y descarta el fichero entero cuando su
  `stem` es un dep que `$(DEP_LIBS)` no incluye.  Medido sobre el árbol configurado:
  `DEPLIBS=JuliaSyntax blastrampoline libuv dsfmt llvm utf8proc terminfo libwhich`,
  y la tabla del gate lista 22 `dep off` (entre ellos `csl` y `unwind`) y
  `built names = libblastrampoline libdsfmt libuv`.  Efecto sobre los veredictos:
  `libdSFMT.so` pasó de `absent` a `built here` — confirmando lo que esa nota
  describía como límite del helper — y `libunwind.so.8` pasó de `built here` a
  `absent`, que es el punto del bullet siguiente.  Boundary que queda: un nombre que
  un dep recibe de un tarball con paquete de nombre distinto sigue cayendo en
  `absent`; lo decide el cruce con `scripts/unguarded-dlopen.sh`.

- **`libunwind.so.8` era un muro que el gate tapaba; ahora lo nombra y está
  guardado.**  Con la derivación corregida el nombre cae en `absent` y el cruce marca
  `unguarded libunwind.so.8 stdlib/LibUnwind_jll/src/LibUnwind_jll.jl:25` — el
  `dlopen(libunwind)` sin `throw_error`, dentro de
  `@static if Sys.islinux() || Sys.isfreebsd()`, rama que se compila aquí porque el
  triplet que empotramos es `aarch64-linux-gnu…`.  El fix es la guarda en la capa
  productora: `packages/julia/stdlib-LibUnwind_jll.jl.patch`
  (`dlopen(…; throw_error = false)` + `return` si responde `nothing`, dejando
  `libunwind_handle`/`libunwind_path` en los defaults que el propio stub declara).
  Descartado el `DISABLE_LIBUNWIND := 0` que proponía la nota anterior: compilar
  libunwind para bionic es un cambio de alcance mayor, la receta lo apaga a
  propósito porque aarch64 usa el cambio de pila propio de Julia
  (`build.sh:124-126`), y nada depende del módulo — medido: `LibUnwind` solo aparece
  en su propio `Project.toml`, en `stdlib/Project.toml:25` y `stdlib/stdlib.mk:10`,
  que lo instalan pero no lo cargan.  Corrección a lo afirmado sobre
  `LLVMLibUnwind_jll`: su `dlopen` está bajo `@static if Sys.isapple()` (`:24`), así
  que en Linux nunca corre y **no** es muro; su literal `"libunwind"` además no
  lleva extensión y cae fuera de la derivación (boundary declarado en
  `soname-aliases.sh:15-19`).  Rojo→verde demostrado en el gate: sin el parche
  `patches_applied=23 … sonames=1` con
  `FAIL  libunwind.so.8 is loaded without a guard at stdlib/LibUnwind_jll/src/LibUnwind_jll.jl:25`
  y `GATE: FAIL` (`rehearse-unwind-red.log`); con él `patches_applied=24`,
  `sonames=0`, `guarded libunwind.so.8 …:31` y `GATE: PASS`
  (`rehearse-unwind.log`, 2026-10-08 ~22:55 UTC).

- **`libopenlibm.so.4`: el muro que el teléfono no podía ver.**  El run
  `37886407453` (creado 04:59:04Z, `GATE: FAIL` a las 05:01:25Z, 2 min 24 s, job
  `build` `skipped`) falló en el runner con
  `FAIL  libopenlibm.so.4 is loaded without a guard at stdlib/OpenLibm_jll/src/OpenLibm_jll.jl:28`
  y `sonames=1`, mientras el mismo gate con los mismos 24 parches daba `GATE: PASS`
  aquí.  La diferencia no estaba en la receta ni en la respuesta de make —los dos
  árboles contestaron el mismo `DEPLIBS=JuliaSyntax blastrampoline libuv dsfmt llvm
  utf8proc terminfo libwhich` y las mismas 22 filas `dep off`—: estaba en **el
  prefijo donde corre el helper**.  `$PREFIX/lib/libopenlibm.so.4` existe en el
  teléfono y `pacman -Qo` lo atribuye a `julia 1.12.6-1`, el paquete publicado que
  este port reconstruye, así que el veredicto local (`native`) respondía a una
  pregunta que el build real no tiene quién le conteste.  Y la pregunta correcta la
  dicen las tres capas: la receta fija `USE_SYSTEM_LIBM := 1` (`build.sh:102`, en
  Termux el `libm` es el de bionic), `deps/Makefile:89-91` sólo añade `openlibm` a
  `DEP_LIBS` cuando **ambas** `USE_SYSTEM_OPENLIBM` y `USE_SYSTEM_LIBM` valen 0
  (medido: `dep off openlibm`), `Make.inc:1321-1324` enlaza Julia contra `-lm`, y
  `stdlib/OpenLibm_jll/src/OpenLibm_jll.jl:24` escribe `libopenlibm.so.4` para la
  rama linux que `:28` `dlopen`ea **sin guarda** en `__init__` — un módulo que está
  en `INDEPENDENT_STDLIBS` (`stdlib/stdlib.mk:12`), o sea que se precompila bajo
  `pkgimage.mk:28`.  Nada lo usa: medido, `OpenLibm_jll` sólo aparece en su propio
  `Project.toml`, en `stdlib/Project.toml:35` y en esa lista de instalación.
- Fix en la capa productora, con la misma forma que libunwind:
  `packages/julia/stdlib-OpenLibm_jll.jl.patch` (`dlopen(…; throw_error = false)` +
  `return` si responde `nothing`, dejando `libopenlibm_handle`/`libopenlibm_path` en
  los defaults que el propio stub declara).  Descartado `USE_SYSTEM_LIBM := 0`:
  pondría a compilar openlibm para bionic —otro `unit` de build cuya portabilidad
  aquí no está medida— para dar de comer a un módulo que nadie carga, y contradice el
  motivo por el que la receta eligió el `libm` del sistema.  Descartado enlazar el
  nombre a `$PREFIX/lib/libm.so` (existe: symlink a `/system/lib64/libm.so`), porque
  haría que una librería distinta responda por un nombre que no es el suyo.
- **Fidelidad del gate, que es lo que había que cerrar de verdad.**  Un `native`
  dado por el paquete que se está reconstruyendo no es evidencia de nada, así que
  `rehearse-recipe.sh` ya no pregunta al prefijo del dispositivo sino a una copia de
  él **sin los ficheros que posee el paquete que se construye**: `pacman -Ql $PKG`
  (o `dpkg -L`) → `cp -as "$PREFIX/lib"` → se quitan los poseídos.  Si el paquete no
  está instalado, o no hay gestor de paquetes, no se quita nada y el log lo dice,
  porque un filtro silencioso sería un veredicto que nadie puede trazar.
  Discriminación medida: con el filtro el gate local imprime la misma fila que el
  runner (`sysroot … 12 file(s) removed because package julia owns them`,
  `left absent libopenlibm.so.4 … in …/sysroot`) y sobre el árbol **sin** el parche
  el cruce da `unguarded … OpenLibm_jll.jl:28` (rojo, reproducido con un prefijo
  sintético que carece de `libopenlibm*`); con él, `guarded … :33`,
  `patches_applied=25`, `sonames=0`, `GATE: PASS` (`rehearse-openlibm2.log`,
  2026-10-09 ~05:19 UTC).  Comprobado además que este nombre era el **único**
  `native` local cuyo dueño es el paquete reconstruido: los otros ocho (`libklu.so.2`,
  `libldl.so.3`, `librbio.so.4`, `libspqr.so.4`, `libumfpack.so.6`,
  `libsuitesparseconfig.so.7` de `suitesparse`, `libssl.so.3` de `openssl`,
  `libz.so.1` de `zlib`) los tiene también el sysroot del runner, así que no queda
  otra divergencia teléfono/runner de esta clase pendiente.

- **Los 8 `alias` se crean ahora antes de `make`, y en el directorio que lee el
  loader.** El tramo que sigue a `sysbase-o.a` tampoco está medido en Android:
  `sysimage.mk:109-125` produce `sys-o.a` ejecutando `contrib/generate_precompile.jl`,
  que spawnea `$(julia_exepath()) -O0 --trace-compile=… --cpu-target=native` con
  `PARALLEL_PRECOMPILE` y luego `pkgimage.mk` (`stdlibs-cache-%`) y `make install`.
  Cada una de esas etapas abre un `julia` nuevo, así que los nombres versionados que
  los `_jll` del árbol vendido piden (`libcurl.so.4`, `libgit2.so.1.9`,
  `libssh2.so.1`, `libnghttp2.so.14`, `libgmpxx.so.4`, `libpcre2-8.so.0`) tienen que
  existir ya **en `usr/lib` durante el build** (es el `$ORIGIN` de
  `libjulia-internal.so`, §3.7) y en `$PREFIX/lib/julia` una vez instalado; por eso
  el fix se puso en `termux_step_make` y no solo tras install.  `--cpu-target=native`
  es el siguiente candidato a problema si `sys-o.a` falla: es un **literal** de
  `contrib/generate_precompile.jl:360` (medido: `JULIA_CPU_TARGET` no aparece en el
  script, así que el `generic` de la receta solo gobierna la invocación externa de
  `sysimage.mk:118`), y **no se puede medir en este teléfono**: el `julia` de
  referencia aborta antes de evaluar nada (bullet siguiente), así que ningún `-e`
  sobrevive a `--cpu-target`.

- **El propio paquete de Termux corrobora el directorio del árbol instalado.**
  `ls -l $PREFIX/lib/julia` muestra `libgmp.so.10 -> libgmp.so` y
  `libmpfr.so.6 -> libmpfr.so` con la fecha de instalación (08-18 17:43), y
  `pacman -Qo` responde que **los posee `julia 1.12.6-1`**: upstream hace exactamente
  lo que la receta repite tras `make install`, en `$(private_libdir)`, porque allí el
  `RUNPATH` de `libjulia-internal.so` es `$ORIGIN:$ORIGIN/..`.  Lo que **no** trae es
  `libcurl.so.4` (`pacman -Qo`: *no package owns*), así que la asimetría entre los dos
  árboles no es una excentricidad nuestra: es la diferencia entre `$ORIGIN` de build y
  `$ORIGIN` de instalado.

- **El `julia` de referencia instalado en el teléfono no evalúa código (medido
  2026-10-09 ~01:45 UTC).** El paquete `julia 1.12.6-1` de Termux (instalado
  2026-08-18 según `var/log/pacman.log`, `pacman -Qk julia` → 5805 archivos, 0
  faltantes) responde a `julia --version` pero muere en el arranque del resto:
  `julia -e 'exit(3)'` devuelve **rc=1** (el código del usuario nunca corre),
  `julia -e 'open("/…/eval.txt","w")'` no crea el fichero, `--banner=yes` no
  imprime el banner, y lo único que sale son
  `OpenBLAS_jll init failed` / `libblastrampoline_jll init failed` con
  `ArgumentError: cannot convert NULL to string`, más
  `Unable to autodetect symbol suffix of ""` y
  `No loaded BLAS libraries were built with LP64 support.`  No es el entorno de
  este shell: con `LD_LIBRARY_PATH=$PREFIX/lib` exportado el resultado es el mismo
  (`rc=1`), y en Termux el `LD_PRELOAD` de `libtermux-exec` está activo.  El
  mecanismo está identificado y **es el que nuestros parches ya cubren**:
  `libblastrampoline_jll.__init__` llama a `dlpath(handle)`, que va a
  `jl_pathname_for_handle` (`src/sys.c:655`); en la rama Linux esa función hace
  `dlinfo(handle, RTLD_DI_LINKMAP, &map)`, que en Bionic no resuelve, y devuelve
  `NULL` → `unsafe_string(NULL)` → exactamente el `cannot convert NULL to string`
  observado.  Upstream solo define `_OS_LINUX_` en Android
  (`src/support/platform.h:89`, medido sobre el tarball pineado: ni `__ANDROID__`
  en `sys.c` ni rama propia en `dlload.c`), y por eso la receta lleva
  `src-support-platform.h.patch` (define `_OS_ANDROID_`), `src-sys.c.patch` (esa
  rama pasa a `dl_iterate_phdr`, el mismo truco que `termux-libwhich-dlinfo-android.patch`)
  y `stdlib-libblastrampoline_jll.jl.patch` + `stdlib-OpenBLAS_jll.jl.patch` (la
  ruta se calcula desde `Sys.BINDIR` en `__init__`, no se pregunta al loader).  Lo
  que no cuadra del paquete de Termux es que sus `.jl` en disco **ya** traen ese
  fix (`libblastrampoline_jll.jl:35` dice "dlpath … returns NULL on Android/Bionic
  — skip it") mientras el `sys.so` instalado corre el código anterior: los avisos
  citan `:37` y `:53`, y en los ficheros de ahora ninguna de esas dos líneas es un
  `@warn` (el de `OpenBLAS_jll` está en `:46`; el de LBT ni siquiera usa `@warn`,
  imprime `LBT ACTUAL ERROR` en `:42`).  Consecuencias para el port: (a) **Fase 5 no puede usar "el paquete de referencia funciona" como baseline** —`device-smoke.sh` se afirma contra sus
  propios `assert`s, no contra una comparación que hoy no existe en este
  dispositivo—; (b) nada de esto es evidencia sobre nuestra receta: el `sys.so`
  roto es el de `julia 1.12.6-1`, y si el artefacto nuestro muestra los mismos
  avisos, entonces sí, el patch de `sys.c` no estuvo activo en ese build.

- **El runtime GNU no existe en el prefijo; `CompilerSupportLibraries_jll` es el
  candidato nombrado para `sys-o.a`.** Medido en el teléfono (2026-10-08 ~18:00
  local): no hay `libgcc_s*`, `libgfortran*`, `libstdc++*`, `libgomp*` ni `libssp*`
  ni en `$PREFIX/lib` ni en `$PREFIX/lib/julia` (Termux usa clang + libc++), y
  `stdlib/CompilerSupportLibraries_jll/src/…:57-64` los dlopen **con throw**.  Sus
  únicas aristas de dependencia son `OpenBLAS_jll/Project.toml` y
  `p7zip_jll/Project.toml`, y el propio `OpenBLAS_jll` upstream tiene comentado el
  `using CompilerSupportLibraries_jll` (nuestro `stdlib-OpenBLAS_jll.jl.patch` ya
  salta el `dlopen(_libgfortran)`).  instantiate ≠ init: un módulo congelado en la
  imagen no ejecuta `__init__` si nadie lo carga, así que esto **no** está
  demostrado como bloqueo; si `sys-o.a` muere con
  `could not load library "libgcc_s.so.1"`, el parche es ese archivo (o bajar
  `JULIA_PRECOMPILE` a 0), no otro alias.

### Avance medible del build

`12 ms` (ni arrancaba) → `4 min` (parches + configure) → `4.5 min`
(deps/libuv/LBT) → `43 min` (LLVM 18.1.7-4 completo; flisp caía en endianness) →
`44 min` (flisp compila, `src/` se construye, muere en `julia-base` al enlazar las
system libs) → `47 min` (`julia-base` termina con sus 19 symlinks; aborta
`sysimage.mk:129` por el `BUILD_TRIPLET` empotrado) → `49 min` (el triplet ya
parsea, `julia` arranca y el bootstrap de `sysbase-o.a` muere en el nombre
versionado `libgmp.so.10`, que la receta resolvía después de `make`) → `4.4 min`
**de regresión** (37859841658: el fix de sonames enlazaba en un `usr/lib/julia`
que todavía no existe; `make` no llegó a arrancar, así que la hipótesis sigue sin
medir) → `~50 min` (37862103015: el `mkdir -p` devolvió la cadena a su punto más
lejo, los 8 alias se crearon y aun así `sysbase-o.a` muere con el mismo
`not found`; la hipótesis de presencia queda **falsificada** y la causa real es de
directorio —`usr/lib`, el `$ORIGIN` de `libjulia-internal.so` —, medida en el
teléfono) → `~59 min` (37870492832: el directorio correcto cierra la cadena —0
`could not load library`, Base + stdlibs cargadas— y por primera vez el fallo **no
es del port**: el `malloc` de scudo se rinde al emitir `sysbase-o.a`) → `~62 min`
(37876520515: con `max_map_count` alzado y el watchdog midiendo, **los dos objetos
salen** —`sysbase-o.a` 03:46:37Z, `sys-o.a` 03:50:51Z— y el muro se movió al
precompile de stdlibs: `pkgimage.mk:28` aborta en
`FieldError: type Nothing has no field major`, o sea el runtime GCC que Termux no
tiene; la memoria queda **falsificada** como causa) → `~63 min`
(37891178350: **el precompile sale entero** —`Failed to precompile`, `FieldError` y
`dlpath(::Nothing)` a cero, con `✓ Pkg` en 117 s tras `stdlib/release.image`— y el
fallo se mueve un tramo más allá, a `make install`, cuyo prerequisito de docs HTML
necesita red dentro de bionic; el instalador y el empaquetado siguen sin medir) →
`~62 min` (37919869465: `make install` sin docs **sale entero** —`pre_massage` poda
el árbol y `termux-elf-cleaner` reescribe los `DF_1_*`— y el muro se mueve al
**empaquetado**: el chequeo de símbolos indefinidos de termux-packages marca 32
`pkgimages` con `NOTYPE UND memset`) → `~62 min` (37930497581: el fix de exclusión
cierra el empaquetado y **el job `build` da `success` y sube el `.deb`** —84,6 MB,
`Inspect the artifact` OK—; el run muere en el job `bundle` por un `OUTPUT_DIR`
relativo resuelto dentro del temp de `dpkg-deb -x`, que el `trap EXIT` borraba antes
del `tar`).

### Fase 5 — primera corrida del artefacto en el dispositivo (2026-10-09)

El `.deb` de `37930497581` se convirtió a pacman con el mismo
`scripts/make-pacman-pkg.sh` y se instaló con `pacman -U --overwrite '*'` (nuestro
`julia 1.12.6-0` reemplaza al `1.12.6-1` del repo; `pacman -Ql julia` quedó guardado en
`$PREFIX/tmp/julia-files-before.txt` y `pacman -S julia` lo restaura).  **Resultado: el
port funciona.**  `julia --version` responde y `-e` evalúa: `println(1+1)`,
`Sys.MACHINE = aarch64-unknown-linux-android24`, `LinearAlgebra` con `rand(64,64)` y
`A*A` (BLAS LP64 vía libopenblas), `Dates`, `SparseArrays`, `Printf`, `Random`,
`Statistics`, `Pkg`, `CompilerSupportLibraries_jll`, `Downloads`, `LibGit2` — todas rc=0.

El único bloqueo fue **`libz.so.1`**: `libLLVM.so.18.1jl` trae RUNPATH `$ORIGIN`
**solo**, así que cada nombre de su `DT_NEEDED` tiene que existir en `lib/julia` (el
loader no cae a `$PREFIX/lib`).  `libz.so.1` existe en `$PREFIX/lib` (lo provee `zlib`)
pero ningún fuente de Julia lo escribe, así que `soname-aliases.sh` —que lee
**literales**— no lo reclamaba y no había alias.  Síntoma exacto: `dlopen failed:
library "libz.so.1" not found: needed by .../libLLVM.so.18.1jl`.  Un `ln -sfn` a mano
en `lib/julia` lo cierra y el árbol entero arranca (probe medido).  Fix:
`packages/julia/needed-library-aliases.sh` deriva los nombres del `DT_NEEDED` de los ELF
**instalados** en la carpeta (excluyendo lo que ya responde `/system/lib{,64}`),
`termux_link_needed_aliases` crea los links en `post_make_install`, y una aserción
fail-closed vuelve a correr la derivación y exige que salga **vacía**, así el build falla
en vez de que falle el primer `julia -e`.  Sobre el árbol instalado el helper emite
exactamente tres: `libz.so.1`, `libc++_shared.so`, `libjulia.so.1.12` (los tres al mismo
fichero que el loader ya habría resuelto o necesita).  Rojo→verde en el teléfono: sin el
link, todo `-e` muere con el `dlopen failed`; con el link, la batería entera pasa y el
re-check del helper sale vacío.

Nota de método: la primera prueba en el dispositivo fue **inválida** —extraje el `.deb` a
un prefijo temporal— porque `Sys.STDLIB` y los `_jll` se resuelven contra el prefijo de
build (`/data/data/com.termux/files/usr`), que en el teléfono es el `julia` de pacman:
los avisos `OpenBLAS_jll init failed` venían del julia del sistema (su `sys.so` no tiene
el patch; el nuestro sí: `load_openblas` ×2 contra ×0).  Un artefacto de Termux **solo**
se puede probar instalado en el prefijo real.

Segundo gap de la misma corrida: **TLS sin CA bundle**.  `libgit2`, `Downloads` y `Pkg`
leen el CA por `NetworkOptions.ca_roots`, cuyo default es
`"$(Sys.BINDIR)/../share/julia/cert.pem"` (`NetworkOptions/src/ca_roots.jl:56`,
`MozillaCACerts_jll.jl:19`); upstream lo instala desde el artefacto Mozilla y esta receta
fija `USE_BINARYBUILDER=0`, así que no existía y todo request HTTPS moría con `error
adding trust anchors from file: .../share/julia/cert.pem`.  Termux ya tiene el bundle en
`etc/tls/cert.pem` (dueño `ca-certificates`), así que la receta ahora declara
`ca-certificates` en `TERMUX_PKG_DEPENDS` y crea el link en `post_make_install`, con
aserción de que el target exista.  Rojo→verde medido: sin el link `Downloads.download`
sobre https falla; con él devuelve el fichero.  Aparte y cosmético:
`InteractiveUtils.versioninfo()` imprime la plataforma y muere en
`uv_cpu_info: permission denied (EACCES)` — es una restricción de Android al leer la
topología de CPU, no del port.

La corrida del smoke oficial (`scripts/device-smoke.sh`) contra el árbol instalado
destapó que el smoke, **no el port**, estaba escrito para las stdlibs de 1.9/1.10.  Se
corrigieron: `julia -e '--version'` (ParseError; ahora todo lo que empieza con `--` va
directo a julia), un `@test` con dos `rand(n)` distintos, `@threads for` sin `end`,
`@test` sin `using Test`, acceso a `F.factors` de un LLt disperso, `eigs` sin `Arpack`
(en 1.12 **no** es stdlib: ahora SKIP), `mktemp(dir=TMPDIR)` y `TMPDIR` dentro de Julia,
`LibGit2.Sig` (es `LibGit2.Signature`), y `ccall((:f, handle))` — en 1.12 el slot de
librería del `ccall` ya **no** acepta el `Ptr` de `dlopen`, espera
`String`/`Symbol`/`LazyLibrary` (`base/libdl.jl`), así que se resuelve con
`dlsym` + `ccall(ptr)`.  `MbedTLS` y `FFTW` tampoco son stdlibs en 1.12; TLS se prueba
con `Downloads` sobre https y Unicode/Printf ocupan su lugar.  Resultado en el
dispositivo: **`SMOKE: PASS`, 19 pass / 0 fail** (arpack SKIP), incluidos `Pkg.add` e
`Pkg.instantiate` por red, `codegen_llvm`, BLAS/LAPACK, SuiteSparse, threads y
`interactive_utils` (que captura el `uv_cpu_info: EACCES` de Android).

**Cierre (2026-10-09 ~15:35 UTC):** el run **37943187638** (`68cc0d6`: receta con los
alias y el cert) deja el DAG entero en verde —Static gate, Build, **Repackage for pacman
and bundle**, Publish `skipped`— y sube `julia-termux-bundle` (`.deb`, `.pkg.tar.xz`,
`julia-termux-aarch64.tar.gz` y `SHA256SUMS.txt`).  El smoke corrido **sobre ese bundle**
(no sobre el árbol parcheado a mano) verifica los tres SHA256 e instala por pacman:
**19 pass / 0 fail, `SMOKE: PASS`**.  Fase 4 y Fase 5 quedan cerradas.

Un paso más allá del smoke: el **harness** de la suite (`Base.runtests`) **no corre en
este dispositivo** —muere con `signal 31` (SIGSYS, el seccomp de Android) en
`runtests.jl:95` y con `uv_cpu_info: EACCES` al reportar—, pero los **ficheros de test
corren directos** con `julia -e 'using Test; include("x.jl")'`: `ccall` (todo),
`regex` (170/170), `llvmcall`, `int`, `floatfuncs`, `abstractarray` y `operators` pasan;
`threads.jl` es el único que se pasa del timeout de 20 min (sus tests de latencia y
barreras, sin crash).  `Distributed` sí funciona (`addprocs` → `procs=[2]`,
`remotecall_fetch` → 2).  Nada de eso es del port: es el seccomp/libuv del entorno.

**Alcance de lo que funciona, medido (2026-10-10):** `Pkg.test` de un paquete puro pasa
(`Pkg.add("Example")` + precompilado + `Pkg.test` → *Example tests passed*).  Un paquete
con **artefacto binario** no, y la causa es estructural, no del port:
`Base.BinaryPlatforms.HostPlatform()` en este teléfono devuelve
`Platform("aarch64","linux"; libc="glibc")` —Julia solo distingue glibc y musl, y bionic
no es ninguna, así que cae a glibc—, el `Artifacts.toml` de `FFTW_jll` publica
`aarch64-linux-gnu` y `aarch64-linux-musl` pero **no** `aarch64-linux-android`, y el `.so`
que baja pide `libm.so.6`/`libpthread.so.0`/`libc.so.6` con símbolos versionados
`@GLIBC_2.17`.  Bionic no tiene esos sonames ni implementa el versionado de símbolos de
glibc, así que no hay symlink que lo arregle.  Frontera del ecosistema JLL en Android;
paquetes puros sí, binarios glibc no.  (Lo que Julia trae adentro sí funciona porque la
receta usa las libs **bionic** de Termux con `USE_SYSTEM_*=1`, no JLLs.)

**Publicación (2026-10-10 01:24 UTC):** `workflow_dispatch` con `publish=true` (run
`38012462918`, commit `e0d9b86`) deja los cuatro jobs en verde y crea la release mutable
**`julia-latest`** («Julia 1.12.6 for Termux (aarch64)») con `julia_1.12.6_aarch64.deb`
(84 814 100 B), `julia-1.12.6-0-aarch64.pkg.tar.xz` (84 354 776 B),
`julia-termux-aarch64.tar.gz` (169 195 893 B), `SHA256SUMS.txt` y `notes.md`.  Los bytes
publicados se bajaron del release y pasaron `sha256sum -c` (los tres OK), y el smoke
corrido **sobre ese bundle publicado** da **19 pass / 0 fail, `SMOKE: PASS`**.

### Caché de CI: la clave no debe depender de lo que deriva solo

La clave era `julia-deb-v1-aarch64-<HEAD de termux-packages>-<hash del índice
Termux>-<hash de packages/julia/**>` y no había `restore-keys`.  Un cambio en `scripts/**`
(el fix de `make-pacman-pkg.sh`) pagó otro build completo porque las dos primeras
componentes se mueven solas en horas.  Ahora el hash de la receta va **primero**
(`julia-deb-v2-aarch64-<hash>-<...>-<...>`) con `restore-keys:
julia-deb-v2-aarch64-<hash>-`, así un cambio en `scripts/**`, `.github/**` o docs reusa el
último artefacto de la misma receta; la clave estricta sigue siendo la que se **guarda**
(con el entorno en que se construyó) y un hit por `restore-keys` **no** se re-guarda bajo
otra.  `cache-hit` solo distingue el match exacto, así que las condiciones de "Probe",
"Build" y "Save" pasaron a `steps.cache.outputs.cache-matched-key == ''`.  Compromiso
declarado: un artefacto restaurado puede venir enlazado contra libs de Termux de horas
antes — es el precio de no pagar 60 min por tocar un script.  Medido: el run
**37951673594** (`14dade7`, sólo `scripts/**` + `PROGRESS.md`) tardó **9 min 24 s** contra
los ~63 min de un build completo, con
`Cache hit for restore-key: julia-deb-v2-aarch64-<recipehash>-…` en el log: el job `build`
restauró el artefacto y no recompiló.

---

## Pendientes

1. **Fase 4 — CERRADA (2026-10-09)**: el run `37943187638` produce el `.deb` y el job
   `bundle` arma el set distributable (`.deb` + `.pkg.tar.xz` + `.tar.gz` + `SHA256SUMS`);
   la receta ya trae los alias de `DT_NEEDED` y el `cert.pem`.  Un cambio sólo en
   `scripts/**` reusa el artefacto cacheado (`37951673594`: 9 min 24 s).  Queda opcional:
   publicar la release mutable, que es explícita (`workflow_dispatch` con `publish=true`);
   hasta entonces `Publish` es `skipped` por diseño.
2. **Fase 5 — CERRADA (2026-10-09)**: el bundle del CI se instaló en el dispositivo y
   pasó `device-smoke.sh --network` completo: **19 pass / 0 fail** (arpack SKIP por no ser
   stdlib en 1.12).  El detalle, las correcciones del smoke y el `uv_cpu_info` de Android
   están en la sección de Fase 5.
3. **Foldar el resto de la derivación de `built`**: la lista a mano
   `built_by_us="libblastrampoline libLLVM"` ya no existe (plegada 2026-10-08, ver
   el bullet de `Tramo siguiente`).  Lo que queda es la boundary declarada: un dep
   cuyo `.so` llega de un tarball con nombre de paquete distinto al soname
   (`$(SRCCACHE)/otra-cosa-$(VER)` instalando `libX.so.N`) sigue cayendo en `absent`.
   Hoy eso es inocuo porque el gate no pregunta "existe?" sino "alguien lo carga sin
   guarda?", y esa pregunta la responde `scripts/unguarded-dlopen.sh` sobre los
   mismos ficheros.  Si un `absent` real bloquea un run, la derivación se aprieta
   contra `$(INSTALL_NAME_CMD)libNAME.$(SHLIB_EXT) $(build_shlibdir)/…`.
   Boundary **de prefijo**, declarada el 2026-10-09 tras `37886407453`: el gate
   excluye del sysroot los ficheros que posee el paquete que se construye
   (`pacman -Ql`/`dpkg -L`), y eso cubre el caso observado; un `native` dado por una
   librería que en el teléfono instaló *otro* paquete que en el runner no está, o
   por un fichero suelto sin dueño, seguiría leyendo distinto en cada lado.  El
   síntoma a vigilar es idéntico al de esta fila: `GATE: PASS` local + `left absent`
   en el runner.
4. **Fase 2 (opcional)**: `packages/llvm-julia` solo si el LLVM bundled resulta
   no cacheable.
5. **Limpieza**: restos de sesiones en `$PREFIX/tmp` (`gate*.txt`,
   `watch-*.txt/.sh`, `rehearse-*.txt`, `julia-rehearse.*`, `tp-clone.55c0Aq`,
   `tp-path`, `julia-index-cache`, `julia-rehearse-cache`, logs de diagnóstico)
   al terminar los runs.  Hecho 2026-10-09: se borraron `julia-rehearse.CtINL5`,
   `julia-rehearse.i5mnhh`, `rtlib-test.tPVm63`, `dlload-read.zpiRpY` y
   `gate-red.7807` (~230 MB).  Quedan a propósito: `julia-rehearse-cache` (17 MB,
   es la caché del gate), `julia-run-u4kkcj` (el log con el que se compara este
   run) y `ororigin-probe` (la reproducción citada en `ARCHITECTURE.md` §3.7).
   Añadido 2026-10-08 ~23:00 UTC, todo esto se borra al cerrar Fase 5:
   `jwork` (52 MB, árbol pristino del que se generan los parches), `green-csl`,
   `csl-check2`, `lu-patch-*`, `lu-apply-*`, `julia-rehearse.1xLPzx`,
   `julia-rehearse.H2UWEw` y los logs `rehearse-{green,red,unwind,unwind-red}.log`,
   `verdicts-*.txt`, `absent-new.txt`, `parse-out.txt`, `lu-workdir.txt`.
   Añadido 2026-10-09 ~05:25 UTC (el cierre de `OpenLibm_jll`): `jwork` sigue siendo
   el árbol pristino del que se generan los parches; se borran además
   `openlibm-patch.*`, `runner-sysroot.*` (el prefijo sintético con el que se
   reprodujo el veredicto del runner), `openlibm-demo.*` (árbol verde + tablas
   rojo/verde), `julia-rehearse.0eJq88`, `julia-rehearse.WWg9Gj` y los logs
   `rehearse-openlibm{,2}.log`.
6. **Restos de la ruta Docker** (`scripts/Dockerfile`, `run-docker.sh`,
   `build-deps-docker.sh`, `setup-ccache-docker.sh`, `build-local.sh`,
   `ndk-patches/`, `trace-dl/`, `tasks/`, `.hermes/`, `build.log` suelto): están
   declarados como ruta muerta en `README.md`, pero borrarlos es destructivo y
   necesita OK explícito del usuario.  `.github/actions/zram/` **no** belonge a
   esta lista: está conectado al job `build` con `continue-on-error`, y aunque en
   37876520515 no tuvo efecto (`modprobe zram` → `Exec format error`), deja la
   medición de swap en el log.
7. **`bin/juliac` debe venir ya en el paquete (2026-10-10)**: hecho lo que es del
   port — `termux_step_post_make_install` instala el launcher y la lista de
   integridad lo exige (`install produced no .../bin/juliac`), y `device-smoke.sh`
   lo afirma corriendo `juliac --help` (`juliac_launcher`).  El wrapper se probó
   fuera del paquete con prefijo reubicado, por symlink y por nombre pelado: 5/5
   con el rc esperado.  **Upstream no lo trae**: en `release-1.12` el script vive
   en `contrib/juliac/juliac.jl` → `share/julia/juliac/juliac.jl`, `Makefile:92` lo
   lista como dato compartido y no hay regla de instalación que ponga un nombre en
   `PATH` (tampoco en `cli/`, ni en el manual, ni en `NEWS.md`); el `juliac` que se
   tipea es una adición de este port y así hay que declararlo.
   **Pendiente de fondo, no del nombre**: compilar sigue sin andar en el teléfono.
   Medido 2026-10-10 con un hello world (`function (@main)(args::Vector{String})`):
   `julia share/julia/juliac/juliac.jl --output-exe hello hello.jl` muere en el paso
   interno (`julia --output-o`, que emite el objeto del sysimage completo) con
   `libc++abi: terminating due to uncaught exception of type St9bad_alloc` x4 →
   `Failed to compile` a los **308 s**.  Con `-O0` inyectado en una copia del script
   (no hay passthrough de flags de optimización: el parser rechaza todo `-…` que no
   conozca) tarda **200 s** y falla igual.  No falta RAM nominal (12 GB, 7,5 GB
   disponibles, swap 7,8 GB, `ulimit -d/-v` unlimited) pero `Committed_AS` = 220,9 GB
   contra `CommitLimit` = 18,6 GB.  Queda medir en CI o con el teléfono ocioso;
   `-O0` ya está descartado y `PackageCompiler` es más pesado, no menos.  Dato del
   link que no hay que perder: la lib que pide (`-ljulia -ljulia-internal`) está en
   `$PREFIX/lib/julia/`, no en `$PREFIX/lib/`, y `juliac` la resuelve por
   `JuliaConfig`.  Ojo: esto **no** arregla los JLL (el `.so` se dlopen en runtime),
   son problemas ortogonales.

   **RESUELTO 2026-10-10: es RAM, no Julia y no el port.**  El probe
   `.github/workflows/probe-juliac-binary.yml` corrió `juliac --output-exe` con
   **nuestro** artefacto publicado (`julia-latest`, sha256 pineado al .deb que el
   smoke del teléfono llevó a 19/0) dentro de un prefijo Termux materializado por
   el action `termux-builder` en `ubuntu-24.04-arm`: run **38021823582**,
   `juliac rc=0`, 2:40 de reloj, **7,30 GB de RSS**, y el binario resultante
   (212.311.104 B, `ELF 64-bit LSB pie executable, ARM aarch64, interpreter
   /system/bin/linker64, for Android 24`, con debug_info) **imprime y corre**
   (`HOLA desde un binario nativo — Julia 1.12.6`).  La mitad upstream ya estaba
   medida en el primer run del probe (**38019909461**): tarball oficial 1.12.6,
   4,48 GB en x86_64 y **6,12 GB** en aarch64, ambos rc=0.
   Contabilidad: el teléfono murió a los **6,45 GB** con 7,5 GB disponibles y
   Android repartiendo la RAM; nuestro artefacto pide **~1,2 GB más** que el build
   oficial (7,30 vs 6,12 GB, +19%) — no es un techo del port pero sí una diferencia
   que conviene mirar si algún día se quiere `juliac` **en** el teléfono.  Mientras
   tanto: `juliac` es usable donde haya ≥8 GB libres, y en el dispositivo no.

   El probe costó 6 iteraciones y todas fueron **del entorno del runner**, no del
   código del port: (1) `ls | head` con `pipefail` mató el step por SIGPIPE;
   (2) el prefijo materializado solo con `.deb` no tiene el `libm.so` que en un
   dispositivo responden el namespace de Android y el symlink unowned del bootstrap
   (`$PREFIX/lib/libm.so` → `/system/lib64/libm.so`), así que el artefacto ni
   imprimía su versión; (3) `bash -e` se tragaba el rc de `juliac` porque su salida
   iba redirigida al log; (4) `juliac` empieza con `Pkg.precompile()`, que clona el
   registro General — el bionic del runner no resuelve DNS; (5) `JULIA_PKG_OFFLINE`
   no alcanza: con un depot **sin** registro Pkg instala uno igual, antes de
   consultar offline; (6) el clone falló con rc=128 porque `PATH` ya tenía
   `$PREFIX/bin` delante y `git` resolvía al git **biónico** del prefijo, que
tampoco tiene resolvedor — el del host (`/usr/bin/git`) sí.  Ninguna de las seis
tocó `packages/julia` ni `scripts/`: son del entorno del runner.

   **Y SÍ HAY FORMA DE QUE OCUPE MENOS: `--trim` baja el pico 16×.**  Medido el
   2026-10-10 con el probe `probe-juliac-memory.yml` (mismo hello world, mismo
   artefacto, `ubuntu-24.04-arm`):

   | variante | pico RSS | reloj | rc | binario | corre |
   |---|---|---|---|---|---|
   | sin flags | 6,86 GB | 2:40 | 0 | 212 MB | sí |
   | `--heap-size-hint=2G` | 6,90 GB | 2:43 | 0 | 212 MB | sí |
   | `-O0` | **8,86 GB** | 2:03 | 0 | 226 MB | sí |
   | `--output-incremental=yes` | — | 0:05 | 1 | — | — |
   | `--trim=safe` | 0,43 GB | 0:07 | 1 | — | — |
   | **`--trim=unsafe` + `JULIA_CPU_TARGET=generic`** | **0,43 GB** | **0:09** | **0** | **1,67 MB** | **sí, EN EL TELÉFONO** |

   Tres de esas filas cierran palancas y una abre la puerta:

   - **`-O0` empeora el pico** (8,86 vs 6,86 GB) aunque acorta el reloj.  Es lo
     mismo que se vio en el teléfono, donde la corrida con `-O0` también murió:
     menos optimización no es menos memoria.
   - **`--heap-size-hint` no mueve nada** (6,90 vs 6,86 GB): el fallo es un
     `bad_alloc` de C++ salido de LLVM, no del colector de Julia.
   - **`--output-incremental` está bloqueado por el propio driver**: su buildscript
     crea el global `task` en `Main` y la compilación incremental corta con
     *"Creating a new global in closed module `Main` (`task`) breaks incremental
     compilation"*.
   - **`--trim` sí**: 0,43 GB y 9 s — **16× menos RAM y 127× menos binario**, y ese
     binario **corrió en el teléfono** (se bajó el artefacto del run 38070301714 y
     se ejecutó aquí: imprime y devuelve 0).  Con eso, compilar **en** el teléfono
     deja de ser un problema de RAM.

   Las dos condiciones, medidas (no supuestas):

   1. **El programa no puede tener dispatch dinámico que el verificador no pueda
      probar.**  Con `print`/`println` de Base, `--trim` falla con
      *"Verifier error: unresolved call from statement
      `Base.print(Base.stdout::IO, x::Any)`"* — porque imprimir pasa por `Any`.  El
      programa que sí funciona escribe con `ccall(:write, …)` y no toca la IO de
      Base.  Con eso, `--trim=unsafe` compila y ejecuta.
      Bajo `--trim=unsafe`, una llamada no probada **no emite código** y el binario
      no tiene JIT: el intento con `print` murió con
      `Core.MissingCodeError(mi=print(Base.IOStream, Core.String) from print(Core.IO, Any))`
      y `fatal: error thrown and no exception handler available`.
   2. **`JULIA_CPU_TARGET=generic`.**  El mismo binario compilado para la CPU del
      runner se rechaza en el teléfono: *"Unable to find compatible target in
      cached code image. Target 0 (neoverse-n2): Rejecting this target due to use of
      runtime-disabled features"*.  Es ortogonal a `trim` y se arregla con esa
      variable.

   Lo que **no** está resuelto: `--trim=safe`, que es el camino que upstream
   soporta, **también rechaza el programa sin `print`** — su verifier error #1 es
   ahora `Core._apply_iterate(Base.iterate, Base._string, a::Any)` en
   `load_openblas() @ OpenBLAS_jll/src/OpenBLAS_jll.jl:49` y `__init__()
   @ …:101`, o sea **el init de un JLL del propio sysimage**, no el programa del
   usuario.  Mientras eso siga así, la puerta de los 0,43 GB pasa por
   `--trim=unsafe` y sus supuestos.

   **RESUELTO 2026-10-10: `--trim=safe` compila y su binario corre en el teléfono.**
   El muro era el init de `OpenBLAS_jll` y la causa, aislada en el dispositivo con
   réplicas del mismo molde (**7 s por corrida**: el paso de `trim` entra en el
   teléfono, así que esto nunca necesitó un runner):

   | forma | verifier |
   |---|---|
   | `baremodule` con la interpolación **dentro** de la llamada: `joinpath(libdir, "libopenblas$(suf).so")` | **2 errores** |
   | el mismo soname **precalculado** como `const` de módulo | **limpio** |

   Una interpolación se expande a un `string(...)` variádico, y dentro de la
   función trimmed el verificador no puede resolver el splat
   `Core._apply_iterate(Base._string, a::Any)` en que se convierte.  En carga de
   módulo la misma expresión se evalúa fuera del código verificado.

   Correcciones que este tramo obligó a hacer, porque la primera hipótesis se
   midió y **no** resistió:

   - **“un `const` tipado dentro del `if` es la causa” era falso.**  Se parcheó así,
     se construyó (release `b1f0ecfa…`) y el error siguió, idéntico, en la misma
     sentencia: lo único que probó el parche es que llegó al sysimage (las líneas
     se corrieron `49→52` y `101→104`).
   - La causa real es la **interpolación dentro de la función**, y el fix es
     **subir el soname a un `const` de módulo** (`const openblas_soname =
     "libopenblas$(libsuffix).so"`) y usar ese nombre en la tupla de candidatos.
   - Un ensayo **fiel de toda la función** (bucle, `dlopen`, `dlpath`, el `@warn` y
     el `error()` final incluidos) con el soname subido da **cero** errores de
     verifier, así que el build se gastó con el fix ya validado en su forma.
   - Se descartaron por medidos: `joinpath` de 3 argumentos con strings concretos,
     `string` de 3 argumentos sobre strings concretos y el ternario anotado — los
     tres pasan el verificador, ninguno necesitaba tocarse.
   - El código del stdlib **vive en el sysimage** (`Base.in_sysimage(PkgId(
     OpenBLAS_jll)) == true`): editar el `.jl` instalado no cambia nada, por eso el
     fix va en `packages/julia/stdlib-OpenBLAS_jll.jl.patch`, regenerado desde el
     árbol `v1.12.6` con el resto de los cambios del port replicados.

   Resultado medido con el artefacto construido con el fix (run `38081345995`):

   | variante | pico RSS | reloj | binario | corre |
   |---|---|---|---|---|
   | `--trim=safe` + `CPU_TARGET=generic` | 441.480 KB (431 MB) | 0:08.91 | 1.665.136 B | sí, EN EL TELÉFONO |
   | `--trim=unsafe` + `CPU_TARGET=generic` | 442.196 KB (432 MB) | 0:08.94 | 1.663.704 B | sí |

   O sea: **la puerta quedó en el modo soportado**, a 0,43 GB en vez de 6,86 GB y
   con un binario de 1,67 MB en vez de 212 MB.

   **Y compila EN el teléfono (2026-10-10, medido acá).**  Con el paquete con el fix
   instalado (`pacman -U` del bundle de `38076829471`):

   ```
   $ juliac --experimental --trim=safe --output-exe hello hello.jl
   juliac rc=0 en 55 s          -> binario de 1.628.472 B
   $ ./hello
   COMPILADO EN EL TELEFONO con --trim=safe        rc=0
   ```

   Un detalle del entorno que hubo que resolver en el camino, y que **no** aparece en
   CI: el link fallaba con

   ```
   ld.lld: error: undefined reference: _Unwind_GetRegionStart@LIBC_R
   >>> referenced by /data/data/com.termux/files/usr/lib/libjulia.so
   ```

   Las referencias versionadas `_Unwind_*@LIBC_R` las provee el `libc` de Android
   (`/system/lib64/libc.so` las define, 54 versiones `LIBC_R`), y clang las busca
   primero en `$PREFIX/aarch64-linux-android/lib/libc.so` — que en este teléfono es
   un **stub de `ndk-multilib`** que **no** define `LIBC_R` ni `_Unwind_*`, así que
   tapa al `libc` real (`llvm-readelf --version-info` da 0).  En el runner ese
   paquete no está instalado y por eso allá el mismo link pasa.  Dos arreglos
   medidos acá: `-L/system/lib64` (que ponga el libc real en el camino) o
   `-Wl,--allow-shlib-undefined` (que es el default de GNU ld para ejecutables, y lo
   que corresponde: `libjulia.so` referencia símbolos que la plataforma resuelve al
   cargar).  Como `juliac` respeta `JULIA_CC` (que parte por shell-split), se usa sin
   tocar nada:

   ```
   JULIA_CC="clang -Wl,--allow-shlib-undefined" juliac --experimental --trim=safe ...
   ```

   Decisión tomada: **documentarlo y verificarlo en el smoke**, no en el wrapper.
   `scripts/device-smoke.sh` compila ahora un hello con `--trim=safe` y **corre el
   binario** (`juliac_trim`), poniendo `JULIA_CC` con el flag cuando el entorno no lo
   trae, porque eso es lo que un teléfono con `ndk-multilib` necesita.  El wrapper
   queda thin: no inyecta flags de link en programas ajenos.

   Medido con el bundle publicado (mismo `.pkg.tar.xz` de la release, checksums
   verificados): **21 pass / 0 fail**, `SMOKE: PASS`, con

   ```
   PASS  juliac_launcher
   PASS  juliac_trim (34 s, 1627408 bytes)
   ```

   **Y el launcher pasó a tener su propio sitio (2026-10-10).**  Se hizo el cambio que
   había quedado pendiente y, de paso, se cortó el acoplamiento que obligaba a
   recompilar julia por tocar el launcher:

   - `packages/juliac/juliac` es la **fuente**, y la receta la **instala verbatim** (el
     shebang absoluto incluido, sin plantilla): lo que el CI hashea es lo que corre el
     usuario.
   - Vive **fuera de `packages/julia/`** a propósito: la clave de caché del artefacto es
     `hashFiles('packages/julia/**')`, así que editar el launcher ya no la invalida.
   - Cuando la caché da **hit**, el job de build reinstala el launcher actual en el
     `.deb` restaurado (`dpkg-deb -R/-b`, con `Installed-Size` recalculado) y la
     inspección compara los bytes del paquete contra el fichero del repo: no pueden
     divergir sin que el CI se ponga rojo.
   - El CI tiene ahora su **parte de juliac**: ese reempaquetado, y un paso que compila
     un hello con `--trim=safe` **contra el `.deb`** y corre el binario — lo que habría
     cazado en CI la regresión del soname de OpenBLAS en vez de en el teléfono.
   - **`JULIA_CC` por defecto en el launcher**: `clang -Wl,--allow-shlib-undefined` (o
     `$PREFIX/bin/clang` si está al lado de julia).  Hace falta porque `juliac` prueba
     `gcc` **antes** que `clang`, y porque el link necesita ver las
     `_Unwind_*@LIBC_R` que el stub de `ndk-multilib` esconde.  Un `JULIA_CC` del
     usuario manda (medido con una julia falsa: sin la variable pone el default, con
     ella lo respeta).

   Costo declarado: mover el launcher fuera de la receta **es** un cambio de receta, así
   que el primer build es completo (~65 min); a partir de ahí, tocar el launcher es una
   corrida con caché.

---

## Notas para el próximo agente

- **No empujar nada mientras un run esté en curso**: `concurrency.group` es
  `${{ github.workflow }}-${{ github.ref }}` con `cancel-in-progress: true`, así
  que un push cancela el build que se está validando.
- No cancelar un run "para limpiar la cola": mata el run en curso del mismo grupo.
- Tampoco compilar Julia en el teléfono: el build pesa horas y 11 GB de RAM no
  alcanzan; el teléfono solo baixa, instala y prueba.
- `TERMUX_SKIP_DEPCHECK=true` (`-s`) hace inalcanzables las ramas de `apt`/`gpg`
  de `build-package.sh`; por eso el prefijo se siembra, no se instala.
- Las herramientas del host solo se pueden invocar desde una ruta que
  `libtermux-exec` no reescriba **y** sin `LD_PRELOAD` en el entorno del hijo.
- El shebang de `scripts/run-build.sh` debe ser del prefijo
  (`#!/data/data/com.termux/files/usr/bin/bash`): con `#!/bin/bash` + LD_PRELOAD,
  glibc aborta.
- `~/.termux-build` del runner es cache de trabajo; `gh run view <id> --json
  status,conclusion` es la fuente de verdad, `gh run watch` devolvió 0 en runs
  fallidos.

## 2026-10-11 — Registro propio publicado; el patch de plataforma sigue sin publicar

- El fork `Leonisaurov/JLLWrappers.jl` (1.8.2) y el registro `Leonisaurov/TermuxRegistry` están
  publicados y verificados en el dispositivo: un env limpio resuelve el JLLWrappers del fork.
- El paquete con el patch de plataforma (corrida 38168561427) sigue **sin publicar**: con
  `HostPlatform()` en bionic, `Artifacts.artifact_meta` no encuentra entrada para el artefacto y el
  JLL muere antes de elegir wrapper.  Hace falta un patch fail-closed en la stdlib `Artifacts`
  (reintentar la entrada glibc del mismo arch/os **sólo si ese hash está overridden**) y un rebuild.
  Diagnóstico completo en `../Yggdrasil-termux/docs/13` §13.9.
- `julia-latest` y el dispositivo siguen con el paquete que funciona (glibc, 37/37, consumidores).

## 2026-11-30 — Fallback fail-closed de Artifacts

El bloqueo de la plataforma bionic queda localizado en `Artifacts.artifact_meta`: para una
entrada glibc y un host bionic, `select_platform` devolvía `nothing` antes de que se eligiera
el wrapper JLL. Se añadió `packages/julia/stdlib-Artifacts-src-Artifacts.jl.patch`: vuelve a
seleccionar usando la misma plataforma con `libc="glibc"` solo cuando
`query_override(hash)` encuentra un override. Sin override conserva el error actual; si el
registro trae una entrada bionic real, esa gana antes de llegar al fallback.

También se añadió `scripts/probe-artifacts-bionic.jl` con cuatro casos: override UUID/nombre
visible como hash, ausencia de override, ruta glibc intacta y entrada bionic nativa. El probe
usa un depot temporal aislado por caso para que el caché de overrides no contamine la prueba.
La Julia instalada por el paquete lo ejecutará en `build-package.yml` después de guardar el
artefacto cacheado y antes del chequeo de `juliac`; así aplica tanto a un build nuevo como a
un hit de caché.

**Medido en este entorno:** el parche aplica al `Artifacts.jl` oficial de Julia 1.12.6 y
`scripts/probe-artifacts-bionic.jl` pasa 4/4 tanto con Julia x86_64 como con el Julia ARM64
del `.deb` publicado bajo Docker/QEMU. En ese mismo rootfs, el paquete publicado responde a
`--version` y `hello 42`; además pasan resolución densa, BLAS, SparseArrays/SuiteSparse y un
commit temporal con LibGit2.

El rootfs de prueba usa `/system` y `linker64` de `ci/probe-rootfs`, el `.deb` de release y
la clausura runtime Termux extraída en el prefijo. Se añadieron el symlink `libm.so` que aporta
el bootstrap real y `/data/local/tmp`. QEMU ejecutó ARM64 sobre el kernel Linux x86_64 del
host: esto valida el runtime y la selección de Artifacts, pero no el kernel Android ni un
JLL instalado en el teléfono.

También pasan `bash -n` para los scripts de shell y `scripts/lint-workflows.sh` termina en
`GATE: PASS`.

## 2026-11-30 — Rebuild bionic, candidata publicada y smoke QEMU

- Run [`46426037535`](https://github.com/Leonisaurov/julia-termux/actions/runs/46426037535):
  build nativo completo verde; inspección del `.deb`, sonda `Artifacts` **5/5** (incluido
  `HostPlatform().tags["libc"] == "bionic"`) y `juliac --trim=safe` verdes. El paso largo de
  compilación tardó 66 min; el workflow terminó en 75 min.
- Run [`46439790432`](https://github.com/Leonisaurov/julia-termux/actions/runs/46439790432):
  cache hit confirmado por la ejecución de `Install the juliac launcher`; `Build the package`
  se omitió. Pasaron inspección, `Artifacts`, `juliac`, bundle y publicación en 12 min.
- Pre-release pública:
  [`julia-bionic-preview-20261130`](https://github.com/Leonisaurov/julia-termux/releases/tag/julia-bionic-preview-20261130).
  El `.deb` SHA-256 es
  `8fa6c8737127329754c4339eabecea2f1fee199d46cf0ce2066cf04f9d3f62be`; los tres assets
  descargados pasan `SHA256SUMS.txt`. `julia-latest` estable no se movió.
- El `.deb` exacto de la release arrancó en el rootfs Termux bajo Docker/QEMU ARM64: versión
  1.12.6, host bionic y sonda `Artifacts` 5/5. También pasaron álgebra densa/BLAS,
  SparseArrays/SuiteSparse, un commit temporal con LibGit2, `FFTW_jll` con override UUID/nombre
  y wrapper `aarch64-linux-gnu.jl`, `dlopen` y una FFT real mediante la API C de FFTW.
- QEMU user-mode no despacha automáticamente ejecutables ARM64 hijos. Para el smoke completo
  se desactivaron las cachés de módulos; así pasaron los cálculos. Los intentos de precompilar
  con el QEMU sin wrappers fallaban en `EPIPE`/`lld`; en el rootfs de prueba, wrappers
  temporales para Julia y LLD permitieron precompilar SparseArrays y SuiteSparse. No se cambió
  el paquete para hacer esta emulación.

**Validación física parcial:** el 2026-11-30 el usuario confirmó en Termux real el smoke base
(plataforma bionic, BLAS, SparseArrays y LibGit2) y `Pkg.add("FFTW")` seguido de `fft/ifft`:
`FFTW: PASS`. Para FFTW usó `TermuxRegistry`, `JLLWrappers` 1.8.2, el artefacto bionic del
release `fftw-bionic` y su override UUID/nombre. Esa release anterior no incluía la configuración
en el `.deb`; los runs `46472499351` y `46476708196` publicaron después las candidatas de fábrica.
La primera instalación limpia con `r2` pasó, según la prueba registrada a continuación. La batería completa de
`scripts/device-smoke.sh`, los 37 overrides y los consumidores siguen pendientes. QEMU tampoco
valida el kernel Android ni el linkerconfig. El paquete estable `julia-latest` sigue intacto.

Para limitar consumo en esa prueba, `scripts/device-smoke.sh` ahora incluye el `tcr` clonado
de `Leonisaurov/tcr` (commit `a2b6689`). Las llamadas a Julia/juliac usan prioridad baja,
un job/hilo, máximo 1536 MB de RSS y guardia de 512 MB de memoria disponible; los umbrales
se pueden subir con `TCR_RSS_LIMIT_MB`, `TCR_MIN_RAM_MB` y `TCR_JOBS`. El script completo aún
no se ha corrido en Termux; la evidencia física anterior procede de pruebas manuales acotadas.

## 2026-11-30 — FFTW verificado en Termux físico

- Tras actualizar las librerías de Termux, `curl` informó `libcurl/8.23.0` y Julia pudo cargar
  `Pkg` (`Pkg: OK`). Antes, `libcurl` no encontraba un símbolo de `ngtcp2`, un desajuste del
  entorno Termux que impedía importar `Pkg`.
- El primer `Pkg.add("FFTW")` sin el registro/artefacto portados falló como se esperaba: el
  entorno solo había resuelto `JLLWrappers` 1.8.0 y no tenía override para el hash glibc.
- Con `TermuxRegistry` y `JLLWrappers` 1.8.2, el artefacto publicado
  [`fftw-bionic`](https://github.com/Leonisaurov/julia-termux/releases/tag/fftw-bionic) y el
  override para `FFTW_jll`, `Pkg.add("FFTW")` instaló FFTW 1.10.0/FFTW_jll 3.3.12+0 y
  `@test ifft(fft(x)) ≈ x` terminó con **`FFTW: PASS`**. La prueba usó un vector complejo de
  cuatro elementos, un hilo y una tarea de precompilación.
- Sigue pendiente ejecutar el smoke completo del repo en ese teléfono y validar los 37 JLLs.

## 2026-11-30 — Primera instalación FFTW de fábrica confirmada

El usuario instaló la candidata `julia-bionic-factory-preview-20261130-r2` y
ejecutó `Pkg.add("FFTW")` con `JULIA_DEPOT_PATH` compuesto solo por un depot nuevo
y `$PREFIX/share/julia`. El primer add encontró General automáticamente, precompiló
las dependencias y produjo `FFTW first-run: PASS` para `ifft(fft(x)) ≈ x`, con un
hilo Julia/OpenBLAS bajo `tcr`. En la misma salida `oneTBB_jll` apareció con `✗`;
eso no impidió que `using FFTW` ni la FFT funcionaran. El log detallado de ese
subpaquete no se compartió. La causa se aisló al revisar los metadatos: el
`Artifacts.toml` upstream no contiene una entrada Android y el wrapper
`aarch64-linux-gnu-cxx11.jl` intenta cargar `libtbb.so.12`, `libtbbmalloc.so.2` y
`libtbbmalloc_proxy.so.2` durante la inicialización.

## 2026-11-30 — Artefacto oneTBB para Bionic

- El primer build (`46508187815`) compiló el 93 % y falló al enlazar `libtbbmalloc`:
  LLD rechazó símbolos del mapa Linux que no se generan en ARM/Android. Se añadió
  `--undefined-version`, conservando el mapa de exportaciones para los símbolos
  presentes.
- El segundo build (`46509227678`) pasó: las tres bibliotecas JLL cargaron en el
  prefijo Bionic y un programa nativo completó `parallel_for` (**`oneTBB Bionic: PASS`**).
- Release del artefacto:
  [`onetbb-bionic`](https://github.com/Leonisaurov/julia-termux/releases/tag/onetbb-bionic),
  `onetbb-bionic-2023.1.0-aarch64.tar.gz`, SHA-256
  `2cd5da3d91cac690a05bb15cb431df80ec988c436aef91506978fa3234cbc2f0`.
- El inyector de defaults fija ese checksum, agrega el override para el UUID de
  oneTBB_jll y comprueba los tres productos. `device-smoke.sh --network` instala
  explícitamente `FFTW` y `oneTBB_jll` en el depot vacío. El run `46510315034`
  publicó r3 con verificación de CI verde.

## 2026-11-30 — First-run de FFTW y oneTBB confirmado en Termux

El usuario instaló la candidata r3 y repitió desde un depot nuevo el comando de
verificación que añade `FFTW` y `oneTBB_jll`, carga explícitamente los tres productos
de oneTBB y prueba `ifft(fft(x)) ≈ x`. El log informó 10 dependencias precompiladas,
no mostró fallos de `oneTBB_jll` y terminó con **`FFTW + oneTBB first-run: PASS`**.
Quedan pendientes el smoke completo del repositorio y la validación de los otros
37 overrides/consumidores.

## 2026-12-03 — AVD Android agregado como etapa final

- `probe-native-termux` ahora encadena cuatro gates: sonda QEMU, comprobación
  del toolchain en el rootfs Bionic ARM64, smoke de Julia y las librerías de
  fábrica, y finalmente un emulador Android ARM64. El AVD depende del smoke
  completo, así que no arranca hasta que pasan todos los gates anteriores. El
  flujo es manual; los builds normales no descargan ni arrancan un AVD.
- La última etapa usa `ReactiveCircus/android-emulator-runner` v2 fijado por
  commit, Android API 30 con imagen `arm64-v8a`, dos núcleos y 3 GiB de RAM.
  Corre en `macos-15` (M1 ARM64) para que el guest Android y el host compartan
  arquitectura; no usa QEMU para emular CPU y deja que macOS use su hypervisor.
  Instala el APK debug verificable de Termux,
  el paquete Julia ya publicado y ejecuta `device-smoke.sh --network --runtests`
  y la aceptación de las 22 librerías con `tcr` (un hilo, RSS máx. 2560 MiB,
  reserva de 512 MiB dentro de un guest de 3 GiB).
  No recompila Julia ni LLVM desde fuentes; instala el `clang` binario de Termux
  para la prueba pequeña de `juliac`.
- La verificación local de YAML y shell pasa; el gate local de receta no pudo
  correr en este Cloud porque no existe el prefijo Termux bajo
  `/data/data/com.termux/files/usr`. El mismo gate corre dentro del job rootfs
  antes de que el emulador pueda arrancar.
- El primer dispatch llegó al gate QEMU y falló antes de ejecutar el binario:
  Ubuntu 24.04 no instaló `qemu-aarch64` con `qemu-user-static`. Cambié la
  dependencia a `qemu-user`, que expone el ejecutable invocado, y volví a
  despachar la cadena para validar antes de Android.
- En el segundo dispatch QEMU y rootfs pasaron. El smoke de Julia completó 31
  checks y falló una aserción del propio script: `big("...")` no acepta texto
  en Julia 1.12. La cambié por `parse(BigInt, "...")`; la etapa Android se
  mantuvo omitida por la dependencia al smoke.
- En el tercer dispatch QEMU, rootfs, smoke y aceptación estricta pasaron. El
  preflight Android recibió HTTP 403 al consultar la API pública de releases,
  antes de arrancar el AVD. Añadí `GITHUB_TOKEN` de solo lectura a esa consulta
  para evitar el límite anónimo del runner.
- En el cuarto dispatch (`47060734580`), QEMU, rootfs, los checks del paquete,
  la aceptación estricta y la descarga/verificación del APK y `.deb` pasaron.
  El AVD no pudo arrancar porque se intentó ejecutar un guest `arm64-v8a` en el
  runner `ubuntu-24.04` x86_64 con aceleración desactivada; el log confirma que
  QEMU2 no admite ese guest en un host x86_64. Cambié el job final a
  `macos-15` (M1 ARM64), comprobé explícitamente `uname -m`, quité la opción
  exclusiva de aceleración Linux y reduje la RAM asignada al AVD de 4 a 3 GiB.
  El emulador real aún debe pasar en una nueva ejecución.
- En el quinto dispatch (`47065329557`), todos los gates previos volvieron a
  pasar, incluido el smoke completo de Julia en 10m12s. `macos-15` confirmó
  `arm64` y descargó los dos artefactos, pero el AVD reportó `HVF error:
  HV_UNSUPPORTED`: las VMs macOS de GitHub no exponen Hypervisor.Framework al
  Android guest. El proceso terminó y `adb` esperó hasta el timeout de 15 min.
  La API oficial de Android ofrece TCG (`-accel off`) para este caso, aunque es
  software lento y requiere `ANDROID_I_WANT_MY_TCG=yes`. El sexto dispatch
  probó ese modo con dos núcleos, 3 GiB y el mismo timeout; tampoco inició.
  Véase la actualización fechada más abajo.

## 2026-12-03 — Hosted ARM64 AVD limitation and API 35 fallback

- The sixth dispatch (`47070149422`) repeated the earlier passing QEMU, Bionic
  rootfs, Julia smoke and factory-cache gates. It set
  `ANDROID_I_WANT_MY_TCG=yes` and passed `-accel off` to the AVD, but the
  emulator still attempted HVF, exited before boot, and ADB reached the
  15-minute timeout. Do not repeat ARM64-on-macOS/TCG or extend that timeout;
  the hosted macOS VM does not support that route.
- The final job now uses `ubuntu-24.04` with KVM and the API 35 x86_64 AVD.
  Termux x86_64 runs natively in Android; PRoot/QEMU user-mode executes the
  exact ARM64 Julia `.deb` in the pinned Bionic guest. This follows the API 35
  ARM ABI-translation route documented in
  [android-emulator-runner issue #458](https://github.com/ReactiveCircus/android-emulator-runner/issues/458).
- Resource caps: the x86_64 emulator gets two vCPUs, 3 GiB RAM, 512 MiB heap,
  an 8 GiB virtual disk, a 10-minute boot limit and a 60-minute job limit. The
  preceding QEMU probe remains capped at 120 seconds and `nice 19`; Julia stays
  under `tcr` (one job, 2560 MiB RSS, 512 MiB reserve). The workflow is manual,
  and the AVD remains the last dependent job. The API 35 execution is not yet
  validated; it must complete the actual ARM64 Julia tests before this can be
  called an Android pass.
- The first run of this new configuration (`47075413719`) again passed QEMU,
  rootfs and the complete Julia/factory-cache smoke in 7m59s. The final job
  stopped in its KVM permission preflight before downloading the APK or
  starting the AVD. The step checked `/dev/kvm` but did not log whether the
  device was absent or only inaccessible. It now tries loading the KVM kernel
  module, sets the device mode directly, logs the node, and refuses TCG if KVM
  is still unavailable; the AVD also explicitly requires hardware acceleration.

## 2026-12-03 — API 35 Android AVD validates the ARM64 factory cache

- Full run [`47108083434`](https://github.com/Leonisaurov/julia-termux/actions/runs/47108083434)
  passed all four jobs on commit `8a9dbdb`: QEMU Bionic probe, Termux Bionic
  rootfs/toolchain probe, ARM64 Julia package tests and strict factory-cache
  acceptance, then the Android emulator smoke. This is the first successful
  Android AVD run of the actual ARM64 Julia acceptance, not just an ELF/rootfs
  probe.
- The final job used `ReactiveCircus/android-emulator-runner` on an x86_64
  GitHub runner with KVM and Android API 35. Termux x86_64 ran natively in the
  AVD. It installed the pinned x86_64 Termux APK, extracted its exact bootstrap
  as the app UID, and installed an offline bundle of 46 prebuilt Termux `.deb`
  packages (20.5 MiB), each SHA-256 checked against the x86_64 `Packages`
  index. The bundle includes PRoot, `qemu-user-aarch64`, and util-linux for
  `tcr`; emulator DNS/mirror access is not needed.
- The AVD then used PRoot and QEMU user-mode to run the exact published Julia
  1.12.6 aarch64 `.deb` in the pinned Bionic ARM64 guest. The already validated
  Julia factory depot was transferred unchanged from the ARM64 smoke job; no
  Julia, LLVM, or Julia package build ran in the emulator. `tcr` limited the
  guest to one job, nice 19, a 1536 MiB RSS ceiling, a 512 MiB RAM reserve, and
  bounded command timeouts. AVD limits remain two vCPUs, 3 GiB RAM, 512 MiB
  heap, 8 GiB disk, a 10-minute boot limit, and a 60-minute job limit. The
  workflow still schedules this job last, after the QEMU/rootfs/package gates.
- The log confirms Julia 1.12.6, 22 pinned factory roots and acceptance passes
  for JSON/StaticArrays/StatsBase/Unitful/DataFrames/Roots, FiniteDiff/QuadGK,
  CSV/Tables/CategoricalArrays/PrettyTables, Graphs/Distances/Interpolations/
  BenchmarkTools, Termux BLAS, FFTW Float64/Float32/real/2D/plans, and the
  oneTBB scalable allocator. It ends with `ANDROID EMULATOR ARM64 FACTORY
  SMOKE: PASS` and `PASS: no package images were compiled in the empty depot`
  under `--compiled-modules=strict --pkgimages=existing`.
- The preceding attempts exposed and fixed the emulator-only setup issues:
  `47097432490` found unavailable Termux mirrors, so tools are now host-downloaded
  with index hashes and installed offline; `47100045434` found that the app
  cannot create staging subdirectories in `/data/local/tmp`, so extraction
  moved under Termux `$HOME`; `47103622726` stopped at the OpenSSL conffile
  prompt, so dpkg now preserves the bootstrap conffile noninteractively. The
  successful run also exposed and fixed host absolute paths passed to PRoot;
  guest commands, `JULIA_DEPOT_PATH`, and project paths now use the canonical
  `/data/data/com.termux/files/usr` paths inside the ARM64 root.

## 2026-12-05 — i686 assembler collision and ARMv7 ABI blocker

- The full i686 build (`47553935105`) and ARMv7 build (`47554833975`) both
  finished with failure; neither uploaded an executable Julia package. The
  rootfs/native-shell and no-compile recipe gates had passed, so these are
  compiler/build issues rather than failures to start the target userland.
- i686 completed LLVM and reached Julia's host-only Flisp build. The Termux
  prefix is first on `PATH`, so host `/usr/bin/gcc` found Termux's `as` instead
  of Ubuntu's GNU assembler. The log reports `as: unrecognized option '--64'`
  followed by misleading `Broken pipe` diagnostics. The workflow now performs
  a tiny host-GCC probe with the prefix on `PATH` and `COMPILER_PATH=/usr/bin`,
  then keeps that host assembler search path for the build. A local probe with
  the same hostile `PATH` failed without `COMPILER_PATH` and passed with it;
  the corrected i686 package build still needs a new Actions run.
- ARMv7 resumed its source checkpoint, but Julia 1.12.6 rejected the target
  because `__ARM_PCS_VFP` is missing (`abi_arm.cpp` requires VFP procedure-call
  support). Termux's Android ARMv7 ABI is softfp; forcing hard-float would
  change calling conventions against Bionic and Termux libraries. The same
  compile also showed ARM unwind-registration code referring to libunwind types
  while the recipe disables libunwind. The unwind guard can be patched, but it
  does not resolve the softfp/hard-float ABI incompatibility. Do not spend
  another full ARMv7 build until Julia has a correct softfp ABI implementation;
  ARMv7 remains unsupported and must not be advertised or published.
- These results do not affect the validated aarch64 package, the r9 factory
  caches, or the successful x86_64 build. The four rootfs/preflight gates prove
  target userland execution only; they do not prove Julia runtime support on an
  ABI.

## 2026-12-06 — ARMv7 Android softfp candidate

- The ARMv7 candidate now describes Termux's actual `armeabi-v7a` ABI. The
  Julia triplet is `armv7l-linux-androideabi-cxx11`; the compiler retains VFP/
  NEON instructions while C calls use the Android softfp core-register
  convention. The hard-float Linux classifier remains unchanged. A separate
  guard avoids compiling ARM `.ARM.exidx` registration while this package
  disables libunwind.
- Android's NDK ABI guide and Termux's own toolchain setup confirm that
  `armeabi-v7a` uses `-mfloat-abi=softfp`: `float` values travel in integer
  registers and `double` values in integer register pairs, while floating-point
  instructions remain available. Julia's ARM developer guide's warning about
  unsupported soft-float is why this remains an experimental candidate until
  the actual C↔Julia ABI smoke passes.
- Replayed all 33 top-level Julia package patches against a clean Julia 1.12.6
  source tarball. The normalizer now returns the expected ARMv7, aarch64 and
  i686 Termux triplets; the GNU hard-float normalization remains unchanged.
  `scripts/lint-workflows.sh`, `scripts/check-architecture-config.sh`, shell
  syntax checks and `git diff --check` pass.
- Hosted no-compile run [`47590420463`](https://github.com/Leonisaurov/julia-termux/actions/runs/47590420463)
  passed on the native ARM runner. It applied all 33 package patches, passed
  configure/Make.inc, verified every system soname, and derived
  `armv7l-linux-androideabi-cxx11` from the patched Julia source. The gate did
  not compile Julia or LLVM.
- The candidate adds a bounded C↔Julia smoke for `Float32`, `Float64`, a
  by-value struct and callbacks. Package compilation and this runtime smoke are
  pending; ARMv7 remains experimental until both pass. The next build reuses
  the matching rootfs from run `47551166627` and the reviewed
  termux-packages commit `f1a82df22a199347de0b505a9cfa1b664fa9b7a1` so its
  restored LLVM checkpoint can be verified and continued.

## 2026-12-06 — ARMv7 loader trampoline mapping

- The ARMv7 build in run [`47591727479`](https://github.com/Leonisaurov/julia-termux/actions/runs/47591727479)
  passed the native rootfs, recipe and checkpoint-migration gates. The FIFO
  jobserver fix also let LLVM and Julia's C/C++ objects build; the earlier
  `duping jobs pipe: Bad file descriptor` did not recur. It reached the
  `libjulia-internal.so` link at about 38 minutes, then failed on undefined
  `jl_*` codegen symbols.
- The link log and Julia 1.12.6 `cli/Makefile` identify the cause: Termux clang
  sets `ARCH=armv7a`, while Julia provides the loader trampoline file as
  `cli/trampolines/trampolines_arm.S`. The unmodified Makefile therefore left
  out `cli/loader_trampolines.o`, so `libjulia.so` had no loader stubs for the
  codegen symbols imported by `libjulia-internal.so`.
- Added `cli-loader-armv7a-trampolines.patch`. It preserves the target `ARCH`
  for the ABI and maps only the loader source selector (`armv7a`/`armv7l` to
  `arm`). The ARM checkpoint migration applies this patch and discards any
  stale loader trampoline objects so `make -c` rebuilds the object and relinks
  `libjulia.so`.
- Extended `scripts/rehearse-recipe.sh` to query Julia's patched `cli/Makefile`
  with the configured `Make.inc`; the gate now checks that the matching source
  and `loader_trampolines.o` are actually selected. A red/green Make probe
  against the pinned source, with the existing Termux CLI patch applied first,
  reproduced the omitted object before the fix and selected
  `trampolines_arm.S` after it. Workflow lint, the four-ABI configuration gate,
  shell syntax and whitespace checks pass locally.
- This makes the ARMv7 package patch count 34. Next: run the native ARM no-
  compile gate, then resume from the saved LLVM checkpoint using rootfs run
  `47551166627` and termux-packages commit
  `f1a82df22a199347de0b505a9cfa1b664fa9b7a1`. ARMv7 remains experimental until
  the executable package and C↔Julia softfp smoke pass.

## 2026-12-06 — ARMv7 Base sysimage NULL loader name

- The next full ARMv7 build (`47597161363`) now linked `libjulia.so`,
  `libjulia-internal.so` and `libjulia-codegen.so`; it reached Base sysimage
  bootstrap and failed in `binaryplatforms.jl` with `cannot convert NULL to
  string`. This confirms the trampoline omission is fixed and exposes the next
  independent Bionic issue.
- Julia 1.12.6 `base/libdl.jl` calls `unsafe_string(di.name)` unconditionally
  inside its `dl_iterate_phdr` callback. Android Bionic documents
  `dlpi_name` as nullable and its static implementation explicitly supplies
  NULL for the main executable ([Bionic source](https://android.googlesource.com/platform/bionic/%2B/ab44f52/libc/bionic/dl_iterate_phdr_static.c),
  [Bionic `link.h`](https://android.googlesource.com/platform/bionic/%2B/refs/heads/main/libc/include/link.h)).
  The recipe patch now maps a NULL name to an empty string, which Julia's
  `dllist()` already filters. The no-compile rehearsal checks that the guard is
  present after patch application. The reviewed ARM checkpoint migration also
  applies this new source patch before continuing `make -c`.
- Two ARM gate retries (`47600664284`, `47600976864`) failed before reaching
  the Bionic probe: invoking 32-bit `apt` directly on the native ARM64 runner
  intermittently returned `wrong ELF class` and a shell `Syntax error`. The
  materialised CI prefix is deliberately offline and its full package closure
  is already extracted and recorded as installed, so native `arm`/`i686` now
  use a narrow host-side apt shim that verifies the requested package against
  that dpkg database. QEMU and 64-bit runs retain the real Termux apt. This
  shim is confined to disposable CI prefixes; Termux devices still use apt.
- Local validation: workflow lint, all four ABI configuration checks, shell
  syntax, patch application against the exact Julia 1.12.6 source file, and a
  positive test of the offline apt shim passed. ARMv7 gate
  [`47601578726`](https://github.com/Leonisaurov/julia-termux/actions/runs/47601578726)
  then passed prefix materialisation, compiled only the tiny Bionic C probe,
  measured `dl_iterate_phdr entries=4 null_names=1`, and passed the complete
  recipe rehearsal without compiling Julia or LLVM. The matching i686 gate
  [`47601857356`](https://github.com/Leonisaurov/julia-termux/actions/runs/47601857356)
  also passed in 3m24s without compiling. Full ARMv7 build
  [`47601829932`](https://github.com/Leonisaurov/julia-termux/actions/runs/47601829932)
  resumed from the existing checkpoint with rootfs run `47551166627` and
  Termux packages commit `f1a82df22a199347de0b505a9cfa1b664fa9b7a1`, but
  failed during Base sysimage generation as described below.

## 2026-12-06 — ARMv7 LLVM fminimum sysimage failure

- Run `47601829932` completed after about 36 minutes. Rootfs, package versions,
  checkpoint migration, LLVM and Julia object compilation all passed. Base
  sysimage generation then aborted in the radix sort chunk heuristic with
  `LLVM ERROR: Cannot select: f64 = fminimum` at `base/math.jl:835`. This is
  LLVM 18.1.7's 32-bit ARM instruction selector, not memory pressure, zram or
  job parallelism.
- Julia defines IEEE `min`/`max` through `min_float`/`max_float` intrinsics,
  which become LLVM `fminimum`/`fmaximum`. The generic `AbstractFloat`
  comparison implementations immediately above them already preserve NaN and
  signed-zero behavior. Added `base-math-armv7-fallback.patch32` to retain those
  generic methods on ARMv7 and keep the intrinsics on other architectures.
  Checkpoint migration applies this patch to the saved source before `make -c`;
  the ARM no-compile rehearsal also verifies it was applied.
- The rehearsal previously selected `*.patch32` from the ambient
  `TERMUX_ARCH_BITS`, which can be unset on a local invocation. It now uses the
  architecture width derived from `REHEARSAL_ARCH`, so the ARM gate cannot
  silently skip the new patch. Workflow lint, all-ABI config checks, shell
  syntax, `git diff --check`, and a patch replay against the exact Julia 1.12.6
  tarball source pass. The full no-compile rehearsal and resumed ARMv7 build
  still need to run on Actions before this workaround is accepted.
- ARMv7 remains experimental: no executable package or C↔Julia ABI smoke has
  passed yet. Do not advertise or publish it until those gates are green.

## 2026-12-06 — ARMv7 host apt-shim determinism

- The first resumed build after the math fallback (`47606540805`) stopped in
  prefix materialisation, before restoring or compiling the Julia checkpoint.
  The offline apt shim ran `awk` with the Termux prefix first on `PATH`, so one
  ARM64 runner selected the ARMv7 Bionic `awk` and failed with `Exec format
  error`. The preceding gate-only runner happened to execute that tool, which
  made this failure runner-dependent.
- The shim now calls the host `/usr/bin/awk` explicitly when reading the
  target dpkg status database. This is only a CI prefix check; package content
  and Termux's on-device apt are unchanged. The failure cost about 2m20s and
  did not touch the saved Julia/LLVM checkpoint. Re-run the ARM gate before
  resuming the existing checkpoint.

## 2026-12-06 — ARMv7 compiler architecture tag correction

- Full build `47607196916` reused the checkpoint and compiled for about 32
  minutes, then Base sysimage generation still failed on LLVM `fminimum` at
  `base/math.jl:836`. The checkpoint migration and patch application both
  succeeded, so the previous source-level guard did not match the architecture
  identifier used by this build.
- The Termux compiler's `-dumpmachine` starts with `armv7a`, which Julia's
  [`Make.inc`](https://github.com/JuliaLang/julia/blob/v1.12.6/Make.inc) uses
  for `ARCH` and the [`src/Makefile`](https://github.com/JuliaLang/julia/blob/v1.12.6/src/Makefile)
  embeds as `JL_BUILD_ARCH`, and therefore `Sys.ARCH`; the earlier fallback only
  excluded `:armv7l`. Updated the guard to cover both `:armv7a` (Termux) and
  `:armv7l` (canonical Julia/Linux). The rehearsal now checks the exact tags
  against the selected prefix's `clang -dumpmachine`, and verifies the generic
  IEEEFloat comparison methods remain available, so a textual check cannot
  pass while missing Termux's actual build tag.
- Research and source verification used the pinned Julia 1.12.6 `Make.inc`,
  `src/Makefile`, `base/math.jl`, plus the complete Actions log for run
  `47607196916`. Re-run the ARM and i686 no-compile gates, then launch both
  architecture builds from the same reviewed commit. The failed run did not
  replace the saved ARM LLVM checkpoint.
- The complete log for i686 run `47581119155` confirms its separate blocker in
  Julia's pinned [`src/crc32c.c`](https://github.com/JuliaLang/julia/blob/v1.12.6/src/crc32c.c):
  Clang's register allocator cannot satisfy the three-way CRC32C inline
  assembly operands in `src/crc32c.c` for 32-bit x86. The fix guards only the
  three-way CRC loops to x86_64 and rehearses the existing sequential CRC32
  instruction path on i686 before resuming its checkpoint.
- Added that i686-only `*.patch32` and checkpoint migration: the x86_64
  three-way loops stay unchanged, i686 retains Julia's sequential CRC32
  hardware path, and stale CRC object files are removed before `make -c`.
  The source patch replay, guard check, workflow lint, all-ABI configuration,
  shell syntax and whitespace gates pass locally. Remote gates/builds still
  need to run before either 32-bit ABI can be called supported.

## 2026-12-06 — ARMv7 FastMath and i686 atomic link failures

- The parallel build run [`47611179451`](https://github.com/Leonisaurov/julia-termux/actions/runs/47611179451)
  failed on ARMv7 after LLVM and Julia's object files completed: Base sysimage
  generation still lowered `Base.FastMath.min_fast` at `base/fastmath.jl:172`
  to unsupported LLVM `fminimum`. The previous fallback only covered ordinary
  `Base.min`/`Base.max` in `base/math.jl`.
- Extended `base-math-armv7-fallback.patch32` to route ARMv7 `min_fast` and
  `max_fast` through Base's comparison fallback while retaining the intrinsic
  implementations on other architectures. Extended the ARM recipe gate to
  require both fast-method fallbacks. The amended patch applies cleanly to the
  exact Julia 1.12.6 source tarball (pinned SHA256 verified).
- The parallel i686 build run [`47611179461`](https://github.com/Leonisaurov/julia-termux/actions/runs/47611179461)
  failed later, at `libjulia-internal.so` link, on undefined
  `__atomic_compare_exchange`. The pinned Termux `ndk-sysroot` recipe includes
  `libatomic.a` for `i386`; Android's NDK guidance says to link `-latomic` when
  an ABI's atomic helper is unresolved. This points to a missing link flag,
  but the i686 fix and build remain pending.
- Local workflow lint and four-ABI config checks pass. The ARM source patch
  replay and architecture guard pass. A full local recipe rehearsal cannot
  pass in this Cloud host: it has no Termux prefix/toolchain or Termux library
  packages, so its dependency-reality section correctly reports those missing;
  the matching no-compile gate must be rerun in the real Termux prefix on
  Actions before the next ARM compilation. Neither 32-bit ABI is supported yet.

## 2026-12-06 — preparar la matriz completa ARMv7/i686

- El run x86_64 [`47618569952`](https://github.com/Leonisaurov/julia-termux/actions/runs/47618569952)
  completó el `.deb`, el archivo Pacman, Julia + BLAS y el smoke nativo del
  emulador Android (API 35). Subió `julia-termux-x86_64`, SHA256 del artefacto
  `d4efa4be1d0a13ea5e95e33c0c68a4ad1dc96359d65ff094f194a13d707e7698`.
  Ese run seleccionó solo x86_64; ARMv7 no se programa automáticamente si se
  solicita una arquitectura individual. La opción `all` sí crea los cuatro
  jobs en paralelo y espera al emulador después de todos.
- El último ARMv7 completo (`47616359080`) superó compilación y sysimage, pero
  falló cuando Julia llamó `futimes`; Bionic lo incorporó en API 26 y Termux
  aún soporta API 24. Añadí `libandroid-utimes` como dependencia común y hago
  que `libjulia-internal.so` cargue su DSO mediante `DT_NEEDED`. El hook parchea
  tanto el prefijo que usa el smoke como el payload después de elf-cleaner.
  Las reutilizaciones AArch64 y x86_64 actualizan también el `.deb`, Pacman,
  el bundle y los checksums sin volver a compilar Julia/LLVM. El smoke ejecuta
  `Base.Filesystem.touch` tanto en el builder como en Android.
- El build i686 [`47611179461`](https://github.com/Leonisaurov/julia-termux/actions/runs/47611179461)
  falló al enlazar con `__atomic_compare_exchange` desde los atomics de 64 bits
  de los contadores globales del GC. La adaptación de CI fija en 8 bytes el
  alineamiento de la instancia global `gc_num` en i686, sin cambiar el layout
  ni el tamaño de `jl_gc_num_t`; migra el checkpoint quitando los dos objetos
  GC afectados, y el gate enlaza un probe C++ con `-z defs` antes de LLVM.
  Esta adaptación se contrastó con el parche de Julia que mantiene TUR para
  32-bit, adaptándolo al tipo/archivo de Julia 1.12.6.
- La raíz AArch64 del run `47551166627` no tiene artefacto subido; el builder
  usa en su lugar el fixture AArch64 ya fijado por SHA. Los rootfs verificados
  ARM, i686 y x86_64 siguen viniendo de ese run.
- Referencias: [Bionic API status](https://android.googlesource.com/platform/bionic/+/HEAD/docs/status.md),
  [Termux libandroid-utimes](https://github.com/termux/libandroid-utimes) y
  [TUR Julia 32-bit fixes](https://github.com/termux-user-repository/tur/blob/master/tur-on-device/julia/0004-arch-specific-fixes.patch).
  `bash scripts/lint-workflows.sh`, `bash scripts/check-architecture-config.sh`,
  `bash -n` y `git diff --check` pasan localmente. Los gates en los prefijos
  Termux de CI y las builds ARMv7/i686 aún están pendientes; estas ABI siguen
  siendo experimentales hasta que pasen el `.deb`, Pacman y los smoke.

## 2026-12-06 — velocidad de CI y smoke corregido

- Revisé la ruta de build publicada por Termux y la receta Julia de TUR. Termux cruza
  paquetes generales con su toolchain NDK; la receta de Julia de TUR declara
  explícitamente que no admite cross-compiling y se construye en el dispositivo.
  Por eso mantengo ejecución Bionic nativa para las cuatro ABI en vez de introducir
  una ruta cruzada de Julia no validada.
- El log del build x86_64 `47618569952` demuestra que zram sí funciona: cargó
  swap zstd de 16 GB con prioridad 100, y la compilación usó los 4 vCPU (no `-j1`).
  Esa build Julia/LLVM tomó aproximadamente 62 minutos. La matriz es paralela por
  ABI; ARMv7 e i686 compilan sobre kernels compatibles sin QEMU. El log ARMv7
  anterior también confirma zram activa (zstd, 16 GB) y los 4 vCPU; llegó al 88 %
  de LLVM en unos 18 minutos y el smoke falló a los 37 minutos por una instrucción
  `fminimum` que ahora cubre el parche ARMv7.
- El run de matriz `47627306461` se inició antes del arreglo del smoke: AArch64
  y x86_64 pasan arquitectura, dependencias y carga dinámica, pero el test llama
  incorrectamente `touch(::IOStream)`. Corregí la prueba para usar
  `Base.Filesystem.open`/ `touch(::Base.Filesystem.File)`; el código actualizado
  está en la rama y tendrá que validarse en una nueva ejecución. ARMv7 e i686 siguen
  compilando en esa ejecución; no se cancelan.
- La expansión de cachés Julia `47626650231` terminó con éxito. El siguiente
  intento de matriz usará el smoke corregido y conservará el paquete compilado en
  la caché aunque falle un smoke posterior.
- Fuentes contrastadas: [Termux: construcción de paquetes](https://github.com/termux/termux-packages/wiki/Building-packages),
  [receta Julia de TUR](https://github.com/termux-user-repository/tur/blob/master/tur-on-device/julia/build.sh)
  y [guía oficial de build de Julia](https://docs.julialang.org/en/v1/devdocs/build/build/).
