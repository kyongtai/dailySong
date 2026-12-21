# MORO WAVES Playlist Studio

Standalone macOS video creator for MORO WAVES. This app is isolated from the Daily Song client and does not modify the existing automation.

## Build

On macOS 13 or later, run `bash moro-waves/build.sh`. The app bundle is created at `moro-waves/build/MORO WAVES Playlist Studio.app`.

FFmpeg must be installed with `brew install ffmpeg`. The app checks common Homebrew locations and `/usr/local/bin/ffmpeg`.

## Defaults

- Audio source: `~/Documents/dailySong/songs/`
- Projects/output: `~/Documents/moro-waves/projects/`
- Video: MP4, 1920x1080, 30 fps, H.264 + AAC

Audio originals are only read. Selected tracks are copied into the project before rendering.

## Install

Download the `MORO-WAVES-macOS` artifact from the GitHub Actions run, unzip it, and move the app to Applications. The unsigned test build may require Control-click > Open on first launch.


Build pipeline: every change under `moro-waves/` produces a downloadable macOS `.app` ZIP artifact on GitHub Actions. This is an unsigned test build; FFmpeg is installed separately with Homebrew.
