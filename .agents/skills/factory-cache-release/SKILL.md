---
name: factory-cache-release
description: Use when building, validating, or publishing Julia Termux factory package caches and release bundles.
---

# Caché de fábrica y release

## Preparar una expansión

1. Lee el estado y los run IDs de `PROGRESS.md`. Usa como `base_release_tag`
   la candidata publicada más reciente con el runtime correcto.
2. Corre los gates locales obligatorios:

   ```bash
   bash scripts/lint-workflows.sh
   bash scripts/rehearse-recipe.sh
   git diff --check
   ```

3. Cambia sólo la hipótesis de esta expansión. Reutiliza el `.deb` publicado;
   no dispares el build completo de Julia/LLVM por cambios exclusivos al stack.
4. Mantén un hilo de precompilación, CPU target `generic` y los topes RSS/
   reserva de `scripts/tcr`. En dispositivos, limita a un hilo y no ejecutes
   `Pkg.precompile()` como parte del smoke.

## Validar

- Resolver, descargar y precompilar en runner ARM64/Bionic.
- Desde un depot usuario vacío, instalar por `Pkg.add` y cargar todo el set con
  `--compiled-modules=strict --pkgimages=existing`.
- Prueba que el sidecar se descargue al agregar primero una raíz pura del set
  curado, como Tables, sin FFTW/oneTBB; un paquete ajeno al set no debe
  descargarlo. Verifica el marcador y `.ji`.
- Prueba operaciones funcionales, bibliotecas nativas, checksum, bundle y
  package managers. El build limpio no debe depender de caches residuales del
  runner ni del dispositivo.
- Publica sólo el artefacto de un run exitoso y ya verificado. El nombre de tag,
  sidecar URL/SHA, catálogo Termux, workflow, release notes y docs deben
  coincidir. Mantén la candidata como pre-release y no muevas `julia-latest`.
- `expand-factory.yml` construye y sube artefactos; la publicación corre desde
  `main`. En `workflow_dispatch`, usa `release_tag`
  (`julia-bionic-factory-preview-YYYYMMDD-rN`) y pon `publish=true` para que el
  evento `workflow_run` inicie el publisher automáticamente al pasar la
  aceptación. Con `publish=false`, el artefacto queda sin publicar; para
  recuperarlo después, ejecuta `Publish validated factory bundle from main`
  con `source_run_id`, `artifact_name` (`julia-termux-factory-rN`) y
  `release_tag`. El publisher valida run, rama, workflow, artefacto, revisión y
  checksums; usa el `GITHUB_TOKEN` nativo de `main`, fija la release al SHA de
  origen y descarga todos los assets para verificar sus hashes. No toca
  `julia-latest`.
- Las credenciales de la integración pueden crear un borrador de release, pero
  su subida de assets a `uploads.github.com` devuelve 401. El publisher desde
  `main` ya pasó la subida con `GITHUB_TOKEN`; no publiques assets desde el
  token local de integración. Si vuelve `Resource not accessible by
  integration`, conserva el artefacto y verifica permisos efectivos/logs antes
  de editar la publicación. Nunca consideres publicado un upload fallido.

## Cuidados de CI

- El workflow `Expand Julia factory cache` tiene su propio grupo de concurrencia;
  no empujes una segunda iteración mientras el run que valida esté activo.
- Si falla, conserva el log y clasifica la causa antes de editar y volver a
  ejecutar. No aumentes RAM ni abras paralelismo sin evidencia de un pico real.
- La aceptación ARM64/Bionic valida userspace/ABI, no sustituye la batería
  Android en un teléfono.
