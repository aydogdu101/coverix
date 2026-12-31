<p align="center"><img src="design/logo.png" width="128" alt="Coverix logo"></p>

<h1 align="center">Coverix</h1>

<p align="center">Video cover frame.</p>

![Coverix window](design/screenshot.png)

Play a video, stop on the frame you like, press one button: that frame is
embedded in the video file as its cover art, which file managers and media
servers show as the thumbnail. Nothing is re-encoded.

## Download

Packages for macOS, Windows and Linux are on the
[releases page](https://github.com/aydogdu101/coverix/releases). They are not
code-signed, so the system warns the first time:

- **macOS**: open the disk image, drag Coverix onto Applications, then
  right-click it there and choose Open (or allow it under System Settings >
  Privacy & Security).
- **Windows**: run `Coverix-Setup.exe`; on the SmartScreen notice choose
  "More info", then "Run anyway". (The zip is the same app without an
  installer.)
- **Linux**: `sudo apt install libmpv2 libgtk-3-0`, unpack, run `./coverix`.

macOS is the build in daily use. Windows and Linux pass the automated tests
but have not been tried by hand yet.

## Use

1. Drop a video on the window, or click the window to choose one.
2. Go to the frame: timeline, `Space` play/pause, `←`/`→` 5 s, `,`/`.` one
   frame.
3. Press **Set this frame as cover** (`C`), adjust the square crop or keep
   the whole frame, confirm.

`O` opens another video from the same folder. An existing cover is shown in
the corner and is only replaced after you confirm.

## Supported files

| File | Cover | How |
|---|---|---|
| MKV | yes | attachment `cover.jpg`, written in place |
| MP4 / M4V | yes | `covr` atom, written in place |
| WMV / ASF | yes | `WM/Picture`, written to a checked new copy of the file |
| AVI, FLV, MPEG-TS, MPEG | via MKV | the button offers **Convert to MKV and set cover** |
| MOV, WebM | no | |

Playback uses a bundled libmpv, so it does not depend on installed codecs
(HEVC, AV1, 4K, HDR all play). HDR frames are captured tone-mapped.

The interface follows the system language (16 languages, no setting; English
otherwise).

## How the file is changed

- **MKV, MP4**: the new cover is appended to the end of the file, then a few
  small overwrites make it live. This takes about as long as writing one
  JPEG, even for a 100 GB file on a network share. The file stays playable
  after every step, and the overwritten bytes are journaled first, so an
  interrupted edit is rolled back the next time the file is opened.
- **WMV**: its metadata sits at the start of the file, so a new copy is
  written next to the original, compared with it byte for byte, and only
  then put in its place. This takes as long as copying the file.
- **Convert to MKV**: video and audio are copied with ffmpeg (`-c copy`), the
  result is compared with the original stream by stream, the cover is
  embedded, and only then is the original deleted.

On macOS, Finder has no thumbnail for MKV and WMV, so for these the cover
is also set as the file's Finder icon. That is Finder metadata stored beside
the file's data (on a Windows share: in an alternate data stream); the video
itself, its size and its checksum stay the same.

After every write the cover is read back and checked. Files whose structure
the writer does not fully understand are refused, not modified.

Each cover change makes an MKV or MP4 grow by about the size of the cover
(MP4: of its index), and a "fast start" MP4 has its index at the end
afterwards.

## Build

Needs the [Flutter SDK](https://docs.flutter.dev/get-started/install) with
desktop support.

```
flutter build macos --release     # Xcode, CocoaPods
flutter build windows --release   # Visual Studio 2022, C++ desktop workload
flutter build linux --release     # clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev
flutter test                      # needs ffmpeg on PATH
```

Converting to MKV needs an `ffmpeg` next to the app's executable or on
`PATH`; the packaged downloads include one (`tool/build_ffmpeg.sh`).
`.github/workflows/build.yml` tests and builds all three platforms on every
push and publishes a release for a `v...` tag.

The cover writers are plain Dart in `lib/cover/` and can be tried without the
window: `dart run tool/cover_cli.dart info|read|write <video> [image]`.

## License

MIT, see `LICENSE`. The downloads also contain ffmpeg (LGPL), libmpv and
other third-party software; see `THIRD_PARTY.md`.
