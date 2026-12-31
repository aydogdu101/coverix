<p align="center"><img src="design/logo.png" width="128" alt="Coverix logo"></p>

<h1 align="center">Coverix</h1>

<p align="center">Video cover frame.</p>

![Coverix window](design/screenshot.png)

A small desktop app (macOS and Windows) for one job: play a video, stop on the
frame you like, press one button, and that frame is embedded in the video file
as its cover art. File managers that read embedded covers (Windows Explorer,
Finder with a QuickLook video plug-in, media servers) then show it as the
thumbnail.

## Status

- **macOS** (Apple silicon): built and used; see Build below. No signed
  download yet.
- **Windows** (x64): built and tested by the GitHub workflow; not yet tried by
  hand.
- **Linux**: not set up yet.

There are no packaged releases yet; for now the app is built from source.

## Use

1. Drop a video on the window (or click the empty window to choose one, or use
   "Open With" on macOS).
2. Move to the frame you want: timeline, `Space` play/pause, `←`/`→` 5 s,
   `,`/`.` one frame back/forward.
3. Press **Set this frame as cover** (`C`). A crop dialog opens: move and
   resize the square frame (drag it, drag a corner, or scroll) and confirm, or
   choose to use the whole frame.
4. For the next video press the folder button (`O`); the chooser opens in the
   folder of the current video. Dropping another file works too.

If the file already has a cover, the app shows the old and the new picture
side by side and asks before replacing. The current cover is shown in the top
right corner of the video.

## Languages

The interface follows the system language; there is no setting. Supported:
English, German, Spanish, Turkish, Arabic, Persian, Chinese (Simplified),
Hindi, French, Bengali, Portuguese, Russian, Urdu, Indonesian, Japanese and
Marathi. Any other system language gets English. Arabic, Persian and Urdu
are laid out right to left. Reasons a file is refused come from the writer
and are in English only.

## Supported files

| Container | Cover | How it is stored |
|---|---|---|
| MKV (Matroska) | yes | attachment `cover.jpg` (`image/jpeg`) |
| MP4 / M4V | yes | iTunes-style `covr` atom |
| WMV, AVI, FLV, MOV, WebM, MPEG-TS, ... | not directly | the button becomes **Convert to MKV and set cover** (needs ffmpeg, see below) |

Playback uses a bundled libmpv (through `media_kit`), so it does not depend on
codecs installed on the system: H.264, HEVC, AV1, 4K, 10-bit, HDR all play.

The cover is the frame at its native resolution. For HDR video (PQ/HLG) the
picture as rendered on screen (tone-mapped to SDR) is captured instead, at up
to 1920 px wide, because a raw HDR frame would look wrong as a JPEG.

## Files that cannot hold a cover (WMV, AVI, FLV, ...)

These containers have no usable place for a cover, so the app offers to
repackage the file as MKV instead. After a confirmation dialog it:

1. copies video and audio into `<name>.mkv` in the same folder with ffmpeg
   (`-c copy`, nothing is re-encoded),
2. reads the new file back and compares the MD5 of every audio/video packet
   stream with the original,
3. embeds the cover in the new file and verifies it,
4. and only then deletes the original file.

If any step fails, the partial file is removed and the original is left
untouched. If `<name>.mkv` already exists, nothing is done. Unlike the in-place
cover edit this rewrites the whole file, so it takes as long as copying it.

This feature needs an `ffmpeg` executable: next to the app's executable, in
`/opt/homebrew/bin` or `/usr/local/bin` (macOS), or on `PATH`. Without it the
button stays disabled for these files and says why. The Windows CI build puts
`ffmpeg.exe` into the release folder.

## How the file is changed

Audio and video are never re-encoded and never rewritten. The edit is done in
place, so it takes about as long as writing one JPEG even for a 100 GB file on
a network share, and needs no free space for a second copy:

- **MKV**: a new attachments element is appended to the end of the file, then
  three small overwrites make it live (segment size, seek head, and the old
  attachments element is turned into a void). Other attachments (fonts) are
  kept.
- **MP4**: a copy of the `moov` index with the new `covr` atom is appended to
  the end of the file, then the old `moov` is renamed to `free` (a 4-byte
  write). Media data does not move, so sample offsets stay valid.

Safety:

- The file is a valid, playable video after every single step, so an
  interruption (crash, lost network) cannot leave a broken video; at worst the
  old cover is still the active one.
- Before the first byte is written, the original bytes of every region to be
  overwritten and the original file length are saved in a local journal
  (application support folder). The next time the file is opened in the app an
  unfinished edit is rolled back byte for byte.
- After writing, the cover is read back from the file and compared; on any
  mismatch the edit is rolled back.
- Files with a structure the writer does not fully understand are refused with
  a message instead of being modified (fragmented MP4, MKV without a seek head
  or without free space next to it, size mismatches, ...).

Trade-offs: each cover change makes the file grow by the size of the new cover
(MKV: plus any other attachments; MP4: plus the size of the `moov` index), and
an MP4 that was "fast start" has its index at the end afterwards (irrelevant
for local playback).

## Build

Requires the [Flutter SDK](https://docs.flutter.dev/get-started/install)
(3.50 or newer, desktop support enabled).

macOS (Xcode and CocoaPods installed):

```
flutter build macos --release
# -> build/macos/Build/Products/Release/Coverix.app
```

Windows (Visual Studio 2022 with the "Desktop development with C++" workload):

```
flutter build windows --release
# -> build\windows\x64\runner\Release\  (ship the whole folder)
```

## Test

The cover writer is plain Dart in `lib/cover/` and has a command line front
end, `tool/cover_cli.dart`.

```
flutter test                          # writer tests on generated samples (needs ffmpeg); also run on Windows in CI
tool/make_samples.sh /tmp/samples     # small throwaway videos (needs ffmpeg)
tool/verify.sh /tmp/samples           # needs ffmpeg; uses mkvmerge if present
```

`verify.sh` works on copies. For every sample it embeds a cover twice and
checks that the cover reads back (own reader, ffprobe, mkvmerge), that all
audio/video packets are bit-identical to the original (ffmpeg `streamhash`),
that ffmpeg and mkvmerge report no errors, and that an edit interrupted at
every possible step still leaves a playable file and rolls back to a
byte-identical original.

The GitHub workflow `.github/workflows/windows.yml` runs the tests on Windows,
builds the Windows release and uploads it as the `coverix-windows-x64`
artifact.

Set `COVER_FRAME_DEBUG=1` in the environment to print mpv's log to stdout.

## Layout

- `lib/main.dart` - the window: player, controls, capture.
- `lib/cover/` - container detection, cover reader/writer, journaled in-place edit, convert-to-MKV.
- `lib/strings.dart` - UI text in sixteen languages.
- `lib/backdrop.dart`, `lib/crop_dialog.dart` - window backdrop, crop step.
- `design/` - icon source, logo, screenshot.
- `macos/`, `windows/` - Flutter platform runners.
- `tool/` - CLI and test scripts.
