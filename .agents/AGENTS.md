# Agentes y skills de julia-termux

Lee este archivo junto con el `AGENTS.md` de la raíz. `PROGRESS.md` es la
fuente de verdad sobre qué versión está publicada y qué pruebas han pasado;
`ARCHITECTURE.md` describe el diseño del build.

## Entorno y límites

- El objetivo es Julia 1.12.6 sobre Termux/Bionic aarch64. Los paquetes se
  preparan en CI ARM64 y se instalan en el teléfono; no hagas precompilación
  pesada de Julia en el dispositivo.
- El runner ARM64 de CI valida ELF, linker y ABI Bionic sobre kernel Linux. No
  equivale a una prueba de Android físico ni de su kernel.
- Conserva las diferencias entre la release estable y la candidata Bionic.
  Revisa tag, commit y run antes de describir un paquete como publicado.
- Antes de lanzar CI, pasa `bash scripts/lint-workflows.sh` y
  `bash scripts/rehearse-recipe.sh`. No modifiques `packages/**` durante un run
  que mida otra hipótesis: esos cambios invalidan la caché cara de Julia.
- La expansión de bibliotecas reutiliza el runtime publicado. Mantén un solo
  job de precompilación y los límites de memoria fijados en `scripts/tcr`.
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
