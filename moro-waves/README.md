# MORO WAVES Playlist Studio

Standalone macOS video creator for MORO WAVES. It is installed and updated separately from the Daily Song client. The existing Daily Song client and automation are not modified.

## Install on your Mac

The installer uses the same local-build method as the Daily Song client. No GitHub Actions run or downloaded build artifact is required.

From the cloned `dailySong` repository folder, run:

```bash
bash macos/install_moro_waves_client.sh
```

The app is installed at:

```
~/Applications/MORO WAVES Playlist Studio.app
```

For later updates, run:

```bash
bash macos/update_moro_waves_client.sh
```

The updater pulls the latest `main` branch, rebuilds the MORO WAVES app locally, replaces only the MORO WAVES app, and launches it. It does not reinstall or alter the Daily Song client.

## Requirements

- macOS 13 or later
- Xcode Command Line Tools (for `swiftc`)
- FFmpeg: `brew install ffmpeg`

## Defaults

- Audio source: `~/Documents/dailySong/songs/`
- Projects/output: `~/Documents/moro-waves/projects/`
- Video: MP4, 1920x1080, 30 fps, H.264 + AAC

Audio originals are read only. Selected tracks are copied into each project before rendering. Output and project files are saved under the MORO WAVES projects folder.

## Manual build

```bash
bash moro-waves/build.sh
```

The app bundle is created at `moro-waves/build/MORO WAVES Playlist Studio.app`.
