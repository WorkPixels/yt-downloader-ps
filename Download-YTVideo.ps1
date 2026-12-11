<#
.SYNOPSIS
    Downloads videos, audio, or transcripts from YouTube, X.com, Facebook & more using yt-dlp and FFmpeg.
.DESCRIPTION
    Command-line companion for downloading media via share link or standard URL.
    Supports YouTube, X.com (Twitter), Facebook, Instagram, TikTok and other major video platforms.
    Handles resolution selection, audio-only extraction (MP3), transcripts (.txt / .srt),
    time-range clipping, and universal H.264/AAC MP4 muxing.
.PARAMETER Url
    The media URL or share link (YouTube, X.com, Facebook, etc.)
.PARAMETER OutputDir
    Destination folder for downloaded media. Defaults to current directory or Downloads.
.PARAMETER Quality
    Video quality limit ('best', '1080p', '720p', 'audio', 'transcript-txt', 'transcript-srt'). Default is 'best'.
.PARAMETER AudioOnly
    Extract only audio as MP3 (320 kbps).
.PARAMETER Transcript
    Download only the video's transcript (captions) without downloading the video.
.PARAMETER TranscriptFormat
    Format for transcript: 'txt' (clean text without timestamps) or 'srt' (subtitles with timestamps). Default is 'txt'.
.PARAMETER StartTime
    Start timestamp for clipping (e.g. "00:15", "01:30", "15" or "00:01:30").
.PARAMETER EndTime
    End timestamp for clipping (e.g. "00:45", "02:10", "90" or "00:02:10").
.EXAMPLE
    .\Download-YTVideo.ps1 -Url "https://youtu.be/dQw4w9WgXcQ"
.EXAMPLE
    # Download transcript only as clean plain text (.txt)
    .\Download-YTVideo.ps1 -Url "https://youtu.be/dQw4w9WgXcQ" -Transcript
.EXAMPLE
    # Clip from 15 seconds to 1 minute 30 seconds
    .\Download-YTVideo.ps1 -Url "https://youtu.be/dQw4w9WgXcQ" -StartTime "00:15" -EndTime "01:30"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0, HelpMessage = "YouTube URL or share link")]
    [string]$Url,

    [Parameter(Position = 1)]
    [string]$OutputDir = (Join-Path $env:USERPROFILE "Downloads"),

    [Parameter()]
    [ValidateSet("best", "1080p", "720p", "audio", "transcript-txt", "transcript-srt")]
    [string]$Quality = "best",

    [Parameter()]
    [switch]$AudioOnly,

    [Parameter()]
    [switch]$Transcript,

    [Parameter()]
    [ValidateSet("txt", "srt")]
    [string]$TranscriptFormat = "txt",

    [Parameter()]
    [string]$StartTime,

    [Parameter()]
    [string]$EndTime,

    [Parameter()]
    [string]$CookiesFromBrowser = "",

    [Parameter()]
    [string]$CookiesFile = ""
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$BinDir = Join-Path $ScriptDir "bin"

function Find-Binary {
    param([string]$Name)
    $localPath = Join-Path $BinDir "$Name.exe"
    if (Test-Path $localPath) { return $localPath }
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-YtDlpRunner {
    $py = Get-Command "python" -ErrorAction SilentlyContinue
    if (-not $py) { $py = Get-Command "py" -ErrorAction SilentlyContinue }
    if ($py) {
        $ver = & $py.Source -m yt_dlp --version 2>$null
        if ($LASTEXITCODE -eq 0 -and $ver) {
            return @{
                Type       = "python"
                Exe        = $py.Source
                PrefixArgs = @("-m", "yt_dlp")
                Display    = "Python yt-dlp (Antivirus Safe)"
            }
        }
    }

    $localPath = Join-Path $BinDir "yt-dlp.exe"
    if (Test-Path $localPath) {
        return @{
            Type       = "standalone"
            Exe        = $localPath
            PrefixArgs = @()
            Display    = $localPath
        }
    }
    $pathCmd = Get-Command "yt-dlp" -ErrorAction SilentlyContinue
    if ($pathCmd) {
        return @{
            Type       = "standalone"
            Exe        = $pathCmd.Source
            PrefixArgs = @()
            Display    = $pathCmd.Source
        }
    }
    return $null
}

function Convert-VttToTxt {
    param([string]$VttPath, [string]$TxtPath, [bool]$DeleteOriginal = $true)
    if (-not [System.IO.File]::Exists($VttPath)) { return }
    $lines = [System.IO.File]::ReadAllLines($VttPath)
    $clean = New-Object System.Collections.ArrayList
    foreach ($line in $lines) {
        $trim = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($trim)) { continue }
        if ($trim -match '^(WEBVTT|Kind:|Language:|NOTE|\d+$|.*-->.*)') { continue }
        $noTags = [System.Text.RegularExpressions.Regex]::Replace($trim, '<[^>]+>', '')
        if ($clean.Count -eq 0 -or $clean[$clean.Count - 1] -ne $noTags) {
            $clean.Add($noTags) | Out-Null
        }
    }
    [System.IO.File]::WriteAllLines($TxtPath, [string[]]$clean)
    if ($DeleteOriginal -and [System.IO.File]::Exists($TxtPath)) {
        try { [System.IO.File]::Delete($VttPath) } catch {}
    }
}

$runner = Get-YtDlpRunner
$ffmpeg = Find-Binary "ffmpeg"

if (-not $runner) {
    Write-Warning "Missing yt-dlp! Looking for Python yt-dlp module or yt-dlp.exe..."
    exit 1
}

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$outputTemplate = Join-Path $OutputDir "%(title).80s [%(id)s].%(ext)s"
$argsList = @(
    "--remote-components", "ejs:github",
    "--windows-filenames",
    "--trim-filenames", "80",
    "--no-playlist",
    "--force-overwrites",
    "-o", $outputTemplate
)

if ($ffmpeg) {
    $argsList += @("--ffmpeg-location", $ffmpeg)
}

if (-not [string]::IsNullOrWhiteSpace($CookiesFromBrowser)) {
    $argsList += @("--cookies-from-browser", $CookiesFromBrowser.Trim())
} elseif (-not [string]::IsNullOrWhiteSpace($CookiesFile) -and (Test-Path $CookiesFile)) {
    $argsList += @("--cookies", $CookiesFile)
}

$isTranscript = $Transcript -or ($Quality -eq "transcript-txt") -or ($Quality -eq "transcript-srt")

if ($isTranscript) {
    Write-Host "Mode: Transcript Only (Skipping video download)" -ForegroundColor Yellow
    $argsList += @("--skip-download", "--write-auto-sub", "--write-sub", "--sub-lang", "en.*,en", "--sub-format", "vtt/srt/best")
} else {
    if ($StartTime -or $EndTime) {
        $s = if ($StartTime) { $StartTime.Trim() } else { "0" }
        $e = if ($EndTime) { $EndTime.Trim() } else { "inf" }
        $sectionArg = "*$s-$e"
        Write-Host "Clipping section: $sectionArg (via FFmpeg seek)" -ForegroundColor Yellow
        $argsList += @("--download-sections", "`"$sectionArg`"", "--force-keyframes-at-cuts")
    }

    if ($AudioOnly -or ($Quality -eq "audio")) {
        Write-Host "Mode: Audio Only (MP3 via FFmpeg)" -ForegroundColor Cyan
        $argsList += @("-x", "--audio-format", "mp3", "--audio-quality", "320K")
    } elseif ($Quality -eq "1080p") {
        Write-Host "Mode: 1080p Universal H.264 MP4 (X Compatible)" -ForegroundColor Cyan
        $argsList += @(
            "-f", "bestvideo[height<=1080][vcodec^=avc1][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<=1080]+bestaudio/best[height<=1080]",
            "--merge-output-format", "mp4",
            "--postprocessor-args", "Merger:-c:v libx264 -preset veryfast -crf 20 -c:a aac -b:a 192k -pix_fmt yuv420p -movflags +faststart"
        )
    } elseif ($Quality -eq "720p") {
        Write-Host "Mode: 720p Universal H.264 MP4 (X Compatible)" -ForegroundColor Cyan
        $argsList += @(
            "-f", "bestvideo[height<=720][vcodec^=avc1][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<=720]+bestaudio/best[height<=720]",
            "--merge-output-format", "mp4",
            "--postprocessor-args", "Merger:-c:v libx264 -preset veryfast -crf 20 -c:a aac -b:a 192k -pix_fmt yuv420p -movflags +faststart"
        )
    } else {
        Write-Host "Mode: Best Available Universal H.264 MP4 (X Compatible)" -ForegroundColor Cyan
        $argsList += @(
            "-f", "bestvideo[vcodec^=avc1][ext=mp4]+bestaudio[ext=m4a]/bestvideo[ext=mp4]+bestaudio[ext=m4a]/bestvideo+bestaudio/best",
            "--merge-output-format", "mp4",
            "--postprocessor-args", "Merger:-c:v libx264 -preset veryfast -crf 20 -c:a aac -b:a 192k -pix_fmt yuv420p -movflags +faststart"
        )
    }
}

$argsList += "`"$Url`""

Write-Host "Target output folder: $OutputDir" -ForegroundColor Green
Write-Host "Executing via $($runner.Display)..." -ForegroundColor Gray

$finalArgs = @($runner.PrefixArgs) + $argsList
& $runner.Exe $finalArgs

if ($isTranscript -and ($TranscriptFormat -eq "txt" -or $Quality -eq "transcript-txt")) {
    $subFile = Get-ChildItem -LiteralPath $OutputDir | Where-Object { $_.Extension -match '\.(vtt|srt)$' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($subFile) {
        $txtFile = $subFile.FullName -replace '\.(?:[a-z]{2}(?:-[a-zA-Z0-9]+)?)?\.(?:vtt|srt)$', '.txt'
        if ($txtFile -eq $subFile.FullName) {
            $txtFile = [System.IO.Path]::ChangeExtension($subFile.FullName, ".txt")
        }
        Convert-VttToTxt -VttPath $subFile.FullName -TxtPath $txtFile -DeleteOriginal $true
        Write-Host "Clean text transcript created: $txtFile" -ForegroundColor Green
    }
}
