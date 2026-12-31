#!/bin/sh
# Packs Coverix.app into a disk image with a shortcut to Applications, so
# installing is "open the image, drag Coverix onto Applications".
#   tool/make_dmg.sh <Coverix.app> <output.dmg>
set -eu
app=$1; out=$2
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
rm -f "$out"
hdiutil create -quiet -volname Coverix -srcfolder "$stage" -fs HFS+ -format UDZO "$out"
