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
- Los jobs de publicación deben usar el token automático de Actions
  (`${{ secrets.GITHUB_TOKEN }}` o `${{ github.token }}`) y declarar
  `contents: write`; un secret opcional puede sustituirlo por un token distinto
  y revocar la ruta automática que ya funcionó. Ante `Resource not accessible by
  integration`, compara el token y los permisos efectivos con el último job de
  publicación exitoso antes de cambiar settings o pedir un secret. Nunca
  consideres publicado un upload fallido.

## Cuidados de CI

- El workflow `Expand Julia factory cache` tiene su propio grupo de concurrencia;
  no empujes una segunda iteración mientras el run que valida esté activo.
- Si falla, conserva el log y clasifica la causa antes de editar y volver a
  ejecutar. No aumentes RAM ni abras paralelismo sin evidencia de un pico real.
- La aceptación ARM64/Bionic valida userspace/ABI, no sustituye la batería
  Android en un teléfono.
