#!/bin/bash
# Clone pristine FFmpeg n7.1, apply the MVC patch, and build.
#
#   ./build.sh [srcdir]     default: ./ffmpeg-mvc
#
# Produces $srcdir/ffmpeg with H.264 MVC decoding. The configure line is
# deliberately minimal so rebuilds are fast; add what you need.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SRC="${1:-$HERE/ffmpeg-mvc}"
TAG=n7.1
PATCHFILE="$HERE/patches/0001-h264-mvc-decoding.patch"

[ -f "$PATCHFILE" ] || { echo "missing $PATCHFILE" >&2; exit 1; }

if [ ! -d "$SRC" ]; then
  echo "==> cloning FFmpeg $TAG"
  git clone --depth 1 --branch "$TAG" https://github.com/FFmpeg/FFmpeg.git "$SRC"
fi

cd "$SRC"
if git diff --quiet; then
  echo "==> applying MVC patch"
  git apply --check "$PATCHFILE"
  git apply "$PATCHFILE"
else
  echo "==> tree already patched, skipping"
fi

echo "==> configuring"
./configure \
  --disable-doc --disable-network --disable-autodetect --disable-everything \
  --enable-decoder=h264,rawvideo --enable-encoder=rawvideo \
  --enable-parser=h264 --enable-demuxer=h264,matroska,mov,mpegts,rawvideo \
  --enable-muxer=rawvideo,null,matroska --enable-protocol=file,pipe

echo "==> building"
make -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu)" ffmpeg

cat <<EOF

Built: $SRC/ffmpeg

  # decode the right eye (the MVC substream)
  $SRC/ffmpeg -thread_type slice -mvc_view 1 -i movie.mkv -f rawvideo right.yuv

-thread_type slice is required: frame threading cannot carry per-view state.
EOF
