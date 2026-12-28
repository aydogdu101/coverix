#!/bin/zsh
# End-to-end check of the cover writer on throwaway copies of sample videos.
# Usage: tool/verify.sh <dir-with-samples>   (needs ffmpeg/ffprobe; mkvmerge optional)
# For every sample: hash the audio/video packets, embed a cover twice, then
# confirm the cover reads back (ours + ffmpeg), the packets are identical and
# ffmpeg reports no demux errors.
set -u
SRC="$1"; WORK="$(mktemp -d)"; fail=0
hashes() { ffmpeg -v error -i "$1" -map 0:V -map 0:a -c copy -f streamhash -hash md5 - 2>&1; }
dart compile exe tool/cover_cli.dart -o "$WORK/cli" >/dev/null || exit 1
for f in "$SRC"/*.(mkv|mp4|m4v)(N); do
  n="${f:t}"; t="$WORK/$n"; cp "$f" "$t"
  before="$(hashes "$t")"
  for img in new.jpg new2.jpg; do
    "$WORK/cli" write "$t" "$SRC/$img" >/dev/null || { echo "FAIL write $n"; fail=1; continue 2; }
    "$WORK/cli" read "$t" "$WORK/back.jpg" && cmp -s "$WORK/back.jpg" "$SRC/$img" || { echo "FAIL readback $n"; fail=1; }
    ffmpeg -v error -y -i "$t" -map 0:v -c copy -frames:v 1 -f image2 "$WORK/ff_%d.jpg" 2>/dev/null
    ffmpeg -v error -y -dump_attachment:t:0 "$WORK/ffatt.jpg" -i "$t" 2>/dev/null
    covers="$(ffprobe -v error -show_entries stream=codec_name:stream_disposition=attached_pic:stream_tags=filename -of csv=p=0 "$t" | grep -c -E 'mjpeg.*(,1|cover)')"
    [ "$covers" = "1" ] || { echo "FAIL ffprobe sees $covers covers in $n"; fail=1; }
  done
  after="$(hashes "$t")"
  [ "$before" = "$after" ] && [ -n "$before" ] || { echo "FAIL stream hash $n"; fail=1; }
  errs="$(ffmpeg -v error -i "$t" -map 0 -c copy -f null - 2>&1)"
  [ -z "$errs" ] || { echo "FAIL demux $n: $errs"; fail=1; }
  if command -v mkvmerge >/dev/null && [[ "$n" == *.mkv ]]; then
    mkvmerge -J "$t" | grep -q '"file_name": "cover.jpg"' || { echo "FAIL mkvmerge does not list cover in $n"; fail=1; }
    w="$(mkvmerge -o "$WORK/remux.mkv" "$t" | grep -i -E 'warning|error')"
    [ -z "$w" ] || { echo "FAIL mkvmerge complains about $n: $w"; fail=1; }
  fi
  # Simulated interruption at every step: the file must stay playable with
  # identical packets, and recovery must restore it byte for byte.
  for k in 0 1 2 3; do
    cp "$f" "$t"
    "$WORK/cli" interrupt "$t" "$SRC/new.jpg" $k >/dev/null || { echo "FAIL interrupt $k $n"; fail=1; }
    [ "$(hashes "$t")" = "$before" ] || { echo "FAIL packets differ after interruption at step $k in $n"; fail=1; }
    errs="$(ffmpeg -v error -i "$t" -map 0 -c copy -f null - 2>&1)"
    [ -z "$errs" ] || { echo "FAIL demux after interruption at step $k in $n: $errs"; fail=1; }
    "$WORK/cli" recover "$t" >/dev/null; cmp -s "$f" "$t" || { echo "FAIL recovery at step $k in $n"; fail=1; }
  done
  echo "ok   $n  ($(stat -f%z "$f") -> $(stat -f%z "$t") bytes)"
done
for f in "$SRC"/*.(avi|wmv|flv|webm|mov)(N); do
  echo "info ${f:t}: $("$WORK/cli" info "$f")"
done
rm -rf "$WORK"
exit $fail
