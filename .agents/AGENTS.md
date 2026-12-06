# Agentes y skills de julia-termux

Lee este archivo junto con el `AGENTS.md` de la raíz. `PROGRESS.md` es la
fuente de verdad sobre qué versión está publicada y qué pruebas han pasado;
`ARCHITECTURE.md` describe el diseño del build.

## Entorno y límites

- El paquete estable y la candidata actualmente verificados son Julia 1.12.6
  sobre Termux/Bionic aarch64. La ampliación de receta contempla también
  `x86_64`, `i686` y `arm` (ARMv7), pero no declares esos paquetes soportados
  hasta compilar y pasar smoke en cada arquitectura. No hagas precompilación
  pesada de Julia en el dispositivo.
- El workflow experimental por ABI puede usar Perl/Flisp del host Ubuntu como
  generadores cuando el runner x86_64 no puede ejecutar sus equivalentes Bionic
  para `i686` y `x86_64`. Eso no habilita cross-compilar Julia o LLVM ni cambia
  el ABI Bionic del paquete.
- El workflow multi-ABI guarda un checkpoint solo cuando un build expira por
  timeout. Reutiliza exclusivamente el árbol `src` si coincide la huella de ABI,
  rootfs, receta, helpers, commit de termux-packages e índice Termux; continúa
  con `build-package.sh -c` sobre un prefijo recién materializado. Incluye el
  perfil y backend LLVM en la huella. Un checkpoint previo con todos los
  backends upstream puede estrecharse a la CPU Termux nativa; CMake reconfigura
  el árbol antes de continuar. No declares esa reanudación validada hasta ver
  guardar/restaurar el checkpoint en Actions.
- En `.github/workflows/build-multiarch-packages.yml`, elegir
  `architecture=x86_64` ejecuta solo x86_64. Usa `architecture=all` para crear
  los cuatro jobs (`aarch64`, `arm`, `i686`, `x86_64`) en paralelo; el smoke
  final Android espera a que todos pasen. Si se reutiliza un run histórico de
  rootfs sin artefacto AArch64, el builder usa el fixture ARM64 fijado por SHA
  en `.github/actions/termux-builder/action.yml`.
- Para iniciar la matriz desde un push sin abrir un build por cada cambio,
  modifica `.github/dispatch/multiarch-build.txt`. El trigger solo escucha ese
  archivo en `codex/bionic-artifacts-20261130`; reutiliza los artefactos
  AArch64/x86_64 fijados y el rootfs verificado. El disparador normal
  `workflow_dispatch` sigue disponible para elegir arquitectura y perfil.
- Bionic añadió `futimes` en API 26, pero Termux aún admite API 24. Julia llama
  `futimes` desde `Base.Filesystem.touch`; declara `libandroid-utimes` como
  dependencia de runtime y carga la biblioteca desde `libjulia-internal.so`.
  Al adaptar artefactos antiguos, verifica tanto `Depends` del `.deb` como
  `DT_NEEDED` y vuelve a generar Pacman, el bundle y todos sus checksums.
- El fallo i686 `__atomic_compare_exchange` puede surgir de la alineación de
  los contadores globales de GC en x86 de 32 bits. Mantén la alineación de 8
  bytes en la declaración y definición del global `gc_num`, sin cambiar la
  alineación ni el tamaño de `jl_gc_num_t`, para preservar su ABI. El gate
  i686 debe enlazar un probe C++ con `-z defs` antes del build pesado.
- El runner ARM64 de CI valida ELF, linker y ABI Bionic sobre kernel Linux. No
  equivale a una prueba de Android físico ni de su kernel.
- Conserva las diferencias entre la release estable y la candidata Bionic.
  Revisa tag, commit y run antes de describir un paquete como publicado.
- Antes de lanzar CI, pasa `bash scripts/lint-workflows.sh` y
  `bash scripts/check-architecture-config.sh` y
  `bash scripts/rehearse-recipe.sh`. El preflight de dependencias de cuatro
  arquitecturas no sustituye pruebas del runtime. No modifiques `packages/**` durante un run
  que mida otra hipótesis: esos cambios invalidan la caché cara de Julia.
- La expansión de bibliotecas reutiliza el runtime publicado. Mantén un solo
  job de precompilación y los límites de memoria fijados en `scripts/tcr`.
- La prueba de Android emulado es el último job de
  `.github/workflows/probe-native-termux.yml`: debe esperar a los probes QEMU,
  rootfs y smoke ARM64. El AVD x86_64 usa KVM; Termux x86_64 corre nativo y
  PRoot/QEMU user-mode ejecuta el rootfs ARM64. No habilites el fallback TCG
  del AVD. En el emulador, limita QEMU/Julia con `scripts/tcr`, un job, nice 19,
  límite RSS, reserva de RAM y timeout; instala sólo paquetes Termux prebuilt.
- Para el smoke del emulador, reutiliza el depot validado en el job ARM64 y
  exige `--compiled-modules=strict --pkgimages=existing` con un depot vacío al
  frente de `JULIA_DEPOT_PATH`. Conserva también el nombre del `julia-smoke.*`
  original al trasladar el depot: las imágenes de Julia pueden guardar rutas
  absolutas del entorno de precompilación. La prueba no debe compilar Julia,
  LLVM ni paquetes Julia.
- La prueba decisiva para cachés es un depot de usuario limpio con
  `--compiled-modules=strict --pkgimages=existing`; una prueba que deja
  precompilar no demuestra que el teléfono pueda descargar imágenes listas.
- No añadas un paquete sólo por su nombre. Comprueba su uso, dependencias,
  compatibilidad con Julia 1.12 y la disponibilidad de cada JLL en Bionic.
  Prefiere una biblioteca de Termux cuando su ABI y sus productos coincidan.
- No publiques una candidata antes de que el gate de receta, la precompilación,
  el smoke desde depot limpio, los checksums y el empaquetado hayan pasado.

## Skills del repositorio

Elige la skill adecuada y sigue todos sus pasos:

- [`factory-library-stack`](skills/factory-library-stack/SKILL.md): seleccionar
  paquetes Julia populares, fijar versiones y añadir aceptación funcional.
- [`bionic-native-artifacts`](skills/bionic-native-artifacts/SKILL.md): adaptar
  JLLs y bibliotecas nativas a Bionic con los paquetes de Termux cuando sea
  viable.
- [`factory-cache-release`](skills/factory-cache-release/SKILL.md): generar,
  probar, empaquetar y publicar el sidecar cache-only sin reconstruir Julia.
