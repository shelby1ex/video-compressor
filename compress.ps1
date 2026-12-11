param([switch]$SelfTest, [string]$TestEncode, [switch]$TestUpdate, [switch]$TestUpdateApply)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$ErrorActionPreference = 'Stop'

$script:AppDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:FFmpeg  = Join-Path $script:AppDir 'ffmpeg.exe'
$script:FFprobe = Join-Path $script:AppDir 'ffprobe.exe'

if (-not (Test-Path $script:FFmpeg) -or -not (Test-Path $script:FFprobe)) {
    [Windows.Forms.MessageBox]::Show("ffmpeg.exe / ffprobe.exe not found next to the app.", 'Video Compressor', 'OK', 'Error') | Out-Null
    exit 1
}

$script:AppVersion = '0.0.0'
$verFile = Join-Path $script:AppDir 'version.txt'
if (Test-Path $verFile) {
    $vLine = Get-Content $verFile -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($vLine) { $script:AppVersion = $vLine.Trim() }
}

Add-Type @'
using System.Runtime.InteropServices;
public static class SleepCtl {
    [DllImport("kernel32.dll")]
    public static extern uint SetThreadExecutionState(uint esFlags);
}
'@

function Get-MediaInfo {
    param([string]$Path)
    $raw = & $script:FFprobe -v error -select_streams v:0 -show_entries stream=width,height,avg_frame_rate -show_entries format=duration,size -of json $Path 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Could not read the selected file.' }
    $data = $raw | ConvertFrom-Json
    $st = $data.streams[0]
    if (-not $st) { throw 'No video track found in this file.' }
    $num = 30.0; $den = 1.0
    if ($st.avg_frame_rate) {
        $parts = "$($st.avg_frame_rate)" -split '/'
        if ($parts.Count -eq 2 -and [double]$parts[1] -gt 0) { $num = [double]$parts[0]; $den = [double]$parts[1] }
    }
    $dur = 0.0
    if ($data.format.duration) { $dur = [double]$data.format.duration }
    if ($dur -le 0) { throw 'Could not determine video duration.' }
    [pscustomobject]@{
        Width    = [int]$st.width
        Height   = [int]$st.height
        Fps      = [math]::Round($num / $den, 2)
        Duration = $dur
        Bytes    = [double]$data.format.size
    }
}

function Format-Duration([double]$Seconds) {
    $t = [TimeSpan]::FromSeconds($Seconds)
    if ($t.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds) }
    return ('{0}:{1:00}' -f $t.Minutes, $t.Seconds)
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:0.0} GB' -f ($Bytes / 1GB)) }
    return ('{0:0} MB' -f ($Bytes / 1MB))
}

function Get-TargetVideoKbps([double]$TargetMB, [double]$DurationSec, [int]$AudioKbps) {
    $total = ($TargetMB * 8388.608 / $DurationSec) * 0.985
    $vb = [int][math]::Round($total - $AudioKbps)
    if ($vb -lt 180) { $vb = 180 }
    return $vb
}

$script:Presets = @(
    @{ Label = 'Best quality - 1080p'; Height = 1080; Vb = 1000; Audio = 96 },
    @{ Label = 'Balanced - 720p';      Height = 720;  Vb = 650;  Audio = 96 },
    @{ Label = 'Small - 480p';         Height = 480;  Vb = 560;  Audio = 96 },
    @{ Label = 'Custom target size';   Height = 1080; Vb = $null; Audio = 96 }
)

$script:HasQsv = $false
try {
    $encList = & $script:FFmpeg -hide_banner -encoders 2>$null
    $script:HasQsv = [bool]($encList | Select-String -SimpleMatch 'hevc_qsv')
} catch { }

function Get-EncodeArgs {
    param($Preset, [string]$Src, [string]$Out, $Info, [bool]$WithProgress, [string]$Codec)

    $vb = 0
    if ($Preset.Vb) {
        $vb = [int]$Preset.Vb
        if ($Codec -eq 'h264') { $vb = [int][math]::Round($vb * 1.5) }
    } else {
        $target = 0.0
        [double]::TryParse($script:customBox.Text, [ref]$target) | Out-Null
        $vb = Get-TargetVideoKbps $target $Info.Duration $Preset.Audio
    }
    $max = [int][math]::Round($vb * 2.5)
    $buf = [int]($vb * 5)

    $vf = @()
    if ($Info.Fps -gt 31) { $vf += 'fps=30' }
    $vf += 'hqdn3d=2:1.5:6:6'
    $vf += ('scale=-2:min(ih\,{0})' -f $Preset.Height)
    $filter = $vf -join ','

    $list = New-Object System.Collections.Generic.List[string]
    foreach ($x in @('-y', '-hide_banner', '-i', $Src, '-map', '0:v:0', '-map', '0:a?', '-vf', $filter)) { [void]$list.Add($x) }

    if ($Codec -eq 'hevc' -and $script:HasQsv) {
        foreach ($x in @('-c:v', 'hevc_qsv', '-preset', 'slow', '-profile:v', 'main', '-extbrc', '1', '-tag:v', 'hvc1')) { [void]$list.Add($x) }
    } else {
        foreach ($x in @('-c:v', 'libx264', '-preset', 'fast', '-profile:v', 'high', '-x264-params', 'aq-mode=3')) { [void]$list.Add($x) }
    }
    foreach ($x in @('-b:v', "$($vb)k", '-maxrate', "$($max)k", '-bufsize', "$($buf)k")) { [void]$list.Add($x) }
    foreach ($x in @('-c:a', 'aac', '-b:a', "$($Preset.Audio)k", '-ac', '2', '-movflags', '+faststart')) { [void]$list.Add($x) }
    if ($WithProgress) {
        foreach ($x in @('-progress', 'pipe:1', '-nostats', '-loglevel', 'warning')) { [void]$list.Add($x) }
    }
    [void]$list.Add($Out)
    return $list.ToArray()
}

function ConvertTo-ArgString {
    param([string[]]$ArgList)
    $parts = foreach ($a in $ArgList) {
        if ($a -match '[\s"]') { '"' + ($a -replace '"', '\"') + '"' } else { $a }
    }
    return ($parts -join ' ')
}

function Get-OutputPath([string]$Src) {
    $dir = Split-Path -Parent $Src
    $base = [IO.Path]::GetFileNameWithoutExtension($Src)
    $candidate = Join-Path $dir ($base + '_compressed.mp4')
    $i = 2
    while (Test-Path $candidate) {
        $candidate = Join-Path $dir ($base + "_compressed ($i).mp4")
        $i++
    }
    return $candidate
}

function Find-Vlc {
    $guess = Join-Path $env:LOCALAPPDATA 'Programs\VLC'
    if (Test-Path $guess) {
        $exe = Get-ChildItem $guess -Recurse -Filter vlc.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($exe) { return $exe.FullName }
    }
    return $null
}

function Find-Mpv {
    $p = Join-Path $script:AppDir 'mpv\mpv.exe'
    if (Test-Path $p) { return $p }
    $p2 = Join-Path $script:AppDir 'mpv.exe'
    if (Test-Path $p2) { return $p2 }
    return $null
}

# ---------------- self-update ----------------

$script:RepoApiUrl  = 'https://api.github.com/repos/shelby1ex/video-compressor/releases/latest'
$script:RepoZipUrl  = 'https://github.com/shelby1ex/video-compressor/archive/refs/tags/{0}.zip'
$script:UpdateFiles = @('compress.ps1', 'launch.vbs', 'app.ico', 'version.txt')

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

function ConvertTo-AppVersion([string]$Tag) {
    if (-not $Tag) { return $null }
    try { return [version](($Tag -replace '^[vV]', '').Trim()) } catch { return $null }
}

function Test-NewerRelease([string]$Tag) {
    $remote = ConvertTo-AppVersion $Tag
    $local = ConvertTo-AppVersion $script:AppVersion
    if (-not $remote) { return $false }
    if (-not $local) { return $true }
    return ($remote -gt $local)
}

function New-UpdateWebClient {
    $wc = New-Object Net.WebClient
    $wc.Headers.Add('User-Agent', 'VideoCompressor-Updater')
    $wc.Headers.Add('Accept', 'application/vnd.github+json')
    return $wc
}

function Get-LatestReleaseSync {
    $wc = New-UpdateWebClient
    try {
        return ($wc.DownloadString($script:RepoApiUrl) | ConvertFrom-Json)
    } finally {
        $wc.Dispose()
    }
}

function Get-ReleaseUpdateUrl($Release) {
    $asset = @($Release.assets) | Where-Object { $_.name -like 'VideoCompressor-update-*.zip' } | Select-Object -First 1
    if ($asset) { return $asset.browser_download_url }
    return ($script:RepoZipUrl -f $Release.tag_name)
}

function Start-UpdateCheck {
    param([bool]$Manual)
    if ($script:updatePhase -eq 'checking' -or $script:updatePhase -eq 'downloading' -or $script:updatePhase -eq 'installing') { return }
    $script:updateManual = $Manual
    $script:updatePhase = 'checking'
    $script:latestRelease = $null
    $script:updateLink.Text = 'Checking for updates...'
    $script:updateLink.Enabled = $false
    try {
        $script:updateWc = New-UpdateWebClient
        $script:updateTask = $script:updateWc.DownloadStringTaskAsync($script:RepoApiUrl)
    } catch {
        $script:updatePhase = ''
        $script:updateLink.Text = 'Check for updates'
        $script:updateLink.Enabled = $true
        if ($Manual) {
            [Windows.Forms.MessageBox]::Show("Could not check for updates.`n`n$($_.Exception.Message)", 'Video Compressor', 'OK', 'Warning') | Out-Null
        }
        return
    }
    $script:updateTimer.Start()
}

function Start-UpdateDownload {
    if ($script:proc -and -not $script:proc.HasExited) {
        [Windows.Forms.MessageBox]::Show('Finish or cancel the current compression before updating.', 'Video Compressor', 'OK', 'Information') | Out-Null
        return
    }
    if (-not $script:latestTag) { Start-UpdateCheck $true; return }
    $script:updatePhase = 'downloading'
    $script:updateLink.Text = 'Downloading update...'
    $script:updateLink.Enabled = $false
    $script:updateZipPath = Join-Path $env:TEMP ('vc_update_' + [guid]::NewGuid().ToString('N') + '.zip')
    try {
        $script:updateWc = New-UpdateWebClient
        $url = $script:latestUpdateUrl
        if (-not $url) { $url = $script:RepoZipUrl -f $script:latestTag }
        $script:updateTask = $script:updateWc.DownloadFileTaskAsync($url, $script:updateZipPath)
    } catch {
        $script:updatePhase = ''
        $script:updateLink.Text = 'Check for updates'
        $script:updateLink.Enabled = $true
        [Windows.Forms.MessageBox]::Show("Could not download the update.`n`n$($_.Exception.Message)", 'Video Compressor', 'OK', 'Warning') | Out-Null
        return
    }
    $script:updateTimer.Start()
}

function Expand-AppUpdateArchive([string]$ZipPath) {
    $tmp = Join-Path $env:TEMP ('vc_update_' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        Expand-Archive -LiteralPath $ZipPath -DestinationPath $tmp -Force
        $root = Get-ChildItem -LiteralPath $tmp -Directory | Select-Object -First 1
        $srcDir = $tmp
        if ($root -and (Test-Path -LiteralPath (Join-Path $root.FullName 'compress.ps1'))) {
            $srcDir = $root.FullName
        }
        $copied = 0
        foreach ($name in $script:UpdateFiles) {
            $from = Join-Path $srcDir $name
            if (Test-Path -LiteralPath $from) {
                Copy-Item -LiteralPath $from -Destination (Join-Path $script:AppDir $name) -Force
                $copied++
            }
        }
        if ($copied -eq 0) { throw 'No app files were found in the update archive.' }
        $newVerFile = Join-Path $script:AppDir 'version.txt'
        if (Test-Path $newVerFile) {
            $line = Get-Content $newVerFile -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($line) { $script:AppVersion = $line.Trim() }
        }
        return $script:AppVersion
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Install-DownloadedUpdate {
    $tag = $script:latestTag
    $zip = $script:updateZipPath
    $script:updatePhase = 'installing'
    try {
        [void](Expand-AppUpdateArchive $zip)
        $script:updatePhase = ''
        $script:versionLabel.Text = 'Version ' + $script:AppVersion
        [Windows.Forms.MessageBox]::Show("Updated to $tag.`n`nThe app will now restart.", 'Video Compressor', 'OK', 'Information') | Out-Null
        $vbs = Join-Path $script:AppDir 'launch.vbs'
        Start-Process -FilePath 'wscript.exe' -ArgumentList ('"' + $vbs + '"')
        $script:form.Close()
    } finally {
        Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    }
}

function Poll-Update {
    if (-not $script:updateTask -or -not $script:updateTask.IsCompleted) { return }
    $script:updateTimer.Stop()
    $task = $script:updateTask
    $script:updateTask = $null
    $wasManual = $script:updateManual
    $phase = $script:updatePhase

    if ($task.IsFaulted) {
        $msg = ''
        try { $msg = $task.Exception.GetBaseException().Message } catch { }
        try { if ($script:updateWc) { $script:updateWc.Dispose() } } catch { }
        $script:updateWc = $null
        $script:updatePhase = ''
        $script:updateLink.Text = 'Check for updates'
        $script:updateLink.Enabled = $true
        if ($wasManual) {
            [Windows.Forms.MessageBox]::Show("Could not connect to GitHub.`n`n$msg", 'Video Compressor', 'OK', 'Warning') | Out-Null
        }
        return
    }

    if ($phase -eq 'checking') {
        $rel = $null
        try { $rel = $task.Result | ConvertFrom-Json } catch { }
        try { if ($script:updateWc) { $script:updateWc.Dispose() } } catch { }
        $script:updateWc = $null
        if (-not $rel -or -not $rel.tag_name) {
            $script:updatePhase = ''
            $script:updateLink.Text = 'Check for updates'
            $script:updateLink.Enabled = $true
            if ($wasManual) {
                [Windows.Forms.MessageBox]::Show('No published releases were found yet.', 'Video Compressor', 'OK', 'Information') | Out-Null
            }
            return
        }
        $script:latestRelease = $rel
        if (Test-NewerRelease $rel.tag_name) {
            $script:updatePhase = 'ready'
            $script:latestTag = $rel.tag_name
            $script:latestUpdateUrl = Get-ReleaseUpdateUrl $rel
            $script:updateLink.Text = "Update available: $($rel.tag_name) - click to install"
            $script:updateLink.Enabled = $true
            if ($wasManual) {
                if ($script:proc -and -not $script:proc.HasExited) {
                    [Windows.Forms.MessageBox]::Show("Version $($rel.tag_name) is available.`nFinish the current compression first, then click the update link.", 'Video Compressor', 'OK', 'Information') | Out-Null
                } else {
                    $r = [Windows.Forms.MessageBox]::Show("Version $($rel.tag_name) is available (you have v$($script:AppVersion)).`n`nInstall it now?", 'Video Compressor', 'YesNo', 'Question')
                    if ($r -eq [Windows.Forms.DialogResult]::Yes) { Start-UpdateDownload }
                }
            }
        } else {
            $script:updatePhase = ''
            $script:updateLink.Text = 'Check for updates'
            $script:updateLink.Enabled = $true
            if ($wasManual) {
                [Windows.Forms.MessageBox]::Show("You're up to date.`n`nInstalled version: v$($script:AppVersion)", 'Video Compressor', 'OK', 'Information') | Out-Null
            }
        }
        return
    }

    if ($phase -eq 'downloading') {
        try { if ($script:updateWc) { $script:updateWc.Dispose() } } catch { }
        $script:updateWc = $null
        try {
            Install-DownloadedUpdate
        } catch {
            $script:updatePhase = ''
            $script:updateLink.Text = 'Check for updates'
            $script:updateLink.Enabled = $true
            [Windows.Forms.MessageBox]::Show("The update could not be installed.`n`n$($_.Exception.Message)", 'Video Compressor', 'OK', 'Error') | Out-Null
        }
    }
}

# ---------------- headless test hooks ----------------

if ($TestUpdate) {
    try {
        $rel = Get-LatestReleaseSync
        "Latest release: $($rel.tag_name)"
        "Published: $($rel.published_at)"
        $pkg = @($rel.assets) | Where-Object { $_.name -like 'VideoCompressor-update-*.zip' } | Select-Object -First 1
        if ($pkg) { "Update package: $($pkg.name)" } else { "Update package: tag archive (fallback)" }
        if (Test-NewerRelease $rel.tag_name) {
            "UPDATE AVAILABLE (local v$($script:AppVersion))"
        } else {
            "UP TO DATE (local v$($script:AppVersion))"
        }
        exit 0
    } catch {
        "UPDATE CHECK FAILED: $($_.Exception.Message)"
        exit 1
    }
}

if ($TestUpdateApply) {
    try {
        $rel = Get-LatestReleaseSync
        if (-not (Test-NewerRelease $rel.tag_name)) {
            "ALREADY UP TO DATE (local v$($script:AppVersion))"
            exit 0
        }
        $tag = $rel.tag_name
        "Downloading $tag..."
        $zipPath = Join-Path $env:TEMP ('vc_apply_' + [guid]::NewGuid().ToString('N') + '.zip')
        $wc = New-UpdateWebClient
        try {
            $wc.DownloadFile((Get-ReleaseUpdateUrl $rel), $zipPath)
        } finally {
            $wc.Dispose()
        }
        $newVersion = Expand-AppUpdateArchive $zipPath
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        "UPDATED TO v$newVersion"
        exit 0
    } catch {
        "UPDATE APPLY FAILED: $($_.Exception.Message)"
        exit 1
    }
}

if ($TestEncode) {
    $info = Get-MediaInfo -Path $TestEncode
    $preset = $script:Presets[0]
    $out = Join-Path ([IO.Path]::GetTempPath()) 'vc_test_out.mp4'
    if (Test-Path $out) { Remove-Item $out -Force }
    $a = Get-EncodeArgs $preset $TestEncode $out $info $false 'hevc'
    & $script:FFmpeg @a
    if ($LASTEXITCODE -eq 0 -and (Test-Path $out)) {
        'TEST OK: {0:0.0} MB' -f ((Get-Item $out).Length / 1MB)
        exit 0
    }
    'TEST FAILED'
    exit 1
}

# ---------------- GUI ----------------

[Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object Windows.Forms.Form
$form.Text = 'Video Compressor'
$form.ClientSize = New-Object Drawing.Size(660, 450)
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 9)
$form.BackColor = [Drawing.Color]::FromArgb(245, 246, 250)

$title = New-Object Windows.Forms.Label
$title.Text = 'Video Compressor'
$title.Font = New-Object Drawing.Font('Segoe UI', 17, [Drawing.FontStyle]::Bold)
$title.ForeColor = [Drawing.Color]::FromArgb(31, 36, 48)
$title.SetBounds(20, 12, 620, 34)
$form.Controls.Add($title)

$subtitle = New-Object Windows.Forms.Label
$subtitle.Text = 'Drag & drop a video, pick preset + codec, press Compress. Results play in the built-in player - no codec install needed.'
$subtitle.ForeColor = [Drawing.Color]::FromArgb(110, 115, 130)
$subtitle.SetBounds(22, 46, 620, 18)
$form.Controls.Add($subtitle)

$dropPanel = New-Object Windows.Forms.Panel
$dropPanel.SetBounds(20, 72, 620, 78)
$dropPanel.BackColor = [Drawing.Color]::White
$dropPanel.BorderStyle = 'FixedSingle'
$form.Controls.Add($dropPanel)

$dropLabel = New-Object Windows.Forms.Label
$dropLabel.Text = "Drag && drop a video here`n(click to browse)"
$dropLabel.TextAlign = 'MiddleCenter'
$dropLabel.Dock = 'Fill'
$dropLabel.ForeColor = [Drawing.Color]::FromArgb(110, 115, 130)
$dropLabel.Cursor = [Windows.Forms.Cursors]::Hand
$dropLabel.AllowDrop = $true
$dropPanel.Controls.Add($dropLabel)

$srcInfo = New-Object Windows.Forms.Label
$srcInfo.SetBounds(22, 156, 618, 20)
$srcInfo.ForeColor = [Drawing.Color]::FromArgb(60, 65, 80)
$form.Controls.Add($srcInfo)

$presetLabel = New-Object Windows.Forms.Label
$presetLabel.Text = 'Preset'
$presetLabel.SetBounds(20, 186, 60, 18)
$presetLabel.ForeColor = [Drawing.Color]::FromArgb(110, 115, 130)
$form.Controls.Add($presetLabel)

$combo = New-Object Windows.Forms.ComboBox
$combo.DropDownStyle = 'DropDownList'
$combo.SetBounds(20, 206, 400, 26)
foreach ($p in $script:Presets) { [void]$combo.Items.Add($p.Label) }
$combo.SelectedIndex = 0
$form.Controls.Add($combo)

$codecLabel = New-Object Windows.Forms.Label
$codecLabel.Text = 'Output codec'
$codecLabel.SetBounds(432, 186, 208, 18)
$codecLabel.ForeColor = [Drawing.Color]::FromArgb(110, 115, 130)
$form.Controls.Add($codecLabel)

$codecCombo = New-Object Windows.Forms.ComboBox
$codecCombo.DropDownStyle = 'DropDownList'
$codecCombo.SetBounds(432, 206, 208, 26)
[void]$codecCombo.Items.Add('HEVC (H.265) - smallest size')
[void]$codecCombo.Items.Add('H.264 - plays anywhere')
$codecCombo.SelectedIndex = 0
$form.Controls.Add($codecCombo)

$targetLabel = New-Object Windows.Forms.Label
$targetLabel.Text = 'Target MB:'
$targetLabel.SetBounds(452, 243, 78, 20)
$targetLabel.ForeColor = [Drawing.Color]::FromArgb(110, 115, 130)
$form.Controls.Add($targetLabel)

$customBox = New-Object Windows.Forms.TextBox
$customBox.SetBounds(532, 240, 88, 25)
$customBox.Text = '500'
$customBox.Enabled = $false
$form.Controls.Add($customBox)

$estimate = New-Object Windows.Forms.Label
$estimate.Text = 'Estimated output: -'
$estimate.SetBounds(20, 240, 420, 20)
$estimate.ForeColor = [Drawing.Color]::FromArgb(60, 65, 80)
$form.Controls.Add($estimate)

$btnCompress = New-Object Windows.Forms.Button
$btnCompress.Text = 'Compress'
$btnCompress.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
$btnCompress.SetBounds(20, 274, 200, 44)
$btnCompress.FlatStyle = 'Flat'
$btnCompress.BackColor = [Drawing.Color]::FromArgb(59, 91, 219)
$btnCompress.ForeColor = [Drawing.Color]::White
$btnCompress.Enabled = $false
$form.Controls.Add($btnCompress)

$btnCancel = New-Object Windows.Forms.Button
$btnCancel.Text = 'Cancel'
$btnCancel.SetBounds(232, 274, 90, 44)
$btnCancel.FlatStyle = 'Flat'
$btnCancel.Enabled = $false
$form.Controls.Add($btnCancel)

$btnOpen = New-Object Windows.Forms.Button
$btnOpen.Text = 'Open folder'
$btnOpen.SetBounds(334, 274, 120, 44)
$btnOpen.FlatStyle = 'Flat'
$btnOpen.Enabled = $false
$form.Controls.Add($btnOpen)

$btnPlay = New-Object Windows.Forms.Button
$btnPlay.Text = 'Play result'
$btnPlay.SetBounds(466, 274, 134, 44)
$btnPlay.FlatStyle = 'Flat'
$btnPlay.Enabled = $false
$form.Controls.Add($btnPlay)

$progress = New-Object Windows.Forms.ProgressBar
$progress.SetBounds(20, 334, 620, 22)
$progress.Minimum = 0
$progress.Maximum = 100
$form.Controls.Add($progress)

$status = New-Object Windows.Forms.Label
$status.Text = 'Ready.'
$status.SetBounds(20, 362, 620, 54)
$status.ForeColor = [Drawing.Color]::FromArgb(60, 65, 80)
$form.Controls.Add($status)

$versionLabel = New-Object Windows.Forms.Label
$versionLabel.Text = 'Version ' + $script:AppVersion
$versionLabel.SetBounds(20, 420, 300, 18)
$versionLabel.ForeColor = [Drawing.Color]::FromArgb(140, 145, 158)
$form.Controls.Add($versionLabel)

$updateLink = New-Object Windows.Forms.LinkLabel
$updateLink.Text = 'Check for updates'
$updateLink.SetBounds(380, 419, 260, 18)
$updateLink.TextAlign = 'MiddleRight'
$updateLink.LinkColor = [Drawing.Color]::FromArgb(59, 91, 219)
$updateLink.ActiveLinkColor = [Drawing.Color]::FromArgb(28, 42, 100)
$form.Controls.Add($updateLink)

$script:form = $form
$script:combo = $combo
$script:codecCombo = $codecCombo
$script:customBox = $customBox
$script:estimate = $estimate
$script:progress = $progress
$script:status = $status
$script:btnCompress = $btnCompress
$script:btnCancel = $btnCancel
$script:btnOpen = $btnOpen
$script:btnPlay = $btnPlay
$script:dropPanel = $dropPanel
$script:dropLabel = $dropLabel
$script:srcInfo = $srcInfo
$script:versionLabel = $versionLabel
$script:updateLink = $updateLink

$script:srcPath = $null
$script:mediaInfo = $null
$script:outPath = $null
$script:proc = $null
$script:outTask = $null
$script:errTask = $null
$script:errTail = New-Object System.Collections.ArrayList
$script:startedAt = $null
$script:lastUs = 0
$script:lastPercent = -1
$script:lastSpeed = ''
$script:exitAt = $null
$script:finished = $false
$script:cancelled = $false

$script:timer = New-Object Windows.Forms.Timer
$script:timer.Interval = 400

$script:updatePhase = ''
$script:updateManual = $false
$script:updateWc = $null
$script:updateTask = $null
$script:latestTag = $null
$script:latestRelease = $null
$script:latestUpdateUrl = $null
$script:updateZipPath = $null

$script:updateTimer = New-Object Windows.Forms.Timer
$script:updateTimer.Interval = 500
$script:updateTimer.add_Tick({ Poll-Update })

function Update-Estimate {
    if (-not $script:mediaInfo) { $script:estimate.Text = 'Estimated output: -'; return }
    $p = $script:Presets[$script:combo.SelectedIndex]
    $codec = 'hevc'
    if ($script:codecCombo.SelectedIndex -eq 1) { $codec = 'h264' }
    $codecTxt = if ($codec -eq 'hevc') { 'H.265' } else { 'H.264' }
    $outH = [math]::Min($p.Height, $script:mediaInfo.Height)
    if ($p.Vb) {
        $vb = [int]$p.Vb
        if ($codec -eq 'h264') { $vb = [int][math]::Round($vb * 1.5) }
        $mb = ($vb + $p.Audio) * $script:mediaInfo.Duration / 8388.608 * 1.01
        $bitTxt = '{0:0.00} Mbps' -f ($vb / 1000)
        $script:estimate.Text = ('Estimated output: ~{0:0} MB - {1}p {2} (~{3})' -f $mb, $outH, $codecTxt, $bitTxt)
    } else {
        $t = 0.0
        if ([double]::TryParse($script:customBox.Text, [ref]$t) -and $t -gt 0) {
            $script:estimate.Text = ('Target output: {0:0} MB - {1}p {2}' -f $t, $outH, $codecTxt)
        } else {
            $script:estimate.Text = 'Enter a target size in MB'
        }
    }
}

function Set-SourceFile([string]$Path) {
    if ($script:proc -and -not $script:proc.HasExited) { return }
    try {
        $info = Get-MediaInfo -Path $Path
        $script:srcPath = $Path
        $script:mediaInfo = $info
        $script:dropLabel.Text = (Split-Path -Leaf $Path) + "`n(click to change)"
        $script:srcInfo.Text = ('{0} x {1}  -  {2:0.#} fps  -  {3}  -  {4}' -f $info.Width, $info.Height, $info.Fps, (Format-Duration $info.Duration), (Format-Size $info.Bytes))
        $script:btnCompress.Enabled = $true
        $script:btnOpen.Enabled = $false
        $script:btnPlay.Enabled = $false
        $script:progress.Value = 0
        $script:status.Text = 'Ready.'
        Update-Estimate
    } catch {
        [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Video Compressor', 'OK', 'Warning') | Out-Null
    }
}

function Open-VideoDialog {
    if ($script:proc -and -not $script:proc.HasExited) { return }
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Videos|*.mp4;*.mkv;*.mov;*.avi;*.webm;*.m4v;*.wmv;*.flv;*.ts;*.mts;*.3gp|All files|*.*'
    if ($dlg.ShowDialog() -eq 'OK') { Set-SourceFile $dlg.FileName }
}

function Set-UiRunning {
    $script:combo.Enabled = $false
    $script:codecCombo.Enabled = $false
    $script:customBox.Enabled = $false
    $script:btnCompress.Enabled = $false
    $script:btnCancel.Enabled = $true
    $script:btnOpen.Enabled = $false
    $script:btnPlay.Enabled = $false
    $script:dropPanel.AllowDrop = $false
    $script:dropLabel.AllowDrop = $false
}

function Set-UiIdle {
    $script:combo.Enabled = $true
    $script:codecCombo.Enabled = $true
    $script:customBox.Enabled = ($script:combo.SelectedIndex -eq 3)
    $script:btnCompress.Enabled = [bool]$script:srcPath
    $script:btnCancel.Enabled = $false
    $script:dropPanel.AllowDrop = $true
    $script:dropLabel.AllowDrop = $true
}

function Drain-Streams {
    if ($script:outTask) {
        while ($script:outTask -and $script:outTask.IsCompleted) {
            $line = $null
            try { $line = $script:outTask.Result } catch { $line = $null }
            if ($null -eq $line) { $script:outTask = $null; break }
            if ($line -match '^out_time_us=(\d+)$') { $script:lastUs = [double]$Matches[1] }
            elseif ($line -match '^speed=([\d\.]+)x') { $script:lastSpeed = $Matches[1] }
            try { $script:outTask = $script:proc.StandardOutput.ReadLineAsync() } catch { $script:outTask = $null }
        }
    }
    if ($script:errTask) {
        while ($script:errTask -and $script:errTask.IsCompleted) {
            $line = $null
            try { $line = $script:errTask.Result } catch { $line = $null }
            if ($null -eq $line) { $script:errTask = $null; break }
            if ($line.Trim()) {
                [void]$script:errTail.Add($line.Trim())
                if ($script:errTail.Count -gt 40) { $script:errTail.RemoveAt(0) }
            }
            try { $script:errTask = $script:proc.StandardError.ReadLineAsync() } catch { $script:errTask = $null }
        }
    }
}

function Complete-Encode {
    if ($script:finished) { return }
    $script:finished = $true
    $script:timer.Stop()
    try { [void][SleepCtl]::SetThreadExecutionState(0x80000000) } catch { }
    $code = -1
    try { $code = $script:proc.ExitCode } catch { }
    $out = $script:outPath
    $wasCancelled = $script:cancelled
    try { $script:proc.Dispose() } catch { }
    $script:proc = $null
    $script:outTask = $null
    $script:errTask = $null

    if ($wasCancelled) {
        try { if ($out -and (Test-Path $out)) { Remove-Item $out -Force } } catch { }
        $script:status.Text = 'Cancelled - no file was written.'
        Set-UiIdle
        return
    }

    if ($code -eq 0 -and $out -and (Test-Path $out)) {
        $mb = (Get-Item $out).Length / 1MB
        $script:status.Text = ('Done - {0:0} MB{1}{2}' -f $mb, "`n", $out)
        $script:btnOpen.Enabled = $true
        $script:btnPlay.Enabled = $true
        [Windows.Forms.MessageBox]::Show(("Compression complete!`n`n{0:0} MB`n{1}" -f $mb, $out), 'Video Compressor', 'OK', 'Information') | Out-Null
    } else {
        $msg = ($script:errTail | Select-Object -Last 10) -join "`r`n"
        if (-not $msg) { $msg = "ffmpeg exited with code $code." }
        $script:status.Text = "Failed (exit $code)."
        [Windows.Forms.MessageBox]::Show("Compression failed.`n`n$msg", 'Video Compressor', 'OK', 'Error') | Out-Null
    }
    Set-UiIdle
}

function Update-RunStatus {
    if (-not $script:proc) { return }
    $pct = 0
    if ($script:mediaInfo -and $script:mediaInfo.Duration -gt 0 -and $script:lastUs -gt 0) {
        $pct = [math]::Min(100, [math]::Round(($script:lastUs / ($script:mediaInfo.Duration * 1000000)) * 100))
    }
    if ($pct -ne $script:lastPercent) {
        $script:progress.Value = [int]$pct
        $script:lastPercent = $pct
    }
    $elapsed = 0.0
    if ($script:startedAt) { $elapsed = ((Get-Date) - $script:startedAt).TotalSeconds }
    $speedTxt = ''
    if ($script:lastSpeed) {
        $speedTxt = "$($script:lastSpeed)x"
    } elseif ($pct -gt 2 -and $elapsed -gt 3) {
        $speedTxt = '{0:0.0}x' -f (($pct / 100 * $script:mediaInfo.Duration) / $elapsed)
    }
    $etaTxt = ''
    if ($pct -gt 2 -and $elapsed -gt 3) {
        $eta = ($elapsed / ($pct / 100)) - $elapsed
        if ($eta -ge 0) { $etaTxt = '  -  ~' + (Format-Duration $eta) + ' left' }
    }
    $script:status.Text = ('Compressing - {0}%  {1}{2}' -f [int]$pct, $speedTxt, $etaTxt)

    if ($script:proc.HasExited) {
        if (-not $script:exitAt) { $script:exitAt = Get-Date }
        $drained = (-not $script:outTask) -and (-not $script:errTask)
        if ($drained -or ((Get-Date) - $script:exitAt).TotalSeconds -gt 3) { Complete-Encode }
    }
}

$script:timer.add_Tick({
    Drain-Streams
    Update-RunStatus
})

function Start-Compress {
    if (-not $script:srcPath) { return }
    $preset = $script:Presets[$script:combo.SelectedIndex]
    $codec = 'hevc'
    if ($script:codecCombo.SelectedIndex -eq 1) { $codec = 'h264' }
    if (-not $preset.Vb) {
        $t = 0.0
        if (-not [double]::TryParse($script:customBox.Text, [ref]$t) -or $t -lt 50 -or $t -gt 1900) {
            [Windows.Forms.MessageBox]::Show('Enter a target size between 50 and 1900 MB.', 'Video Compressor', 'OK', 'Warning') | Out-Null
            return
        }
    }
    $out = Get-OutputPath $script:srcPath
    $script:outPath = $out
    $script:cancelled = $false
    $script:finished = $false
    $script:lastUs = 0
    $script:lastPercent = -1
    $script:lastSpeed = ''
    $script:exitAt = $null
    $script:errTail.Clear()
    Set-UiRunning
    $script:progress.Value = 0
    $script:status.Text = 'Starting encoder...'

    try {
        $a = Get-EncodeArgs $preset $script:srcPath $out $script:mediaInfo $true $codec
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:FFmpeg
        $psi.Arguments = ConvertTo-ArgString $a
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $script:proc = $proc
        $script:outTask = $proc.StandardOutput.ReadLineAsync()
        $script:errTask = $proc.StandardError.ReadLineAsync()
        $script:startedAt = Get-Date
        try { [void][SleepCtl]::SetThreadExecutionState(0x80000001) } catch { }
        $script:timer.Start()
    } catch {
        $script:status.Text = 'Failed to start encoder.'
        Set-UiIdle
        [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Video Compressor', 'OK', 'Error') | Out-Null
    }
}

function Cancel-Encode {
    if ($script:proc -and -not $script:proc.HasExited) {
        $script:cancelled = $true
        try { $script:proc.Kill() } catch { }
    }
}

# -------- event wiring --------

$combo.add_SelectedIndexChanged({
    $script:customBox.Enabled = ($script:combo.SelectedIndex -eq 3)
    Update-Estimate
})

$codecCombo.add_SelectedIndexChanged({
    Update-Estimate
})

$customBox.add_TextChanged({ Update-Estimate })

$updateLink.add_LinkClicked({
    if ($script:updatePhase -eq 'ready') {
        Start-UpdateDownload
    } elseif ($script:updatePhase -eq '') {
        Start-UpdateCheck $true
    }
})

$dropLabel.add_Click({ Open-VideoDialog })
$dropPanel.add_Click({ Open-VideoDialog })

$dropPanel.add_DragEnter({
    param($sender, $e)
    if ($script:proc -and -not $script:proc.HasExited) { return }
    if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) {
        $e.Effect = [Windows.Forms.DragDropEffects]::Copy
    }
})

$dropPanel.add_DragDrop({
    param($sender, $e)
    if ($script:proc -and -not $script:proc.HasExited) { return }
    $files = $e.Data.GetData([Windows.Forms.DataFormats]::FileDrop)
    if ($files -and $files.Count -gt 0) { Set-SourceFile $files[0] }
})

$form.AllowDrop = $true
$form.add_DragEnter({
    param($sender, $e)
    if ($script:proc -and -not $script:proc.HasExited) { return }
    if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) {
        $e.Effect = [Windows.Forms.DragDropEffects]::Copy
    }
})
$form.add_DragDrop({
    param($sender, $e)
    if ($script:proc -and -not $script:proc.HasExited) { return }
    $files = $e.Data.GetData([Windows.Forms.DataFormats]::FileDrop)
    if ($files -and $files.Count -gt 0) { Set-SourceFile $files[0] }
})

$btnCompress.add_Click({ Start-Compress })
$btnCancel.add_Click({ Cancel-Encode })

$btnOpen.add_Click({
    if ($script:outPath -and (Test-Path $script:outPath)) {
        Start-Process explorer.exe -ArgumentList ('/select,"' + $script:outPath + '"')
    }
})

$btnPlay.add_Click({
    if (-not ($script:outPath -and (Test-Path $script:outPath))) { return }
    $quoted = '"' + $script:outPath + '"'
    $mpv = Find-Mpv
    if ($mpv) {
        Start-Process -FilePath $mpv -ArgumentList ('--keep-open=yes ' + $quoted)
    } else {
        $vlc = Find-Vlc
        if ($vlc) {
            Start-Process -FilePath $vlc -ArgumentList $quoted
        } else {
            Start-Process $script:outPath
        }
    }
})

$form.add_FormClosing({
    param($sender, $e)
    if ($script:proc -and -not $script:proc.HasExited) {
        $r = [Windows.Forms.MessageBox]::Show('A compression is running. Stop it and quit?', 'Video Compressor', 'YesNo', 'Question')
        if ($r -eq [Windows.Forms.DialogResult]::Yes) {
            $script:cancelled = $true
            try { $script:proc.Kill() } catch { }
            try { if ($script:outPath -and (Test-Path $script:outPath)) { Remove-Item $script:outPath -Force } } catch { }
        } else {
            $e.Cancel = $true
        }
    }
})

if ($SelfTest) {
    $st = New-Object Windows.Forms.Timer
    $st.Interval = 900
    $st.add_Tick({ $script:form.Close() })
    $form.add_Shown({ $st.Start() })
} else {
    $form.add_Shown({ Start-UpdateCheck $false })
}

[void][Windows.Forms.Application]::Run($script:form)
exit 0
