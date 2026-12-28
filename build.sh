#!/usr/bin/env bash
# Build ffmpeg 6.0 with or without the patches in patches/.
#
#   ./build.sh fetch                download and verify sources
#   ./build.sh x264                 build the static x264 both variants link to
#   ./build.sh unpatched|patched    build one ffmpeg variant
#
# Used by both the Dockerfile and build-macos.sh, so every platform gets the
# same sources and the same configure flags.
#
# Environment:
#   WORK_DIR   downloads and build trees   (default: ./build)
#   DIST_DIR   where the binaries end up   (default: ./dist)
#   JOBS       parallel compile jobs       (default: number of CPUs)
#   CROSS      Linux target triplet to cross-compile for, e.g. x86_64-linux-gnu
set -euo pipefail

FFMPEG_VERSION=6.0
FFMPEG_SHA256=57be87c22d9b49c112b6d24bc67d42508660e6b718b3db89c44e47e289137082
FFMPEG_URL=https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz

# Tip of x264's "stable" branch when this repo was created.
X264_COMMIT=b35605ace3ddf7c1a5d67a2eb553f034aef41d55
X264_URL=https://code.videolan.org/videolan/x264.git

HERE=$(cd "$(dirname "$0")" && pwd)
WORK_DIR=${WORK_DIR:-$HERE/build}
DIST_DIR=${DIST_DIR:-$HERE/dist}
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN)}
CROSS=${CROSS:-}
PREFIX=$WORK_DIR/prefix
TARBALL=$WORK_DIR/ffmpeg-$FFMPEG_VERSION.tar.xz

sha256() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

fetch() {
    mkdir -p "$WORK_DIR"
    [ -f "$TARBALL" ] || curl -fsSL --retry 3 -o "$TARBALL" "$FFMPEG_URL"
    local got
    got=$(sha256 "$TARBALL")
    if [ "$got" != "$FFMPEG_SHA256" ]; then
        echo "checksum mismatch for $TARBALL: $got" >&2
        exit 1
    fi
    if [ ! -d "$WORK_DIR/x264/.git" ]; then
        git init -q "$WORK_DIR/x264"
        git -C "$WORK_DIR/x264" fetch -q --depth 1 "$X264_URL" "$X264_COMMIT"
        git -C "$WORK_DIR/x264" -c advice.detachedHead=false checkout -q FETCH_HEAD
    fi
}

build_x264() {
    cd "$WORK_DIR/x264"
    ./configure --prefix="$PREFIX" --enable-static --enable-pic --disable-cli --disable-opencl \
        ${CROSS:+--host=$CROSS --cross-prefix=$CROSS-}
    make -j"$JOBS"
    make install
}

build_ffmpeg() {
    local variant=$1 src=$WORK_DIR/ffmpeg-$1
    rm -rf "$src"
    mkdir -p "$src"
    tar xf "$TARBALL" -C "$src" --strip-components=1
    cd "$src"

    if [ "$variant" = patched ]; then
        for p in "$HERE"/patches/*.patch; do
            echo "applying $(basename "$p")"
            patch -p1 --fuzz=0 < "$p"
        done
    fi

    # On macOS, link the system libraries even if /usr/local/lib has its own
    # copies. clang searches /usr/local/lib first.
    local ldflags=
    if [ "$(uname -s)" = Darwin ]; then
        ldflags=-L$(xcrun --show-sdk-path)/usr/lib
    fi

    # --disable-autodetect and PKG_CONFIG_LIBDIR keep the result independent of
    # what happens to be installed. zlib is needed to read PNG overlays.
    PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" ./configure \
        --prefix="$PREFIX/$variant" \
        --extra-version="$variant" \
        --pkg-config-flags=--static \
        --extra-ldflags="$ldflags" \
        --disable-autodetect \
        --disable-doc \
        --disable-debug \
        --disable-ffplay \
        --enable-gpl \
        --enable-zlib \
        --enable-libx264 \
        ${CROSS:+--enable-cross-compile --target-os=linux --arch=${CROSS%%-*} --cross-prefix=$CROSS- --pkg-config=pkg-config}
    make -j"$JOBS"

    mkdir -p "$DIST_DIR/$variant"
    cp ffmpeg ffprobe "$DIST_DIR/$variant/"
    if [ -z "$CROSS" ]; then "$DIST_DIR/$variant/ffmpeg" -hide_banner -version | head -1; fi
}

case "${1:-}" in
    fetch)             fetch ;;
    x264)              build_x264 ;;
    patched|unpatched) build_ffmpeg "$1" ;;
    *) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
