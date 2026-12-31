First public version.

Packages are added as each platform's build finishes.

Downloads are not code-signed, so the system warns the first time you open
the app:

- **macOS** (`Coverix-macos.dmg`, Apple silicon and Intel): open the disk
  image and drag Coverix onto Applications, then right-click it there and
  choose Open. If macOS still refuses, allow it under System Settings >
  Privacy & Security ("Open Anyway").
- **Windows** (`Coverix-Setup.exe`): run the installer. On the SmartScreen
  notice choose "More info", then "Run anyway". It installs for your user
  only, adds a Start menu entry and an "Open with" entry for videos, and can
  be removed from Windows' installed apps list. `Coverix-windows-x64.zip` is
  the same app without an installer: unzip the folder and run `coverix.exe`.
- **Linux** (`Coverix-linux-x64.tar.gz`): needs libmpv and GTK 3 from the
  system (Debian/Ubuntu: `sudo apt install libmpv2 libgtk-3-0`), then run
  `./coverix` from the unpacked folder.

The macOS build is the one in daily use. The Windows and Linux builds pass
the automated tests but have not been tried by hand yet; reports are welcome.

See `THIRD_PARTY.md` in each package for the licenses of the bundled ffmpeg
and other components.
