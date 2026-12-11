param([switch]$NoPause)

# Video Compressor installer
# Copies the app, downloads ffmpeg + mpv, creates a Desktop shortcut.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$Here = $PSScriptRoot
if (-not $Here) { $Here = Split-Path -Parent $MyInvocation.MyCommand.Path }
$AppDir = Join-Path $env:LOCALAPPDATA 'Programs\VideoCompressor'
$TempRoot = Join-Path $env:TEMP ('vc_install_' + [guid]::NewGuid().ToString('N'))
$Cleanup = New-Object System.Collections.ArrayList

function Write-Step([string]$Text) {
    Write-Host ""
    Write-Host "==> $Text" -ForegroundColor Cyan
}

function Download-File([string]$Url, [string]$Dest) {
    Write-Host "    Downloading $Url"
    Invoke-WebRequest -Uri $Url -OutFile $Dest -UseBasicParsing
}

function Get-MpvExe {
    $p = Join-Path $AppDir 'mpv\mpv.exe'
    if (Test-Path $p) { return $p }
    $p2 = Join-Path $AppDir 'mpv.exe'
    if (Test-Path $p2) { return $p2 }
    return $null
}

try {
    New-Item -ItemType Directory -Force -Path $AppDir | Out-Null
    New-Item -ItemType Directory -Force -Path $TempRoot | Out-Null

    Write-Step "Installing app files to $AppDir"

    # Close an already running instance so files can be replaced cleanly.
    $running = @(Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -eq 'Video Compressor' })
    foreach ($p in $running) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }

    foreach ($name in @('compress.ps1', 'launch.vbs', 'app.ico', 'version.txt')) {
        $src = Join-Path $Here $name
        if (-not (Test-Path $src)) {
            if ($name -eq 'version.txt') { continue }
            throw "Missing '$name' next to install.ps1. Extract the full repository first."
        }
        Copy-Item -LiteralPath $src -Destination (Join-Path $AppDir $name) -Force
    }
    Write-Host "    App files copied."

    # ---------- ffmpeg ----------
    if (-not (Test-Path (Join-Path $AppDir 'ffmpeg.exe')) -or -not (Test-Path (Join-Path $AppDir 'ffprobe.exe'))) {
        Write-Step "Downloading ffmpeg (about 100 MB, one time)"
        $zip = Join-Path $TempRoot 'ffmpeg.zip'
        Download-File 'https://github.com/BtbN/FFmpeg-Builds/releases/latest/download/ffmpeg-master-latest-win64-gpl.zip' $zip
        $extract = Join-Path $TempRoot 'ffmpeg'
        Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
        $ff = Get-ChildItem -LiteralPath $extract -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1
        $fp = Get-ChildItem -LiteralPath $extract -Recurse -Filter 'ffprobe.exe' | Select-Object -First 1
        if (-not $ff -or -not $fp) { throw 'ffmpeg binaries were not found in the downloaded archive.' }
        Copy-Item -LiteralPath $ff.FullName -Destination (Join-Path $AppDir 'ffmpeg.exe') -Force
        Copy-Item -LiteralPath $fp.FullName -Destination (Join-Path $AppDir 'ffprobe.exe') -Force
        Write-Host "    ffmpeg installed."
    } else {
        Write-Host "    ffmpeg already present."
    }

    # ---------- mpv ----------
    if (-not (Get-MpvExe)) {
        Write-Step "Downloading the built-in player (mpv)"
        try {
            $headers = @{ 'User-Agent' = 'VideoCompressor-Installer' }
            $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest' -Headers $headers
            $asset = $rel.assets | Where-Object { $_.name -like 'mpv-x86_64-*.7z' } | Select-Object -First 1
            if (-not $asset) { throw 'No mpv build found in the latest release.' }
            $dl = Join-Path $TempRoot $asset.name
            Download-File $asset.browser_download_url $dl

            $seven = Join-Path $TempRoot '7zr.exe'
            Download-File 'https://www.7-zip.org/a/7zr.exe' $seven
            $mpvDir = Join-Path $AppDir 'mpv'
            New-Item -ItemType Directory -Force -Path $mpvDir | Out-Null
            & $seven x $dl ("-o" + $mpvDir) -y | Out-Null
            if (-not (Test-Path (Join-Path $mpvDir 'mpv.exe'))) { throw 'mpv.exe was not found after extraction.' }
            Write-Host "    mpv installed."
        } catch {
            Write-Warning "mpv could not be installed: $($_.Exception.Message)"
            Write-Warning "The app will still work, but Play will fall back to VLC or the default player."
        }
    } else {
        Write-Host "    Built-in player already present."
    }

    # ---------- shortcut ----------
    Write-Step "Creating the Desktop shortcut"
    $ws = New-Object -ComObject WScript.Shell
    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnk = $ws.CreateShortcut((Join-Path $desktop 'Video Compressor.lnk'))
    $lnk.TargetPath = Join-Path $AppDir 'launch.vbs'
    $lnk.WorkingDirectory = $AppDir
    $lnk.IconLocation = (Join-Path $AppDir 'app.ico') + ',0'
    $lnk.Description = 'Compress videos to HEVC or H.264 with a built-in player'
    $lnk.Save()
    Write-Host "    Shortcut: $(Join-Path $desktop 'Video Compressor.lnk')"

    Write-Step "Starting Video Compressor"
    Start-Process -FilePath 'wscript.exe' -ArgumentList ('"' + (Join-Path $AppDir 'launch.vbs') + '"')

    Write-Host ""
    Write-Host "Install complete." -ForegroundColor Green
} catch {
    Write-Host ""
    Write-Host "Install failed: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) {
        Write-Host "Press Enter to close..."
        [void](Read-Host)
    }
    exit 1
} finally {
    Remove-Item -LiteralPath $TempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

if (-not $NoPause) {
    Write-Host "Press Enter to close..."
    [void](Read-Host)
}
