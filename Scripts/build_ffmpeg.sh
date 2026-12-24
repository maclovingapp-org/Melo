#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FFMPEG_VERSION="7.1.6"
# SHA-256 of ffmpeg-7.1.6.tar.xz from ffmpeg.org. On 2026-12-24 its contents were the same as the official Git tag n7.1.6
# (commit bfc1195a2bc9b3d88cd4d1fddfb23193a6ef08ee). For another version, compare and pin again.
FFMPEG_SHA256="d1406dea139dba8b99409d78222272fe25fe30cc5dad7e11c70874f45e4ed17f"

# Melo isn't sandboxed and opens any file, so only what plays audio is built. There are no video, picture or subtitle
# decoders, and no formats that point to other files (HLS, DASH, concat, image sequences).
# A new entry in PlaylistParser.audioExtensions may need its format added here.
DECODERS=(
    'pcm_*' 'adpcm_*' 'dsd_*'
    eightsvx_exp eightsvx_fib aac aac_fixed aac_latm ac3 ac3_fixed acelp_kelvin alac als amrnb amrwb ape aptx aptx_hd
    'atrac*' bonk comfortnoise cook dca derf_dpcm dfpwm dolby_e dss_sp dst dvaudio eac3 evrc flac ftr g723_1 g729 gsm gsm_ms hca iac ilbc imc
    interplay_acm mace3 mace6 metasound misc4 mlp mp1 mp1float mp2 mp2float mp3 mp3adu mp3adufloat mp3float mp3on4
    mp3on4float mpc7 mpc8 msnsiren nellymoser on2avc opus osq qcelp qdm2 qdmc qoa ra_144 ra_288 ralf rka roq_dpcm s302m sbc
    sdx2_dpcm shorten sipr siren sol_dpcm speex tak truehd truespeech tta twinvq vorbis wavarc wavpack wmalossless wmapro
    wmav1 wmav2 wmavoice xan_dpcm xma1 xma2
)
DEMUXERS=(
    aa aac aax ac3 ac4 adp ads adx afc aiff amr amrnb amrwb ape aptx aptx_hd asf asf_o ast au avi avr bfstm bonk brstm caf
    derf dsf dss dts dtshd ea eac3 flac flv fsb g722 g723_1 g726 g726le g729 genh gsm hca iff ilbc ircam ivr loas matroska mlp
    mov mp3 mpc mpc8 mpegps mpegts mpegtsraw msf mtaf musx mxf nistsphere nut ogg oma osq pvf qcp qoa redspark rka rm
    rsd sbc scd shorten sox spdif str svag tak thp truehd tta vag voc vpk vqf w64 wav wsd wtv wv xa xvag xwma
)
PARSERS=(
    aac aac_latm ac3 adx amr cook dca dolby_e flac ftr g723_1 g729 gsm misc4 mlp mpegaudio opus sbc sipr tak vorbis xma
)
FLAGS=(
    --arch=arm64
    --target-os=darwin
    --enable-static
    --disable-shared
    --disable-autodetect
    --enable-zlib
    --enable-bzlib
    --enable-iconv
    --enable-pthreads
    --disable-programs
    --disable-doc
    --disable-debug
    --disable-network
    --disable-avdevice
    --disable-avfilter
    --disable-swscale
    --disable-postproc
    --disable-encoders
    --disable-muxers
    --disable-hwaccels
    --disable-devices
    --disable-filters
    --disable-bsfs
    --disable-protocols
    --enable-protocol=file
    --disable-decoders
    "${DECODERS[@]/#/--enable-decoder=}"
    --disable-demuxers
    "${DEMUXERS[@]/#/--enable-demuxer=}"
    --disable-parsers
    "${PARSERS[@]/#/--enable-parser=}"
    "--extra-cflags=-mmacosx-version-min=14.0 -O3"
    "--extra-ldflags=-mmacosx-version-min=14.0"
)

# Libraries of another version, or built with other options, are never reused.
BUILD_ID="${FFMPEG_VERSION}-$(printf '%s\n' "$FFMPEG_SHA256" "${FLAGS[@]}" | shasum -a 256 | cut -c1-12)"
CACHE_PREFIX="$HOME/Library/Caches/melo-ffmpeg/${BUILD_ID}-arm64"
PREFIX="$PROJECT_ROOT/Vendor/ffmpeg"

is_complete() {
    [[ "$(cat "$1/melo-build-id" 2>/dev/null)" == "$BUILD_ID" ]] || return 1
    for lib in avformat avcodec swresample avutil; do [[ -f "$1/lib/lib$lib.a" ]] || return 1; done
}

if is_complete "$PREFIX"; then
    echo "FFmpeg ${BUILD_ID} static libraries already present at $PREFIX"
    exit 0
fi

# Restore from local machine cache if previously built (instant in fresh release clones)
if is_complete "$CACHE_PREFIX"; then
    echo "==> Restoring cached FFmpeg ${BUILD_ID} static libraries from $CACHE_PREFIX..."
    rm -rf "$PREFIX"
    mkdir -p "$PREFIX"
    cp -R "$CACHE_PREFIX/." "$PREFIX/"
    exit 0
fi

echo "==> Preparing FFmpeg ${FFMPEG_VERSION} audio-only static libraries for arm64 macOS..."
# FFmpeg's configure can't work in a folder with a space in its path. Set MELO_FFMPEG_BUILD_ROOT to build on another disk.
if [[ -n "${MELO_FFMPEG_BUILD_ROOT:-}" ]]; then
    BUILD_ROOT="$MELO_FFMPEG_BUILD_ROOT"
    mkdir -p "$BUILD_ROOT"
else
    BUILD_ROOT="$(mktemp -d /tmp/melo-ffmpeg-build.XXXXXXXX)"
    trap 'rm -rf "$BUILD_ROOT"' EXIT
fi
export TMPDIR="$BUILD_ROOT/tmp"
mkdir -p "$TMPDIR"
TARBALL="$BUILD_ROOT/ffmpeg-${FFMPEG_VERSION}.tar.xz"

matches() { [[ -f "$TARBALL" && "$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)" == "$FFMPEG_SHA256" ]]; }
if ! matches; then
    echo "==> Downloading FFmpeg ${FFMPEG_VERSION}..."
    rm -f "$TARBALL"
    curl -fL --proto '=https' --retry 5 --retry-delay 2 --progress-bar "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz" -o "$TARBALL"
    if ! matches; then
        rm -f "$TARBALL"
        echo "error: the FFmpeg download doesn't match its pinned SHA-256" >&2
        exit 1
    fi
fi

SRC_DIR="$BUILD_ROOT/ffmpeg-${FFMPEG_VERSION}"
rm -rf "$SRC_DIR"
echo "==> Extracting FFmpeg ${FFMPEG_VERSION}..."
tar -xf "$TARBALL" -C "$BUILD_ROOT"

cd "$SRC_DIR"

# Pure Apple SDK system dependencies (zlib, bzlib, iconv); LGPL-compatible build (no --enable-gpl)
rm -rf "$CACHE_PREFIX"
./configure --prefix="$CACHE_PREFIX" "${FLAGS[@]}"

JOBS="${MELO_FFMPEG_JOBS:-$(sysctl -n hw.ncpu)}"
echo "==> Compiling FFmpeg with ${JOBS} parallel jobs..."
make -j"$JOBS"
make install
echo "$BUILD_ID" > "$CACHE_PREFIX/melo-build-id"

rm -rf "$PREFIX"
mkdir -p "$PREFIX"
cp -R "$CACHE_PREFIX/." "$PREFIX/"

echo "==> FFmpeg static libraries installed to $PREFIX"
ls -lh "$PREFIX/lib/"*.a
