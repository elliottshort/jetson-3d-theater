#!/bin/bash
# Decode the JVT MVC conformance bitstreams with the patched ffmpeg.
#
#   ./test-conformance.sh [path/to/ffmpeg]
#
# These are the official ITU-T/JVT MVC test vectors, freely downloadable. They
# are multi-view streams and exercise more of Annex H than a stereo Blu-ray
# does, so some are EXPECTED to report unimplemented features - see the README.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
FF="${1:-$HERE/ffmpeg-mvc/ffmpeg}"
DIR="$HERE/vectors"
BASE=https://www.itu.int/wftp3/av-arch/jvt-site/draft_conformance/MVC

[ -x "$FF" ] || { echo "no ffmpeg at $FF - run ./build.sh first" >&2; exit 1; }
mkdir -p "$DIR"

VECTORS="MVCNV-2 MVCNV-3 MVCSPS-1 MVCDS-4 MVCDS-5"

for v in $VECTORS; do
  [ -f "$DIR/$v.264" ] || curl -sfL "$BASE/$v.264" -o "$DIR/$v.264" || {
    echo "  $v: download failed, skipping"; continue; }
done

printf '%-12s %8s %8s   %s\n' VECTOR BASE DEPEND NOTES
for v in $VECTORS; do
  f="$DIR/$v.264"; [ -f "$f" ] || continue
  n0=$("$FF" -v quiet -stats -thread_type slice -mvc_view 0 -i "$f" \
        -fps_mode passthrough -f rawvideo -y /dev/null 2>&1 | tr '\r' '\n' |
        grep -oE 'frame= *[0-9]+' | tail -1 | grep -oE '[0-9]+')
  n1=$("$FF" -v quiet -stats -thread_type slice -mvc_view 1 -i "$f" \
        -fps_mode passthrough -f rawvideo -y /dev/null 2>&1 | tr '\r' '\n' |
        grep -oE 'frame= *[0-9]+' | tail -1 | grep -oE '[0-9]+')
  note=""
  "$FF" -v warning -thread_type slice -mvc_view 1 -i "$f" -fps_mode passthrough \
        -f rawvideo -y /dev/null 2>&1 |
    grep -q 'modification_of_pic_nums_idc' &&
    note="unhandled inter-view ref list modification"
  "$FF" -v warning -thread_type slice -mvc_view 1 -i "$f" -fps_mode passthrough \
        -f rawvideo -y /dev/null 2>&1 |
    grep -q 'stereo only' &&
    note="${note:+$note; }refers to a third view (stereo only, skipped)"
  printf '%-12s %8s %8s   %s\n' "$v" "${n0:-0}" "${n1:-0}" "$note"
done

cat <<'EOF'

BASE   = frames decoded from the base view (the MVC substream's view 0)
DEPEND = frames decoded from the dependent view

Expected on the reference build: 9 base frames for every vector, and 13/10/9/9/9
dependent frames for MVCNV-2/MVCNV-3/MVCSPS-1/MVCDS-4/MVCDS-5, with no notes.

These are many-view streams, so "refers to a third view" is a scope limit, not
a fault - only view order index 0 and 1 are decoded. Counts are measured with
-fps_mode passthrough; without it ffmpeg pads to a constant frame rate and a
decoder that drops frames still appears to emit the expected number.
EOF
