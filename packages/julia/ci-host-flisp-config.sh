#!/usr/bin/env bash
set -euo pipefail

source_dir=${1:?usage: ci-host-flisp-config.sh <julia-source-directory>}
host_multiarch=$(/usr/bin/gcc -print-multiarch)
host_libdir="/usr/lib/$host_multiarch"

for file in /usr/bin/gcc /usr/bin/g++ /usr/bin/ar /usr/bin/ranlib \
	/usr/include/uv.h /usr/include/utf8proc.h \
	"$host_libdir/libuv.so" "$host_libdir/libutf8proc.so"; do
	[ -e "$file" ] || {
		printf 'missing x86_64 host Flisp dependency: %s\n' "$file" >&2
		exit 2
	}
done

touch "$source_dir/Make.user"
printf '\noverride USE_CROSS_FLISP := 1\n' >> "$source_dir/Make.user"

cat > "$source_dir/Make.host.user" <<EOF
# Host-only settings for Julia's build-time Flisp generator on Ubuntu x86_64.
override CC := /usr/bin/gcc
override CXX := /usr/bin/g++
override AR := /usr/bin/ar
override RANLIB := /usr/bin/ranlib
# Termux's package builder exports target Bionic flags into recursive make.
# Keep those include and library paths away from this host-only generator: GCC
# must not parse Bionic's Clang-specific headers or link against target libs.
override CFLAGS :=
override CPPFLAGS :=
override CXXFLAGS :=
override LDFLAGS :=
override CXXLDFLAGS :=
override LIBUV := $host_libdir/libuv.so
override LIBUV_INC := /usr/include
override LIBUTF8PROC := $host_libdir/libutf8proc.so
override UTF8PROC_INC := /usr/include
EOF

printf 'Configured host Flisp: %s\n' "$host_multiarch"
