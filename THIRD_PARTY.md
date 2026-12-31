# Third-party software

Coverix's own code is under the MIT license (see `LICENSE`). The packaged
downloads also contain the following software, each under its own license.

## FFmpeg

The downloads include an `ffmpeg` executable, used only to repackage files as
MKV without re-encoding. It is a separate program that Coverix starts; it is
not linked into Coverix.

- License: GNU Lesser General Public License, version 2.1 or later
  (<https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html>). The builds
  used here do not enable FFmpeg's GPL or non-free parts.
- Source: <https://ffmpeg.org/download.html>
- macOS and Linux: built from the unmodified FFmpeg release named in
  `tool/build_ffmpeg.sh`, with the options in that script.
- Windows: the LGPL build from <https://github.com/BtbN/FFmpeg-Builds>, whose
  build scripts are in that repository.

You may replace the bundled `ffmpeg` with your own build: Coverix uses
whichever `ffmpeg` executable lies next to its own executable.

## mpv and its libraries

Playback uses libmpv through the `media_kit` packages. On macOS and Windows
the libmpv build that `media_kit_libs_video` provides is included (it contains
FFmpeg libraries, under the LGPL); on Linux the system's libmpv is used.

- mpv: <https://mpv.io>, <https://github.com/mpv-player/mpv>
- media_kit (MIT): <https://github.com/media-kit/media-kit>

## Flutter and Dart packages

Flutter (BSD 3-Clause, <https://flutter.dev>) and the packages listed in
`pubspec.yaml`, each under the license published with it on
<https://pub.dev>.
