# Video Compressor

A tiny Windows app that shrinks huge videos into WhatsApp-friendly files using hardware-accelerated **HEVC (H.265)** or **H.264** — with a **built-in video player**, so nobody needs to install codecs or VLC.

![Windows 10/11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4)
![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE)
![License MIT](https://img.shields.io/badge/License-MIT-green)

## Features

- **Drag & drop** any common video file (mp4, mkv, mov, avi, webm, …)
- **Presets**: 1080p / 720p / 480p, or a **custom target size in MB**
- **Codec switcher**:
  - **HEVC (H.265)** — smallest files, hardware-accelerated with Intel Quick Sync
  - **H.264** — maximum compatibility with old phones, TVs and editors
- **Built-in mpv player** — HEVC plays instantly with zero extra installs
- **Live progress** — percentage, encoding speed and time remaining
- **Cancel anytime** — a partial file is deleted, never left behind
- **Originals are never touched** — output is written next to the source as `<name>_compressed.mp4`
- **Automatic updates** from this repository's GitHub Releases

## Install

### Option A — Installer (recommended)

Go to **[Releases](https://github.com/shelby1ex/video-compressor/releases/latest)**
and download **`VideoCompressorSetup-<version>.exe`**, then run it.

- Installs for the current user — **no admin rights needed**
- Creates a **Video Compressor** shortcut on your Desktop
- Bundles `ffmpeg` and the built-in **mpv** player (nothing else to install)
- Windows SmartScreen may warn because the installer is unsigned:
  click **More info → Run anyway**.

### Option B — install.ps1 from source

1. Download this repository (green **Code** button → **Download ZIP**) and extract it.
2. Right-click `install.ps1` → **Run with PowerShell**
   (or run `powershell -ExecutionPolicy Bypass -File install.ps1` in the folder).

The script:

- copies the app to `%LOCALAPPDATA%\Programs\VideoCompressor`
- downloads `ffmpeg` and `mpv` (they are too large for GitHub's file limit)
- creates a **Video Compressor** shortcut on your Desktop
- launches the app

### Option C — manual

Copy `compress.ps1`, `launch.vbs`, `app.ico` and `version.txt` into a folder, then place:

```
VideoCompressor\
  compress.ps1
  launch.vbs
  app.ico
  version.txt
  ffmpeg.exe
  ffprobe.exe
  mpv\mpv.exe
```

and double-click `launch.vbs`.

## Usage

1. Drag a video onto the window (or click the drop zone to browse).
2. Pick a **preset** and an **output codec**.
   For *Custom target size*, type the size in MB (e.g. `500`).
3. Press **Compress** and watch the progress.
4. When it finishes, press **Play result** — the built-in player opens it.
   **Open folder** reveals the output.

## How it works

The encoder command is roughly:

```
ffmpeg -i input.mp4 -vf fps=30,hqdn3d=2:1.5:6:6,scale=-2:min(ih\,1080) \
  -c:v hevc_qsv -preset slow -profile:v main -extbrc 1 -tag:v hvc1 \
  -b:v 1000k -maxrate 2500k -bufsize 5000k \
  -c:a aac -b:a 96k -ac 2 -movflags +faststart output.mp4
```

- **Intel Quick Sync** (`hevc_qsv`) does the heavy lifting; if it is unavailable
  the app automatically falls back to `libx264`.
- `extbrc` gives smart, scene-aware bitrate allocation at a low average bitrate.
- `hqdn3d` light denoise removes compression noise before encoding, which
  saves a lot of bits on gameplay/desktop footage.
- `-tag:v hvc1` makes the HEVC file play nicely on iPhones and in QuickTime.
- H.264 presets use ~1.5× the HEVC bitrate for comparable quality; a custom
  target size is always honored exactly regardless of codec.

## Updating

The app checks this repository's latest GitHub Release when it starts.
When a newer version exists, a link appears at the bottom:

> Update available: v1.2.0 - click to install

Click it, confirm and the app downloads the release's update package,
replaces its own scripts, and restarts automatically. Your videos are never
touched and you never need to download source code manually.

You can also click **Check for updates** at any time.

## Releasing a new version (maintainers)

1. Change the app and bump `version.txt` (e.g. `1.1.0` → `1.2.0`).
2. Commit and push to `main`:

   ```bash
   git add -A
   git commit -m "v1.2.0 - what changed"
   git push
   ```

3. The **Release** GitHub Actions workflow automatically:
   - downloads ffmpeg + mpv
   - builds **`VideoCompressorSetup-<version>.exe`** (Inno Setup installer)
   - builds a small update package for the in-app updater
   - publishes both as release assets

Installed apps offer the update the next time they start.

> GitHub always adds auto-generated "Source code" links to a release — that is
> a platform feature and cannot be removed. The real download is the
> **Setup .exe** listed above them.

> The repository intentionally does **not** contain `ffmpeg.exe`, `ffprobe.exe`
> or `mpv` — they exceed GitHub's 100 MB file limit. CI bundles them into the
> installer, and `install.ps1` fetches them for source installs.

## Project layout

| File | Purpose |
| --- | --- |
| `compress.ps1` | The whole WinForms app (UI, ffmpeg pipeline, updater) |
| `launch.vbs` | Starts PowerShell hidden, no console window |
| `installer/VideoCompressor.iss` | Inno Setup script — builds the Setup .exe |
| `install.ps1` | Installs the app + downloads binaries + desktop shortcut |
| `version.txt` | Current version, checked against GitHub Releases |
| `.github/workflows/release.yml` | Builds the installer and publishes the release |

## Third-party components

Not included in this repository; downloaded by `install.ps1`:

- [ffmpeg](https://ffmpeg.org/) — Windows essentials build by [gyan.dev](https://www.gyan.dev/ffmpeg/builds/) (GPL)
- [mpv](https://mpv.io/) — Windows build by [shinchiro](https://github.com/shinchiro/mpv-winbuild-cmake) (GPL/LGPL)

## License

The app code in this repository is released under the [MIT License](LICENSE).
ffmpeg and mpv remain under their own licenses.
