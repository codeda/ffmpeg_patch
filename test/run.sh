#!/usr/bin/env bash
# Compare a patched and an unpatched ffmpeg on damaged and undamaged HEVC.
#
#   test/run.sh UNPATCHED_FFMPEG PATCHED_FFMPEG [SAMPLE.mp4 [OVERLAY.png]]
#
# Without a sample only the synthetic clips in test/fixtures are used. With a
# damaged sample, the overlay command is also run on it with both builds and
# the results are kept in test/out/.
#
# STEP=1 drops every single frame in turn (default: every 7th).
set -u

[ $# -ge 2 ] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
OLD=$1 NEW=$2 SAMPLE=${3:-} OVERLAY=${4:-}
STEP=${STEP:-7}
HERE=$(cd "$(dirname "$0")" && pwd)
FIX=$HERE/fixtures
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
FAILED=0

check() { # description, command...
    local what=$1; shift
    if "$@"; then echo "ok    $what"; else echo "FAIL  $what"; FAILED=1; fi
}

# decode BINARY FILE [input options...]: one "pts md5" line per frame
decode() {
    local bin=$1 file=$2; shift 2
    "$bin" -nostdin -v quiet "$@" -i "$file" -map 0:v:0 -fps_mode passthrough -f framemd5 - |
        grep -v '^#' | awk -F, '{gsub(/ /,""); print $3, $6}'
}
count() { wc -l < "$1" | tr -d ' '; }
drop() { "$NEW" -nostdin -v quiet -y -i "$1" -c copy -bsf:v "noise=drop='$3'" "$2"; }
nonempty_same() { [ -s "$1" ] && cmp -s "$1" "$2"; }
# every line of $1 also occurs in $2
subset() { [ "$(grep -cvxFf "$2" "$1")" = 0 ]; }

echo "== undamaged clips decode exactly as before"
for clip in closed-gop open-gop single-keyframe gradual-refresh; do
    decode "$OLD" "$FIX/$clip.mp4" > "$TMP/old"
    decode "$NEW" "$FIX/$clip.mp4" > "$TMP/new"
    check "$clip: $(count "$TMP/new") frames identical" nonempty_same "$TMP/old" "$TMP/new"
done

echo "== one lost frame, at every ${STEP}th position"
for clip in closed-gop open-gop; do
    decode "$NEW" "$FIX/$clip.mp4" > "$TMP/intact"
    clean=1 compat=1 threads=1 affected=0 total=0
    for ((n = 1; n < 150; n += STEP)); do
        drop "$FIX/$clip.mp4" "$TMP/d.mp4" "eq(n,$n)"
        decode "$OLD" "$TMP/d.mp4" > "$TMP/old"
        decode "$NEW" "$TMP/d.mp4" > "$TMP/new"
        decode "$NEW" "$TMP/d.mp4" -threads 1 > "$TMP/new1"
        decode "$NEW" "$TMP/d.mp4" -flags +output_corrupt > "$TMP/newc"
        [ -s "$TMP/new" ] && subset "$TMP/new" "$TMP/intact" || { clean=0; echo "      damaged output, n=$n"; }
        nonempty_same "$TMP/old" "$TMP/newc" || { compat=0; echo "      output_corrupt differs, n=$n"; }
        nonempty_same "$TMP/new" "$TMP/new1" || { threads=0; echo "      threads differ, n=$n"; }
        cmp -s "$TMP/old" "$TMP/new" || affected=$((affected + 1))
        total=$((total + 1))
    done
    check "$clip: patched never outputs a damaged frame" [ $clean = 1 ]
    check "$clip: +output_corrupt gives the old result" [ $compat = 1 ]
    check "$clip: same result with one thread" [ $threads = 1 ]
    check "$clip: the losses matter ($affected of $total)" [ $affected -gt 0 ]
done

echo "== gradual refresh, recovery point every 30 frames, recovery takes 59"
drop "$FIX/gradual-refresh.mp4" "$TMP/mid.mp4" "lt(n,10)"
decode "$NEW" "$TMP/mid.mp4" > "$TMP/new"
check "joined midway: starts at 79 (got $(head -1 "$TMP/new" | cut -d' ' -f1))" \
    [ "$(head -1 "$TMP/new" | cut -d' ' -f1)" = 79 ]
drop "$FIX/gradual-refresh.mp4" "$TMP/lost.mp4" "eq(n,35)"
decode "$NEW" "$TMP/lost.mp4" > "$TMP/new"
resumed=$(awk 'NR > 1 && $1 != p + 1 {print $1} {p = $1}' "$TMP/new")
check "frame 35 lost: resumes at 119 (got ${resumed:-never})" [ "${resumed:-x}" = 119 ]

echo "== almost everything undecodable"
drop "$FIX/single-keyframe.mp4" "$TMP/heavy.mp4" "eq(n,1)"
"$NEW" -nostdin -v quiet -i "$TMP/heavy.mp4" -f null - ; rc=$?
check "exits normally (code $rc)" [ $rc = 0 ]
"$NEW" -nostdin -v quiet -xerror -err_detect explode -i "$TMP/heavy.mp4" -f null - ; rc=$?
check "-xerror -err_detect explode still fails (code $rc)" [ $rc != 0 ]

if [ -n "$SAMPLE" ]; then
    echo "== overlay command on $(basename "$SAMPLE")"
    OUT=$HERE/out
    mkdir -p "$OUT"
    if [ -z "$OVERLAY" ]; then
        OVERLAY=$TMP/overlay.png
        "$NEW" -nostdin -v error -y -f lavfi \
            -i "color=black@0:s=3000x2200,format=rgba,drawgrid=w=500:h=400:t=6:c=white@0.6:replace=1" \
            -frames:v 1 "$OVERLAY"
    fi
    # The customer's command, unchanged.
    FILTER="[0:v:0][1:v]overlay=x='if(gt(overlay_w-main_w\,0)\,-abs(mod(t*60\,2*max(overlay_w-main_w\,1))-max(overlay_w-main_w\,1))\,0)':y='if(gt(overlay_h-main_h\,0)\,-abs(mod(t*35\,2*max(overlay_h-main_h\,1))-max(overlay_h-main_h\,1))\,0)':eof_action=repeat:format=auto[v]"
    grey() { # number of nearly colourless frames
        "$NEW" -nostdin -v error -i "$1" -vf "scale=320:-2,signalstats,metadata=print:key=lavfi.signalstats.SATAVG:file=-" -f null - |
            awk -F= '/SATAVG/ && $2 < 4 {n++} END {print n + 0}'
    }
    for v in unpatched patched; do
        bin=$OLD; [ $v = patched ] && bin=$NEW
        "$bin" -nostdin -v quiet -y -i "$SAMPLE" -i "$OVERLAY" -filter_complex "$FILTER" \
            -map "[v]" -map "0:a:0?" -c:v libx264 -preset veryfast -crf 23 -pix_fmt yuv420p \
            -c:a copy -movflags +faststart "$OUT/$v.mp4"
        check "$v: encoded (code $?)" [ -s "$OUT/$v.mp4" ]
    done
    old=$(grey "$OUT/unpatched.mp4") new=$(grey "$OUT/patched.mp4")
    check "unpatched output has grey frames ($old)" [ "$old" -gt 0 ]
    check "patched output has none ($new)" [ "$new" = 0 ]
fi

echo
if [ $FAILED = 0 ]; then echo "all checks passed"; else echo "SOME CHECKS FAILED"; fi
exit $FAILED
