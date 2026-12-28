#!/usr/bin/env bash
# Native macOS build of both variants. Needs the Xcode command line tools and
# pkg-config; Intel Macs also need nasm.
#
# Result: dist/macos-<arch>/{unpatched,patched}/{ffmpeg,ffprobe}
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ARCH=$(uname -m)

for tool in clang make git curl pkg-config; do
    command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
if [ "$ARCH" = x86_64 ] && ! command -v nasm >/dev/null; then
    echo "missing tool: nasm" >&2
    exit 1
fi

export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-11.0}
export WORK_DIR=${WORK_DIR:-$HERE/build/macos-$ARCH}
export DIST_DIR=${DIST_DIR:-$HERE/dist/macos-$ARCH}

"$HERE/build.sh" fetch
"$HERE/build.sh" x264
"$HERE/build.sh" unpatched
"$HERE/build.sh" patched
