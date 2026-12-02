---
name: bionic-native-artifacts
description: Use when a Julia JLL artifact or native dependency must work on Termux Android/Bionic aarch64.
---

# Bibliotecas nativas en Bionic

## Diagnosticar antes de construir

1. Reproduce la selección con `HostPlatform()` Bionic/aarch64 y lee el
   `Artifacts.toml` y el wrapper JLL del paquete exacto. No supongas que un
   artefacto `aarch64-linux-gnu` sirve en Android.
2. Comprueba primero si Termux `main` ya ofrece la biblioteca requerida. Si el
   soname, ABI, símbolos y opciones coinciden, usa esa biblioteca y declara la
   dependencia Termux en el `.deb`.
   Un UUID/name override sólo redirige un hash después de que Artifacts.jl
   selecciona una variante compatible; no crea una variante Bionic ausente.
   Si el wrapper de Bionic cae a glibc, revisa además el hash exacto que ese
   wrapper selecciona y prueba un hash override, o añade metadatos Bionic
   explícitos al artefacto empaquetado.
3. Si se necesita compilar un artefacto Bionic, hazlo en CI ARM64 con las
   herramientas Termux y añade un smoke C/C++ que cargue cada soname y llame una
   función representativa. Nunca publiques como Android un binario glibc.

## Entrega y seguridad

- Fija fuente por commit y SHA256 (o por release y SHA256), registra licencia,
  productos, sonames y dependencias.
- El artefacto de Julia debe tener `git-tree-sha1`, SHA256 del tarball, URL HTTPS
  y versión exacta de su JLL en `support/termux/TermuxRegistry/BionicArtifacts.toml`.
- Integra el recurso mediante `support/termux/TermuxBionicArtifacts.jl` y el
  flujo de inyección. Si se reutiliza un paquete Termux en vez de descargar un
  tarball, declara su dependencia de runtime y guarda el override en la ruta
  absoluta estable bajo `$PREFIX/share/julia/termux/artifacts/`.
- Comprueba con `readelf -d`, carga del producto JLL y operación real. Revisa
  que no aparezcan `libc.so.6`, `libm.so.6`, `libstdc++.so.6` u otros sonames
  glibc en el ELF Bionic.
- Prueba desde una instalación limpia de la candidata y valida checksum,
  override y paquete cache-only. Anota que el rootfs CI no valida el kernel
  Android; una prueba física sigue siendo un gate separado.
