#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FFMPEG_VERSION="7.1.1"
CACHE_PREFIX="$HOME/Library/Caches/melo-ffmpeg/${FFMPEG_VERSION}-arm64"
PREFIX="$PROJECT_ROOT/Vendor/ffmpeg"
BUILD_ROOT="/tmp/melo-ffmpeg-build-${FFMPEG_VERSION}"
TARBALL="/tmp/ffmpeg-${FFMPEG_VERSION}.tar.xz"

if [[ -f "$PREFIX/lib/libavformat.a" && -f "$PREFIX/lib/libavcodec.a" && -f "$PREFIX/lib/libswresample.a" && -f "$PREFIX/lib/libavutil.a" ]]; then
    echo "FFmpeg static libraries already present at $PREFIX"
    exit 0
fi

# Restore from local machine cache if previously built (instant in fresh release clones)
if [[ -f "$CACHE_PREFIX/lib/libavformat.a" && -f "$CACHE_PREFIX/lib/libavcodec.a" && -f "$CACHE_PREFIX/lib/libswresample.a" && -f "$CACHE_PREFIX/lib/libavutil.a" ]]; then
    echo "==> Restoring cached FFmpeg ${FFMPEG_VERSION} static libraries from $CACHE_PREFIX..."
    mkdir -p "$PREFIX"
    cp -R "$CACHE_PREFIX/." "$PREFIX/"
    exit 0
fi

echo "==> Preparing FFmpeg ${FFMPEG_VERSION} audio-focused static libraries for arm64 macOS..."
mkdir -p "$BUILD_ROOT" "$CACHE_PREFIX" "$PREFIX"

if [[ ! -f "$TARBALL" ]] || ! tar -tf "$TARBALL" >/dev/null 2>&1; then
    echo "==> Downloading FFmpeg ${FFMPEG_VERSION}..."
    curl -fL -C - --retry 5 --retry-delay 2 --progress-bar "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz" -o "$TARBALL"
fi

SRC_DIR="$BUILD_ROOT/ffmpeg-${FFMPEG_VERSION}"
rm -rf "$SRC_DIR"
echo "==> Extracting FFmpeg ${FFMPEG_VERSION}..."
tar -xf "$TARBALL" -C "$BUILD_ROOT"

cd "$SRC_DIR"

# Pure Apple SDK system dependencies (zlib, bzlib, iconv); LGPL-compatible build (no --enable-gpl)
./configure \
    --prefix="$CACHE_PREFIX" \
    --arch=arm64 \
    --target-os=darwin \
    --enable-static \
    --disable-shared \
    --disable-autodetect \
    --enable-zlib \
    --enable-bzlib \
    --enable-iconv \
    --enable-pthreads \
    --disable-programs \
    --disable-doc \
    --disable-debug \
    --disable-network \
    --disable-avdevice \
    --disable-avfilter \
    --disable-swscale \
    --disable-postproc \
    --disable-encoders \
    --disable-muxers \
    --disable-hwaccels \
    --disable-devices \
    --disable-filters \
    --disable-protocols \
    --enable-protocol=file \
    --extra-cflags="-mmacosx-version-min=14.0 -O3" \
    --extra-ldflags="-mmacosx-version-min=14.0"

NCPU="$(sysctl -n hw.ncpu)"
echo "==> Compiling FFmpeg with ${NCPU} parallel jobs..."
make -j"$NCPU"
make install

cp -R "$CACHE_PREFIX/." "$PREFIX/"

echo "==> FFmpeg static libraries installed to $PREFIX"
ls -lh "$PREFIX/lib/"*.a
