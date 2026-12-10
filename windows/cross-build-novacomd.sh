#!/bin/sh
#
# Cross-compiles novacomd.exe for 64-bit Windows in a Linux container (podman or docker, on macOS
# or Linux), as WINDOWS.md describes: Ubuntu 24.04's MinGW-w64 (gcc 13, msvcrt), libusb 1.0.27
# built static from its release source, novacomd linked static and stripped. No Windows machine needed.
#
#   windows/cross-build-novacomd.sh [output.exe] [version-stamp]
#
# The output defaults to windows/novacomd.exe; the stamp (novacomd -V says "novacomd-<stamp>")
# to redux-<SDK version>-<short commit>. The sources are copied into the container, so the
# checkout's own build folders are not touched. It builds what is committed plus any changes
# in the working tree; the release script runs it on a clean tree.
#
set -e
cd "$(dirname "$0")/.."
REPO=$(pwd)
OUT=${1:-windows/novacomd.exe}
case "$OUT" in /*) ;; *) OUT="$REPO/$OUT" ;; esac
VERSION=$(basename "$(readlink Current || echo Current)")
STAMP=${2:-redux-$VERSION-$(git rev-parse --short HEAD)}
LIBUSB=1.0.27
LIBUSB_SHA256=ffaa41d741a8a3bee244ac8e54a72ea05bf2879663c098c82fc5757853441575

ENGINE=$(command -v podman || command -v docker) ||
    { echo "cross-build-novacomd: needs podman or docker" >&2; exit 1; }
# The container writes into a folder of the checkout's (under the home folder, which podman's
# and Docker Desktop's VMs share), not the system's temp folder, which they may not.
WORK="$REPO/novacomd/build-novacomd-win-cross"
rm -rf "$WORK"; mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT
git ls-files -z novacomd | grep -zv '^novacomd/build-' | xargs -0 tar -cf "$WORK/src.tar"

"$ENGINE" run --rm -v "$WORK:/work" -e BUILDVERSION="$STAMP" docker.io/library/ubuntu:24.04 sh -ec "
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq >/dev/null
    apt-get install -y -qq gcc-mingw-w64-x86-64-posix binutils-mingw-w64-x86-64 make curl bzip2 ca-certificates >/dev/null
    cd /tmp
    curl -fsSL -o libusb.tar.bz2 https://github.com/libusb/libusb/releases/download/v$LIBUSB/libusb-$LIBUSB.tar.bz2
    echo '$LIBUSB_SHA256  libusb.tar.bz2' | sha256sum -c - >/dev/null
    tar -xjf libusb.tar.bz2
    cd libusb-$LIBUSB
    ./configure -q --host=x86_64-w64-mingw32 CC=x86_64-w64-mingw32-gcc-posix \
        --prefix=/opt/libusb --enable-static --disable-shared >/dev/null
    { make -s && make -s install; } >/work/libusb.log 2>&1 || { tail -40 /work/libusb.log; exit 1; }
    mkdir -p /src && tar -xf /work/src.tar -C /src
    cd /src/novacomd
    make spotless >/dev/null 2>&1 || true
    make host UNAME=UCRT64_NT-10.0 CC=x86_64-w64-mingw32-gcc-posix \
        LIBUSB_CFLAGS='-I/opt/libusb/include/libusb-1.0' LDFLAGS='-static -L/opt/libusb/lib' \
        >/work/make.log 2>&1 || { tail -40 /work/make.log; exit 1; }
    x86_64-w64-mingw32-strip -o /work/novacomd.exe build-novacomd/novacomd.exe
    chown -R $(id -u):$(id -g) /work   # rootful docker on Linux writes as root
"
mv "$WORK/novacomd.exe" "$OUT"
strings "$OUT" | grep -q "novacomd-$STAMP" ||
    { echo "cross-build-novacomd: $OUT does not carry the stamp novacomd-$STAMP" >&2; exit 1; }
echo "novacomd-$STAMP"
if command -v sha256sum >/dev/null; then sha256sum "$OUT"; else shasum -a 256 "$OUT"; fi | cut -d' ' -f1
