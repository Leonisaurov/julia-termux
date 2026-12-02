---
name: factory-library-stack
description: Use when selecting, pinning, precompiling, or testing Julia packages for the Termux factory cache.
---

# Ampliar el stack Julia de fábrica

## Selección

1. Cubre una tarea que muchos proyectos hacen: intercambio de datos, tablas,
   estadística, álgebra numérica, diferenciación, optimización, grafos o
   interpolación. Prefiere librerías centrales con API mantenida.
2. Antes de añadirlas, revisa su `Project.toml`, las dependencias del registro
   General y los artefactos JLL. Busca explícitamente JLLs sin variante
   `aarch64-linux-android`; un árbol de fuentes Julia puro puede ocultar una
   dependencia binaria que falle al primer `using`.
3. Comprueba el UUID y la versión en General. Fija versión exacta para que el
   manifiesto y el sidecar sean reproducibles. Conserva compatibilidad con
   Julia 1.12 y `JULIA_CPU_TARGET=generic`.
4. Evita meter en una sola expansión stacks gráficos, GPU, solver externos o
   paquetes que compilen toolchains grandes. Sepáralos y valida sus artefactos
   nativos primero.

## Archivos que deben concordar

Mantén UUIDs y versiones en `smoke/factory-libraries/FactorySet.jl`. El
`Project.toml` enumera el mismo conjunto de dependencias directas; los scripts
de precompile/aceptación comparan con esa fuente. Además actualiza de forma
sincronizada:

- `smoke/factory-libraries/Project.toml`: nombre y UUID de cada dependencia.
- `smoke/factory-libraries/run.sh`: instalación del conjunto y verificación de
  cachés.
- `smoke/factory-libraries/acceptance.jl`: versión fija y operación real de
  cada biblioteca; no basta con importarla.
- `scripts/precompile-factory-packages.sh`: aserciones, comprobación de imágenes
  y manifiesto del sidecar.
- `scripts/smoke-bionic-cache.sh`: añade las dependencias al `Pkg.add` desde
  depots limpios y comprueba que ninguna caché opcional quede en el `.deb`.
- `smoke/factory-libraries/README.md`, `README.md` y `PROGRESS.md`: explica
  categorías cubiertas, run IDs y límites de lo probado.

Los bucles shell que exigen imágenes deben coincidir con las raíces de fábrica;
no cuentes `JLLWrappers` (se conserva en el `.deb`) ni `Zlib_jll` (stdlib de
Julia con override hacia zlib de Termux) como descargas del sidecar.

## Aceptación funcional

- CSV: parsea una tabla pequeña, valores faltantes y cabeceras; verifica la
  integración con DataFrames y su JLL de zlib.
- Tablas/DataFrames/CategoricalArrays: convierte una tabla, agrupa o filtra y
  comprueba los valores categóricos.
- Forward/finite differences: compara el gradiente de una función pequeña con
  el resultado analítico. No elijas dependencias de diferencias automáticas si
  `SpecialFunctions_jll` no tiene implementación Bionic validada.
- Grafos/distancias: ejecuta un camino conocido y verifica una métrica pequeña.
- Interpolación: comprueba puntos de la tabla y el resultado entre nodos.
- BenchmarkTools: ejecuta una muestra breve y determinista; no fijes tiempos de
  rendimiento como umbrales del smoke.
- DataStructures/StableRNGs/PrettyTables: ejercita operaciones pequeñas y
  reproducibles, sin medir rendimiento.

La aceptación se corre en un proyecto temporal y depot vacío. Carga los
módulos con `--compiled-modules=strict --pkgimages=existing`; una caché ausente
debe fallar en vez de compilar en el teléfono. Limita hilos/RSS con `scripts/tcr`.
