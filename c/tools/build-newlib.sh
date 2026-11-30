#!/bin/sh
# Build newlib-nano for the MC68008 (plain 68000 code, soft float) with the
# Homebrew m68k-elf-gcc, and install it in $PREFIX (default ~/opt/m68k-newlib).
#   brew install m68k-elf-gcc        (pulls in m68k-elf-binutils)
#   sh tools/build-newlib.sh
set -e
VER=${NEWLIB_VER:-4.5.0.20241231}
PREFIX=${PREFIX:-$HOME/opt/m68k-newlib}
SRC=${SRC:-$HOME/src}
mkdir -p "$SRC"
cd "$SRC"
[ -f newlib-$VER.tar.gz ] || curl -sSfLO https://sourceware.org/pub/newlib/newlib-$VER.tar.gz
[ -d newlib-$VER ] || tar xzf newlib-$VER.tar.gz
rm -rf build-newlib-m68k && mkdir build-newlib-m68k && cd build-newlib-m68k
../newlib-$VER/configure --target=m68k-elf --prefix="$PREFIX" \
    --disable-multilib --disable-newlib-supplied-syscalls --disable-libgloss \
    --enable-newlib-nano-formatted-io --enable-newlib-nano-malloc \
    --enable-newlib-reent-small --enable-lite-exit --enable-newlib-global-atexit \
    --disable-newlib-fvwrite-in-streamio --disable-newlib-fseek-optimization \
    --disable-newlib-wide-orient --disable-newlib-unbuf-stream-opt \
    --disable-nls \
    CFLAGS_FOR_TARGET="-mcpu=68000 -Os -g -ffunction-sections -fdata-sections -std=gnu17 -Wno-error=implicit-function-declaration -Wno-error=incompatible-pointer-types -Wno-error=int-conversion"
make -j"$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
make install
echo "newlib installed in $PREFIX/m68k-elf"
