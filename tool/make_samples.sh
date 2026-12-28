#!/bin/zsh
# Generates small throwaway sample videos for tool/verify.sh and the
# integration test. Usage: tool/make_samples.sh <output-dir>   (needs ffmpeg;
# mkvmerge optional)
set -e
mkdir -p "$1"; cd "$1"
F() { ffmpeg -hide_banner -loglevel error -y "$@"; }
F -f lavfi -i testsrc2=size=1280x720:rate=24:duration=12 -f lavfi -i sine=frequency=440:duration=12 -c:v libx264 -pix_fmt yuv420p -c:a aac base.mkv
F -i base.mkv -c copy plain.mp4
F -i base.mkv -c copy -movflags +faststart fast.mp4
F -f lavfi -i color=c=red:s=600x400:d=1 -frames:v 1 old.jpg
F -f lavfi -i color=c=green:s=640x360:d=1 -frames:v 1 new.jpg
F -f lavfi -i color=c=blue:s=640x360:d=1 -frames:v 1 new2.jpg
F -i base.mkv -i old.jpg -map 0 -map 1 -c copy -disposition:v:1 attached_pic withcover.mp4
head -c 300000 /dev/urandom > fake.ttf
F -i base.mkv -c copy -attach old.jpg -metadata:s:t:0 mimetype=image/jpeg -metadata:s:t:0 filename=cover.jpg \
  -attach fake.ttf -metadata:s:t:1 mimetype=application/x-truetype-font -metadata:s:t:1 filename=fake.ttf withcover.mkv
F -f lavfi -i testsrc2=size=3840x2160:rate=24:duration=6 -f lavfi -i sine=frequency=300:duration=6 \
  -c:v libx265 -preset ultrafast -pix_fmt yuv420p10le -color_primaries bt2020 -color_trc smpte2084 -colorspace bt2020nc \
  -x265-params "log-level=error:hdr-opt=1:repeat-headers=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc" \
  -c:a ac3 hdr4k.mkv
F -i base.mkv -c:v mpeg4 -c:a mp3 t.avi
F -i base.mkv -c:v wmv2 -c:a wmav2 t.wmv
F -i base.mkv -c:v flv -c:a mp3 -ar 44100 t.flv
F -i base.mkv -c copy t.mov
if command -v mkvmerge >/dev/null; then
  mkvmerge -q -o mm_plain.mkv base.mkv
  mkvmerge -q -o mm_cover.mkv base.mkv --attachment-name cover.jpg --attachment-mime-type image/jpeg --attach-file old.jpg --attach-file fake.ttf
  mkvmerge -q -o mm_hdr.mkv hdr4k.mkv
fi
