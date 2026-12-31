#!/bin/sh
# Builds the small ffmpeg that ships with Coverix (macOS and Linux).
#
# Coverix only uses ffmpeg to repackage a file as MKV with "-c copy" and to
# hash packets, so this build has no encoders, no filters and no external
# libraries. (The decoders stay: ffmpeg needs them to read the picture size
# and sample rate of some streams even when it only copies them.) Without --enable-gpl / --enable-nonfree the result is under the
# LGPL v2.1 or later.
#
#   tool/build_ffmpeg.sh <output file> [arch ...]
#
# On macOS several archs (arm64 x86_64) are joined into one universal binary.
set -eu

VERSION=7.1.1
SHA256=733984395e0dbbe5c046abda2dc49a5544e7e0e1e2366bba849222ae9e3a03b1

out=$1; shift
[ $# -gt 0 ] || set -- "$(uname -m)"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

curl -fsSL -o "$work/ffmpeg.tar.xz" "https://ffmpeg.org/releases/ffmpeg-$VERSION.tar.xz"
if command -v shasum >/dev/null; then sum=$(shasum -a 256 "$work/ffmpeg.tar.xz" | cut -d' ' -f1)
else sum=$(sha256sum "$work/ffmpeg.tar.xz" | cut -d' ' -f1); fi
[ "$sum" = "$SHA256" ] || { echo "ffmpeg source checksum mismatch: $sum" >&2; exit 1; }

built=""
for arch in "$@"; do
  mkdir "$work/$arch"
  tar -xf "$work/ffmpeg.tar.xz" -C "$work/$arch" --strip-components=1
  (
    cd "$work/$arch"
    set -- --disable-everything --disable-autodetect --disable-doc --disable-debug \
      --disable-ffplay --disable-ffprobe --disable-network --disable-devices \
      --enable-protocol=file,pipe \
      --enable-demuxers --enable-parsers --enable-decoders --enable-bsfs \
      --enable-muxer=matroska,streamhash,null \
      --enable-small --disable-x86asm
    if [ "$(uname -s)" = Darwin ]; then
      flags="-arch $arch -mmacosx-version-min=10.15"
      set -- "$@" --arch="$arch" --target-os=darwin --enable-cross-compile \
        --cc="clang $flags" --extra-ldflags="$flags"
    fi
    ./configure "$@" >/dev/null
    make -j"$(getconf _NPROCESSORS_ONLN)" ffmpeg >/dev/null
  )
  built="$built $work/$arch/ffmpeg"
done

mkdir -p "$(dirname "$out")"
if [ $# -gt 1 ]; then lipo -create $built -output "$out"; else cp $built "$out"; fi
strip "$out" 2>/dev/null || true
chmod +x "$out"
"$out" -version | head -2
