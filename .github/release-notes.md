Downloads are not code-signed, so the system warns the first time you open
the app:

- **macOS** (`Coverix-macos.zip`, Apple silicon and Intel): unzip, move
  Coverix to Applications, then right-click it and choose Open. If macOS
  still refuses, allow it under System Settings > Privacy & Security
  ("Open Anyway").
- **Windows** (`Coverix-windows-x64.zip`): unzip the whole folder and run
  `coverix.exe`. On the SmartScreen notice choose "More info", then
  "Run anyway".
- **Linux** (`Coverix-linux-x64.tar.gz`): needs libmpv and GTK 3 from the
  system (Debian/Ubuntu: `sudo apt install libmpv2 libgtk-3-0`), then run
  `./coverix` from the unpacked folder.

The macOS build is the one in daily use. The Windows and Linux builds pass
the automated tests but have not been tried by hand yet; reports are welcome.

See `THIRD_PARTY.md` in each package for the licenses of the bundled ffmpeg
and other components.
