#Requires -Version 5.1
<#
.SYNOPSIS
    Universal Media & Video Downloader (PowerShell + FFmpeg + yt-dlp)
.DESCRIPTION
    A desktop GUI application built in PowerShell and WPF.
    Features:
    - Download videos, audio, and clips from YouTube, X.com (Twitter), Facebook, Instagram, TikTok & more
    - Real-time video preview with platform badges (YouTube, X, Facebook, Web Media)
    - Direct memory-stream thumbnail, title, and creator extraction
    - High-compatibility H.264 / AAC MP4 encoding (100% compatible with X/Twitter, Discord, etc.)
    - Quality options: Best Available, 1080p, 720p, Audio Only (320k MP3)
    - Transcript & Subtitle downloading (Plain Text .txt or Subtitle .srt)
    - Custom time-range clipping/trimming (download only specific seconds or minutes)
    - Bitdefender & Windows Defender safe execution via native Python module
#>

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

[System.Windows.Forms.Application]::EnableVisualStyles()
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$BinDir = Join-Path $ScriptDir "bin"
if (-not (Test-Path $BinDir)) {
    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null
}

function Find-Binary {
    param([string]$Name)
    $localPath = Join-Path $BinDir "$Name.exe"
    if (Test-Path $localPath) { return $localPath }

    $pathCmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($pathCmd) { return $pathCmd.Source }

    return $null
}

function Get-YtDlpRunner {
    # 1. Prefer Python's installed module (100% immune to Bitdefender / Smart App Control false positives)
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

    # 2. Standalone binary fallback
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

function Get-MediaPlatform {
    param([string]$RawUrl)
    if ([string]::IsNullOrWhiteSpace($RawUrl)) { return $null }
    $clean = $RawUrl.Trim().Trim('"').Trim("'").Trim('<').Trim('>')
    if ($clean -match '(?:youtube\.com|youtu\.be)') { return "YouTube" }
    if ($clean -match '(?:x\.com|twitter\.com)') { return "X (Twitter)" }
    if ($clean -match '(?:facebook\.com|fb\.watch|fb\.gg|fb\.com)') { return "Facebook" }
    if ($clean -match '(?:instagram\.com)') { return "Instagram" }
    if ($clean -match '(?:tiktok\.com)') { return "TikTok" }
    if ($clean -match '(?:reddit\.com|redd\.it)') { return "Reddit" }
    if ($clean -match '^https?:\/\/.+') { return "Web Media" }
    return $null
}

function Get-MediaId {
    param([string]$RawUrl)
    if ([string]::IsNullOrWhiteSpace($RawUrl)) { return $null }
    $clean = $RawUrl.Trim().Trim('"').Trim("'").Trim('<').Trim('>')

    # 1. YouTube
    if ($clean -match '(?:https?:\/\/)?(?:www\.)?youtu\.be\/([a-zA-Z0-9_-]{11})') { return $Matches[1] }
    if ($clean -match '(?:https?:\/\/)?(?:www\.|m\.)?youtube\.com\/.*[?&]v=([a-zA-Z0-9_-]{11})') { return $Matches[1] }
    if ($clean -match '(?:https?:\/\/)?(?:www\.|m\.)?youtube\.com\/(?:shorts|embed|live|v)\/([a-zA-Z0-9_-]{11})') { return $Matches[1] }
    if ($clean -match '^[a-zA-Z0-9_-]{11}$') { return $clean }

    # 2. X / Twitter Status ID
    if ($clean -match '(?:x\.com|twitter\.com)\/(?:[^\/]+)\/status\/(\d+)') { return $Matches[1] }

    # 3. Facebook Video / Reel / Watch ID
    if ($clean -match '(?:watch\/?\?v=|videos\/|reel\/|posts\/)(\d+)') { return $Matches[1] }
    if ($clean -match 'fb\.watch\/([a-zA-Z0-9_-]+)') { return $Matches[1] }

    # 3b. Reddit Post / Share / Video ID
    if ($clean -match 'reddit\.com\/r\/[^\/]+\/comments\/([a-zA-Z0-9]+)') { return $Matches[1] }
    if ($clean -match 'reddit\.com\/r\/[^\/]+\/s\/([a-zA-Z0-9]+)') { return $Matches[1] }
    if ($clean -match '(?:v\.redd\.it|redd\.it)\/([a-zA-Z0-9]+)') { return $Matches[1] }

    # 4. Fallback identifier for general links
    if ($clean -match 'https?:\/\/(?:www\.)?([^\/\?#]+)(?:\/([^\?#]+))?') {
        $domain = $Matches[1]
        $path = $Matches[2]
        if ($path) {
            $parts = $path.Trim('/').Split('/')
            if ($parts.Count -gt 0 -and $parts[-1].Length -gt 0) {
                return $parts[-1].Substring(0, [Math]::Min(20, $parts[-1].Length))
            }
        }
        return $domain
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

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Universal Media &amp; Video Downloader v2.0 (YouTube, X, Facebook, Reddit &amp; More)"
        Height="870" Width="780"
        WindowStartupLocation="CenterScreen"
        Background="#181825"
        Foreground="#CDD6F4"
        FontFamily="Segoe UI"
        ResizeMode="CanResize">
    <Window.Resources>
        <Style TargetType="Button">
            <Setter Property="Background" Value="#313244"/>
            <Setter Property="Foreground" Value="#CDD6F4"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="14,7"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="BorderBrush" Value="#45475A"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#45475A"/>
                </Trigger>
                <Trigger Property="IsEnabled" Value="False">
                    <Setter Property="Opacity" Value="0.5"/>
                </Trigger>
            </Style.Triggers>
        </Style>
        <Style TargetType="TextBox">
            <Setter Property="Background" Value="#1E1E2E"/>
            <Setter Property="Foreground" Value="#CDD6F4"/>
            <Setter Property="BorderBrush" Value="#45475A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="8,6"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="CaretBrush" Value="#F38BA8"/>
        </Style>
        <Style TargetType="ComboBox">
            <Setter Property="Background" Value="#1E1E2E"/>
            <Setter Property="Foreground" Value="#11111B"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="8,5"/>
        </Style>
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#CDD6F4"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
    </Window.Resources>

    <Grid Margin="20">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/> <!-- 0: Header -->
            <RowDefinition Height="Auto"/> <!-- 1: Dependency Banner -->
            <RowDefinition Height="Auto"/> <!-- 2: URL Input -->
            <RowDefinition Height="Auto"/> <!-- 3: Video Preview Card -->
            <RowDefinition Height="Auto"/> <!-- 4: Options & Clip Trimming -->
            <RowDefinition Height="Auto"/> <!-- 5: Progress & Action Buttons -->
            <RowDefinition Height="*"/>    <!-- 6: Activity Log -->
        </Grid.RowDefinitions>

        <!-- 0: Header -->
        <Border Grid.Row="0" Margin="0,0,0,14" Padding="0,0,0,10" BorderBrush="#313244" BorderThickness="0,0,0,1">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Orientation="Vertical">
                    <StackPanel Orientation="Horizontal">
                        <TextBlock Text="[>]" Foreground="#FF3333" FontSize="20" FontWeight="Bold" Margin="0,0,10,0" VerticalAlignment="Center"/>
                        <TextBlock Text="Universal Media Downloader" FontSize="20" FontWeight="Bold" Foreground="#F5C2E7" VerticalAlignment="Center"/>
                    </StackPanel>
                    <TextBlock Text="High-quality video, audio &amp; transcripts from YouTube, X.com, Facebook, Instagram &amp; more" FontSize="11" Foreground="#A6ADC8" Margin="32,2,0,0"/>
                </StackPanel>
                <Button Name="btnTools" Grid.Column="1" Content="Install / Update Tools" Background="#45475A" Padding="12,6" FontSize="12" VerticalAlignment="Center"/>
            </Grid>
        </Border>

        <!-- 1: Dependency Status Banner -->
        <Border Name="bannerStatus" Grid.Row="1" Margin="0,0,0,14" Padding="12,10" Background="#313244" CornerRadius="6">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock Name="txtStatusNotice" Text="Checking for FFmpeg and yt-dlp..." Foreground="#F9E2AF" FontSize="12" VerticalAlignment="Center"/>
                <Button Name="btnQuickFix" Grid.Column="1" Content="Install Tools" Background="#F38BA8" Foreground="#11111B" FontSize="11" Padding="10,4" Visibility="Collapsed"/>
            </Grid>
        </Border>

        <!-- 2: URL Input -->
        <StackPanel Grid.Row="2" Margin="0,0,0,12">
            <TextBlock Text="Media URL or Share Link (YouTube, X.com, Facebook, etc.):" FontSize="13" FontWeight="SemiBold" Foreground="#BAC2DE" Margin="0,0,0,6"/>
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBox Name="txtUrl" Grid.Column="0" ToolTip="Paste YouTube, X.com (Twitter), Facebook video / reel, or other media link here"/>
                <Button Name="btnPaste" Grid.Column="1" Content="Paste" Margin="8,0,0,0"/>
                <Button Name="btnLoadPreview" Grid.Column="2" Content="Preview" Background="#45475A" Margin="6,0,0,0" ToolTip="Reload media preview and thumbnail"/>
                <Button Name="btnClear" Grid.Column="3" Content="Clear" Margin="6,0,0,0"/>
            </Grid>
        </StackPanel>

        <!-- 3: Video Preview Card -->
        <Border Name="cardPreview" Grid.Row="3" Margin="0,0,0,14" Background="#1E1E2E" BorderBrush="#313244" BorderThickness="1" CornerRadius="8" Padding="12" Visibility="Collapsed">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="170"/>
                    <ColumnDefinition Width="16"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <!-- Thumbnail -->
                <Border Grid.Column="0" CornerRadius="6" Background="#11111B" Height="100" ClipToBounds="True" BorderBrush="#313244" BorderThickness="1">
                    <Grid>
                        <TextBlock Name="lblThumbPlaceholder" Text="Loading preview..." FontSize="11" Foreground="#6C7086" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        <Image Name="imgThumbnail" Stretch="UniformToFill" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Grid>
                </Border>

                <!-- Metadata -->
                <StackPanel Grid.Column="2" VerticalAlignment="Center">
                    <TextBlock Name="txtPreviewTitle" Text="Fetching media details..." FontSize="14" FontWeight="Bold" Foreground="#CDD6F4" TextWrapping="Wrap" MaxHeight="44" Margin="0,0,0,6"/>
                    <StackPanel Orientation="Horizontal" Margin="0,0,0,6">
                        <TextBlock Text="Creator / Source: " FontSize="12" Foreground="#6C7086"/>
                        <TextBlock Name="txtPreviewAuthor" Text="-" FontSize="12" FontWeight="SemiBold" Foreground="#89B4FA"/>
                    </StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Border Name="badgePlatform" Background="#FF3333" CornerRadius="4" Padding="6,2" Margin="0,0,6,0">
                            <TextBlock Name="txtPlatformText" Text="YouTube" FontSize="11" FontWeight="Bold" Foreground="#FFFFFF"/>
                        </Border>
                        <Border Background="#313244" CornerRadius="4" Padding="6,2" Margin="0,0,6,0">
                            <TextBlock Name="txtPreviewId" Text="ID: -" FontSize="11" Foreground="#A6ADC8" FontFamily="Consolas"/>
                        </Border>
                        <Border Name="badgeStatus" Background="#182b23" CornerRadius="4" Padding="6,2">
                            <TextBlock Name="txtBadgeText" Text="Preview Ready" FontSize="11" Foreground="#A6E3A1"/>
                        </Border>
                    </StackPanel>
                </StackPanel>
            </Grid>
        </Border>

        <!-- 4: Options & Clip Trimming Panel -->
        <Border Grid.Row="4" Margin="0,0,0,14" Background="#1E1E2E" BorderBrush="#313244" BorderThickness="1" CornerRadius="8" Padding="12">
            <StackPanel>
                <!-- Row A: Format & Destination -->
                <Grid Margin="0,0,0,12">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1.5*"/>
                        <ColumnDefinition Width="14"/>
                        <ColumnDefinition Width="1.8*"/>
                    </Grid.ColumnDefinitions>

                    <!-- Quality / Mode Selector -->
                    <StackPanel Grid.Column="0">
                        <TextBlock Text="Download Type &amp; Quality:" FontSize="13" FontWeight="SemiBold" Foreground="#BAC2DE" Margin="0,0,0,6"/>
                        <ComboBox Name="cmbQuality" Height="34">
                            <ComboBoxItem Content="Best Available (Universal H.264 MP4 - X Compatible)" IsSelected="True" Tag="best-video"/>
                            <ComboBoxItem Content="1080p FHD (Universal H.264 MP4)" Tag="1080p"/>
                            <ComboBoxItem Content="720p HD (Universal H.264 MP4)" Tag="720p"/>
                            <ComboBoxItem Content="Audio Only (MP3 320k via FFmpeg)" Tag="audio-mp3"/>
                            <ComboBoxItem Content="Transcript Only (Clean Plain Text .txt)" Tag="transcript-txt"/>
                            <ComboBoxItem Content="Transcript / Subtitles (.srt with timestamps)" Tag="transcript-srt"/>
                        </ComboBox>
                    </StackPanel>

                    <!-- Save To Folder -->
                    <StackPanel Grid.Column="2">
                        <TextBlock Text="Save To Folder:" FontSize="13" FontWeight="SemiBold" Foreground="#BAC2DE" Margin="0,0,0,6"/>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBox Name="txtOutputDir" Grid.Column="0"/>
                            <Button Name="btnBrowse" Grid.Column="1" Content="Browse..." Margin="6,0,0,0"/>
                            <Button Name="btnOpenDir" Grid.Column="2" Content="Open" Margin="6,0,0,0" ToolTip="Open Output Folder in Windows Explorer"/>
                        </Grid>
                    </StackPanel>
                </Grid>

                <Separator Background="#313244" Margin="0,0,0,10"/>

                <!-- Row A2: Cookies / Sign-In (for Reddit & Private Posts) -->
                <Grid Margin="0,0,0,10">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <Grid Grid.Row="0">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBlock Grid.Column="0" Text="Cookies / Sign-In (Reddit &amp; Private):" FontSize="12" FontWeight="SemiBold" Foreground="#BAC2DE" VerticalAlignment="Center" Margin="0,0,12,0"/>
                        <ComboBox Name="cmbCookies" Grid.Column="1" Height="32">
                            <ComboBoxItem Content="None (Public links only)" IsSelected="True" Tag="none"/>
                            <ComboBoxItem Content="Firefox (works while open)" Tag="browser:firefox"/>
                            <ComboBoxItem Content="Custom cookies.txt file..." Tag="file"/>
                        </ComboBox>
                        <Button Name="btnRedditLogin" Grid.Column="2" Content="Sign in to Reddit" Background="#FF4500" Foreground="#FFFFFF" Margin="8,0,0,0" Padding="12,5" ToolTip="Opens a clean Reddit sign-in window and saves cookies automatically (no browser extension needed)"/>
                    </Grid>
                    <Grid Name="pnlCookiesFile" Grid.Row="1" Margin="0,8,0,0" Visibility="Collapsed">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBlock Grid.Column="0" Text="cookies.txt:" FontSize="12" Foreground="#BAC2DE" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <TextBox Name="txtCookiesFile" Grid.Column="1"/>
                        <Button Name="btnBrowseCookies" Grid.Column="2" Content="Browse..." Margin="6,0,0,0"/>
                    </Grid>
                </Grid>

                <Separator Background="#313244" Margin="0,0,0,10"/>

                <!-- Row B: Time Range Clipping (Seconds / Minutes) -->
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <StackPanel Grid.Row="0" Orientation="Horizontal" VerticalAlignment="Center">
                        <CheckBox Name="chkEnableClip" Content="Clip Specific Section (Download only selected seconds / minutes)" FontWeight="SemiBold" Foreground="#F9E2AF" VerticalAlignment="Center"/>
                    </StackPanel>

                    <Grid Name="pnlClipInputs" Grid.Row="1" Margin="0,8,0,0" IsEnabled="False" Opacity="0.5">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="110"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="110"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>

                        <TextBlock Grid.Column="0" Text="Start:" FontSize="12" Foreground="#BAC2DE" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <TextBox Name="txtClipStart" Grid.Column="1" Text="00:00" ToolTip="e.g. 15 (seconds), 01:30 (mm:ss), or 00:01:30"/>

                        <TextBlock Grid.Column="2" Text="End:" FontSize="12" Foreground="#BAC2DE" VerticalAlignment="Center" Margin="14,0,8,0"/>
                        <TextBox Name="txtClipEnd" Grid.Column="3" Text="" ToolTip="e.g. 90 (seconds), 02:45 (mm:ss), or leave empty to download until end"/>

                        <TextBlock Grid.Column="4" Text="Supports mm:ss, hh:mm:ss, or seconds. FFmpeg cuts directly during download without downloading the full video." FontSize="11" Foreground="#6C7086" TextWrapping="Wrap" VerticalAlignment="Center" Margin="12,0,0,0"/>
                    </Grid>
                </Grid>
            </StackPanel>
        </Border>

        <!-- 5: Progress and Actions -->
        <Border Grid.Row="5" Margin="0,0,0,14" Padding="14" Background="#1E1E2E" CornerRadius="8" BorderBrush="#313244" BorderThickness="1">
            <StackPanel>
                <Grid Margin="0,0,0,8">
                    <TextBlock Name="lblCurrentStatus" Text="Ready to download." FontSize="12" Foreground="#89B4FA" FontWeight="SemiBold"/>
                    <TextBlock Name="lblPercentage" HorizontalAlignment="Right" Text="0%" FontSize="12" Foreground="#A6ADC8"/>
                </Grid>
                <ProgressBar Name="pbDownload" Height="10" Minimum="0" Maximum="100" Value="0" Background="#313244" Foreground="#A6E3A1" BorderThickness="0" Margin="0,0,0,12"/>

                <Grid>
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <Button Name="btnDownload" Grid.Column="0" Content="Start Download" Background="#A6E3A1" Foreground="#11111B" FontSize="14" FontWeight="Bold" Height="38"/>
                    <Button Name="btnCancel" Grid.Column="1" Content="Cancel" Background="#F38BA8" Foreground="#11111B" FontSize="13" Height="38" Margin="8,0,0,0" Visibility="Collapsed"/>
                </Grid>
            </StackPanel>
        </Border>

        <!-- 6: Console / Activity Log -->
        <Grid Grid.Row="6">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>
            <Grid Grid.Row="0" Margin="0,0,0,6">
                <TextBlock Text="Activity &amp; FFmpeg Log:" FontSize="12" Foreground="#A6ADC8" FontWeight="SemiBold"/>
                <Button Name="btnClearLog" Content="Clear Log" HorizontalAlignment="Right" Padding="8,2" FontSize="11" Background="Transparent" BorderThickness="0" Foreground="#6C7086"/>
            </Grid>
            <TextBox Name="txtLog" Grid.Row="1" Background="#11111B" Foreground="#A6ADC8" FontFamily="Consolas, Cascadia Code, Courier New" FontSize="11" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" IsReadOnly="True" BorderBrush="#313244"/>
        </Grid>
    </Grid>
</Window>
'@

# Parse XAML
$reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]$xaml)
$window = [System.Windows.Markup.XamlReader]::Load($reader)

# Map UI Controls
$btnTools              = $window.FindName("btnTools")
$bannerStatus          = $window.FindName("bannerStatus")
$txtStatusNotice       = $window.FindName("txtStatusNotice")
$btnQuickFix           = $window.FindName("btnQuickFix")
$txtUrl                = $window.FindName("txtUrl")
$btnPaste              = $window.FindName("btnPaste")
$btnLoadPreview        = $window.FindName("btnLoadPreview")
$btnClear              = $window.FindName("btnClear")
$cardPreview           = $window.FindName("cardPreview")
$lblThumbPlaceholder  = $window.FindName("lblThumbPlaceholder")
$imgThumbnail          = $window.FindName("imgThumbnail")
$txtPreviewTitle       = $window.FindName("txtPreviewTitle")
$txtPreviewAuthor      = $window.FindName("txtPreviewAuthor")
$badgePlatform         = $window.FindName("badgePlatform")
$txtPlatformText       = $window.FindName("txtPlatformText")
$txtPreviewId          = $window.FindName("txtPreviewId")
$badgeStatus           = $window.FindName("badgeStatus")
$txtBadgeText          = $window.FindName("txtBadgeText")
$cmbQuality            = $window.FindName("cmbQuality")
$txtOutputDir          = $window.FindName("txtOutputDir")
$btnBrowse             = $window.FindName("btnBrowse")
$btnOpenDir            = $window.FindName("btnOpenDir")
$cmbCookies            = $window.FindName("cmbCookies")
$btnRedditLogin        = $window.FindName("btnRedditLogin")
$pnlCookiesFile        = $window.FindName("pnlCookiesFile")
$txtCookiesFile        = $window.FindName("txtCookiesFile")
$btnBrowseCookies      = $window.FindName("btnBrowseCookies")
$chkEnableClip         = $window.FindName("chkEnableClip")
$pnlClipInputs         = $window.FindName("pnlClipInputs")
$txtClipStart          = $window.FindName("txtClipStart")
$txtClipEnd            = $window.FindName("txtClipEnd")
$lblCurrentStatus      = $window.FindName("lblCurrentStatus")
$lblPercentage         = $window.FindName("lblPercentage")
$pbDownload            = $window.FindName("pbDownload")
$btnDownload           = $window.FindName("btnDownload")
$btnCancel             = $window.FindName("btnCancel")
$txtLog                = $window.FindName("txtLog")
$btnClearLog           = $window.FindName("btnClearLog")

# Enable / Disable Clip inputs
$chkEnableClip.Add_Checked({
    $pnlClipInputs.IsEnabled = $true
    $pnlClipInputs.Opacity = 1.0
})
$chkEnableClip.Add_Unchecked({
    $pnlClipInputs.IsEnabled = $false
    $pnlClipInputs.Opacity = 0.5
})

# Default Output Directory
$defaultDownloads = [System.IO.Path]::Combine([System.Environment]::GetFolderPath('UserProfile'), "Downloads")
if (Test-Path $defaultDownloads) {
    $txtOutputDir.Text = $defaultDownloads
} else {
    $txtOutputDir.Text = [System.Environment]::GetFolderPath('MyVideos')
}

# Settings Persistence & Cookie Helper
$script:settingsPath = Join-Path $ScriptDir "settings.json"
$script:isInitializingSettings = $true

function Save-Settings {
    if ($script:isInitializingSettings) { return }
    try {
        $modeTag = if ($cmbCookies.SelectedItem) { $cmbCookies.SelectedItem.Tag } else { "none" }
        $obj = [PSCustomObject]@{
            CookiesMode = $modeTag
            CookiesFile = $txtCookiesFile.Text
        }
        $obj | ConvertTo-Json | Set-Content -Path $script:settingsPath -Encoding UTF8
    } catch {}
}

function Load-Settings {
    if (Test-Path $script:settingsPath) {
        try {
            $data = Get-Content -Path $script:settingsPath -Raw | ConvertFrom-Json
            if ($data.CookiesFile) {
                $txtCookiesFile.Text = $data.CookiesFile
            }
            if ($data.CookiesMode) {
                $matched = $false
                foreach ($item in $cmbCookies.Items) {
                    if ($item.Tag -eq $data.CookiesMode) {
                        $cmbCookies.SelectedItem = $item
                        $matched = $true
                        break
                    }
                }
                if (-not $matched) {
                    $cmbCookies.SelectedIndex = 0
                }
            }
        } catch {}
    }
    $selTag = if ($cmbCookies.SelectedItem) { $cmbCookies.SelectedItem.Tag } else { "none" }
    $pnlCookiesFile.Visibility = if ($selTag -eq "file") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $script:isInitializingSettings = $false
    Save-Settings
}

function Get-CookieArgs {
    param(
        [bool]$ForCmdLine = $false,
        [string]$TargetUrl = ""
    )
    $selTag = if ($cmbCookies.SelectedItem) { [string]$cmbCookies.SelectedItem.Tag } else { "none" }
    if ($selTag.StartsWith("browser:")) {
        $browser = $selTag.Substring(8)
        return @("--cookies-from-browser", $browser)
    }
    elseif ($selTag -eq "file") {
        $cPath = $txtCookiesFile.Text.Trim()
        if ($cPath -and (Test-Path $cPath)) {
            if ([System.IO.Path]::GetFileName($cPath) -ieq "reddit_cookies.txt" -and $TargetUrl -and ($TargetUrl -notmatch '(?:reddit\.com|redd\.it)')) {
                return @()
            }
            if ($ForCmdLine) {
                return @("--cookies", "`"$cPath`"")
            } else {
                return @("--cookies", $cPath)
            }
        }
    }
    return @()
}

$cmbCookies.Add_SelectionChanged({
    $selTag = if ($cmbCookies.SelectedItem) { $cmbCookies.SelectedItem.Tag } else { "none" }
    $pnlCookiesFile.Visibility = if ($selTag -eq "file") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    Save-Settings
})

$txtCookiesFile.Add_TextChanged({ Save-Settings })

$btnBrowseCookies.Add_Click({
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Title = "Select Netscape cookies.txt File"
    $ofd.Filter = "Cookies files (*.txt)|*.txt|All files (*.*)|*.*"
    if ($ofd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtCookiesFile.Text = $ofd.FileName
        Save-Settings
    }
})

$script:redditLoginProc = $null
$script:redditLoginTimer = $null

$btnRedditLogin.Add_Click({
    $py = Get-Command "python" -ErrorAction SilentlyContinue
    $loginScript = Join-Path $ScriptDir "reddit_login.py"
    if (-not $py -or -not (Test-Path $loginScript)) {
        [System.Windows.MessageBox]::Show("Python or reddit_login.py was not found.", "Error", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error)
        return
    }

    $cookieFile = Join-Path $ScriptDir "reddit_cookies.txt"
    $btnRedditLogin.IsEnabled = $false
    Append-Log "Opening Reddit sign-in window... Log in and your session will save automatically."

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $py.Source
    $psi.Arguments = "`"$loginScript`" `"$cookieFile`""
    $psi.CreateNoWindow = $true
    $psi.UseShellExecute = $false

    try {
        $script:redditLoginProc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        $btnRedditLogin.IsEnabled = $true
        Append-Log "Failed to launch Reddit sign-in window: $($_.Exception.Message)"
        return
    }

    $script:redditLoginTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:redditLoginTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:redditLoginTimer.Add_Tick({
        if ($script:redditLoginProc -and $script:redditLoginProc.HasExited) {
            $script:redditLoginTimer.Stop()
            $exitCode = $script:redditLoginProc.ExitCode
            $script:redditLoginProc = $null
            $btnRedditLogin.IsEnabled = $true

            $cookieFile = Join-Path $ScriptDir "reddit_cookies.txt"
            if ($exitCode -eq 0 -and (Test-Path $cookieFile)) {
                $txtCookiesFile.Text = $cookieFile
                foreach ($item in $cmbCookies.Items) {
                    if ($item.Tag -eq "file") {
                        $cmbCookies.SelectedItem = $item
                        break
                    }
                }
                Save-Settings
                Append-Log "Reddit sign-in saved! You can now download Reddit videos directly."
                if ($txtUrl.Text -match "reddit\.com|redd\.it") {
                    Update-Preview -Force $true
                }
            } else {
                Append-Log "Reddit sign-in was canceled or did not complete."
            }
        }
    })
    $script:redditLoginTimer.Start()
})

Load-Settings

function Append-Log {
    param([string]$message)
    $timestamp = (Get-Date).ToString("HH:mm:ss")
    $txtLog.Dispatcher.Invoke([Action]{
        $txtLog.AppendText("[$timestamp] $message`r`n")
        $txtLog.ScrollToEnd()
    })
}

function Check-Dependencies {
    $ffmpegPath = Find-Binary "ffmpeg"
    $runner     = Get-YtDlpRunner

    $missing = @()
    if (-not $runner)     { $missing += "yt-dlp" }
    if (-not $ffmpegPath) { $missing += "ffmpeg" }

    if ($missing.Count -eq 0) {
        $bannerStatus.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#182b23")
        $txtStatusNotice.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#A6E3A1")
        $txtStatusNotice.Text = "[OK] Tools ready: $($runner.Display) | FFmpeg ($ffmpegPath)"
        $btnQuickFix.Visibility = [System.Windows.Visibility]::Collapsed
        return $true
    } else {
        $bannerStatus.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#3d222a")
        $txtStatusNotice.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#F38BA8")
        $txtStatusNotice.Text = "[!] Missing: $($missing -join ', '). Click 'Install Tools' to set them up."
        $btnQuickFix.Visibility = [System.Windows.Visibility]::Visible
        return $false
    }
}

function Install-Tools {
    $btnQuickFix.IsEnabled = $false
    $btnTools.IsEnabled = $false
    Append-Log "Installing yt-dlp via Python pip (Bitdefender-safe)..."

    $job = {
        param($BinDir)
        $py = Get-Command "python" -ErrorAction SilentlyContinue
        if ($py) {
            Write-Output "Installing yt-dlp module in Python..."
            & $py.Source -m pip install --upgrade yt-dlp
            Write-Output "yt-dlp installed in Python."
        }
    }

    $ps = [PowerShell]::Create().AddScript($job).AddArgument($BinDir)
    $async = $ps.BeginInvoke()

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(500)
    $timer.Add_Tick({
        if ($async.IsCompleted) {
            $timer.Stop()
            try {
                $results = $ps.EndInvoke($async)
                foreach ($line in $results) { Append-Log $line }
            } catch {
                Append-Log "Error during setup: $_"
            }
            $ps.Dispose()
            Check-Dependencies
            $btnQuickFix.IsEnabled = $true
            $btnTools.IsEnabled = $true
            Append-Log "Tool check completed."
        }
    })
    $timer.Start()
}

$btnTools.Add_Click({ Install-Tools })
$btnQuickFix.Add_Click({ Install-Tools })

# ----------------- UNIVERSAL PREVIEW ENGINE -----------------
$script:previewPs = $null
$script:previewTimer = $null
$script:lastPreviewUrl = ""

function Update-Preview {
    param([bool]$Force = $false)
    $url = $txtUrl.Text.Trim()
    $platform = Get-MediaPlatform $url
    $mediaId = Get-MediaId $url

    if (-not $platform -or [string]::IsNullOrWhiteSpace($url)) {
        $cardPreview.Visibility = [System.Windows.Visibility]::Collapsed
        $imgThumbnail.Source = $null
        $script:lastPreviewUrl = ""
        return
    }

    if (-not $Force -and ($url -eq $script:lastPreviewUrl)) {
        return
    }

    $script:lastPreviewUrl = $url
    $cardPreview.Visibility = [System.Windows.Visibility]::Visible
    $lblThumbPlaceholder.Text = "Loading preview..."
    $imgThumbnail.Source = $null
    $txtPreviewTitle.Text = "Fetching details from $platform..."
    $txtPreviewAuthor.Text = "Loading source..."
    $txtPreviewId.Text = if ($mediaId) { "ID: $mediaId" } else { "Link Ready" }

    # Set Platform Badge Style
    $txtPlatformText.Text = $platform
    switch ($platform) {
        "YouTube" {
            $badgePlatform.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#E50914")
            $txtPlatformText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FFFFFF")
        }
        "X (Twitter)" {
            $badgePlatform.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#1D9BF0")
            $txtPlatformText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FFFFFF")
        }
        "Facebook" {
            $badgePlatform.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#1877F2")
            $txtPlatformText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FFFFFF")
        }
        "Instagram" {
            $badgePlatform.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#E1306C")
            $txtPlatformText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FFFFFF")
        }
        "TikTok" {
            $badgePlatform.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#00F2FE")
            $txtPlatformText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#000000")
        }
        "Reddit" {
            $badgePlatform.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FF4500")
            $txtPlatformText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FFFFFF")
        }
        default {
            $badgePlatform.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#7289DA")
            $txtPlatformText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FFFFFF")
        }
    }

    $badgeStatus.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#313244")
    $txtBadgeText.Text = "Fetching info..."

    if ($script:previewTimer) { $script:previewTimer.Stop() }
    if ($script:previewPs) {
        try { $script:previewPs.Dispose() } catch {}
    }

    $py = Get-Command "python" -ErrorAction SilentlyContinue
    $pyExe = if ($py) { $py.Source } else { "" }
    $cookieArgs = Get-CookieArgs -ForCmdLine $false -TargetUrl $url

    $previewScript = {
        param($targetUrl, $platformType, $mId, $pythonPath, $cArgs)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64)")
        
        $title = "$platformType Media"
        $author = "$platformType"
        $thumbBytes = $null

        # 1. Fast Path for YouTube
        if ($platformType -eq "YouTube" -and $mId -match '^[a-zA-Z0-9_-]{11}$') {
            try {
                $oembedUrl = "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=$mId&format=json"
                $json = ConvertFrom-Json ($wc.DownloadString($oembedUrl))
                if ($json.title) { $title = $json.title }
                if ($json.author_name) { $author = $json.author_name }
            } catch {}

            $thumbUrls = @(
                "https://i.ytimg.com/vi/$mId/hqdefault.jpg",
                "https://i.ytimg.com/vi/$mId/mqdefault.jpg",
                "https://img.youtube.com/vi/$mId/0.jpg"
            )
            foreach ($tUrl in $thumbUrls) {
                try {
                    $thumbBytes = $wc.DownloadData($tUrl)
                    if ($thumbBytes -and $thumbBytes.Length -gt 500) { break }
                } catch {}
            }
        }
        # 2. Fast Path for X / Twitter
        elseif ($platformType -eq "X (Twitter)") {
            try {
                $twOembed = "https://publish.twitter.com/oembed?url=" + [System.Uri]::EscapeDataString($targetUrl)
                $json = ConvertFrom-Json ($wc.DownloadString($twOembed))
                if ($json.author_name) { $author = "@" + $json.author_name }
                if ($json.html) {
                    $rawText = [System.Text.RegularExpressions.Regex]::Replace($json.html, '<[^>]+>', ' ')
                    $rawText = [System.Text.RegularExpressions.Regex]::Replace($rawText, '\s+', ' ').Trim()
                    if ($rawText) { $title = $rawText }
                }
            } catch {}
        }

        # 3. Universal yt-dlp metadata query (Facebook, Instagram, Reddit, or missing thumbnails)
        if ((-not $thumbBytes -or $platformType -eq "Facebook" -or $platformType -eq "Reddit" -or $platformType -eq "Web Media") -and $pythonPath -and (Test-Path $pythonPath)) {
            try {
                $ytArgs = @("-m", "yt_dlp")
                if ($cArgs -and $cArgs.Count -gt 0) { $ytArgs += $cArgs }
                $ytArgs += @("--dump-single-json", "--no-playlist", "--skip-download", $targetUrl)
                $jsonOutput = & $pythonPath @ytArgs 2>$null
                if ($jsonOutput) {
                    $yMeta = ConvertFrom-Json $jsonOutput
                    if ($yMeta.title) { $title = $yMeta.title }
                    if ($yMeta.uploader) { $author = $yMeta.uploader }
                    elseif ($yMeta.channel) { $author = $yMeta.channel }
                    if ($yMeta.thumbnail) {
                        try {
                            $thumbBytes = $wc.DownloadData($yMeta.thumbnail)
                        } catch {}
                    }
                }
            } catch {}
        }

        return [PSCustomObject]@{
            Url        = $targetUrl
            Platform   = $platformType
            MediaId    = $mId
            Title      = $title
            Author     = $author
            ThumbBytes = $thumbBytes
        }
    }

    $script:previewPs = [PowerShell]::Create().AddScript($previewScript).AddArgument($url).AddArgument($platform).AddArgument($mediaId).AddArgument($pyExe).AddArgument($cookieArgs)
    $script:previewAsync = $script:previewPs.BeginInvoke()

    $script:previewTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:previewTimer.Interval = [TimeSpan]::FromMilliseconds(80)
    $script:previewTimer.Add_Tick({
        if ($script:previewAsync.IsCompleted) {
            $script:previewTimer.Stop()
            try {
                $meta = $script:previewPs.EndInvoke($script:previewAsync) | Select-Object -First 1
                if ($meta -and ($meta.Url -eq $script:lastPreviewUrl)) {
                    $txtPreviewTitle.Text = $meta.Title
                    $txtPreviewAuthor.Text = $meta.Author
                    $txtPreviewId.Text = if ($meta.MediaId) { "ID: " + $meta.MediaId } else { "Link Ready" }

                    if ($meta.ThumbBytes) {
                        try {
                            $ms = New-Object System.IO.MemoryStream(,$meta.ThumbBytes)
                            $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
                            $bmp.BeginInit()
                            $bmp.StreamSource = $ms
                            $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                            $bmp.EndInit()
                            $bmp.Freeze()
                            $imgThumbnail.Source = $bmp
                            $lblThumbPlaceholder.Text = ""
                        } catch {
                            $lblThumbPlaceholder.Text = "No thumbnail"
                        }
                    } else {
                        $lblThumbPlaceholder.Text = "No thumbnail"
                    }

                    $badgeStatus.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#182b23")
                    $txtBadgeText.Text = "Preview Ready"
                    Append-Log "Preview loaded: $($meta.Title) [$($meta.Platform)]"
                }
            } catch {
                Append-Log "Preview error: $_"
            }
            $script:previewPs.Dispose()
            $script:previewPs = $null
        }
    })
    $script:previewTimer.Start()
}

# Debounce typing
$debounceTimer = New-Object System.Windows.Threading.DispatcherTimer
$debounceTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$debounceTimer.Add_Tick({
    $debounceTimer.Stop()
    Update-Preview
})

$txtUrl.Add_TextChanged({
    $debounceTimer.Stop()
    $debounceTimer.Start()
})

$btnPaste.Add_Click({
    try {
        $clip = [System.Windows.Clipboard]::GetText()
        if ($clip) {
            $txtUrl.Text = $clip.Trim()
            Update-Preview -Force $true
        }
    } catch {
        Append-Log "Unable to access clipboard: $_"
    }
})

$btnLoadPreview.Add_Click({
    Update-Preview -Force $true
})

$btnClear.Add_Click({
    $txtUrl.Text = ""
    $cardPreview.Visibility = [System.Windows.Visibility]::Collapsed
    $imgThumbnail.Source = $null
    $script:lastPreviewUrl = ""
})

$btnClearLog.Add_Click({
    $txtLog.Text = ""
})

$btnBrowse.Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = "Select Destination Folder for Downloaded Media"
    $dialog.SelectedPath = $txtOutputDir.Text
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtOutputDir.Text = $dialog.SelectedPath
    }
})

$btnOpenDir.Add_Click({
    $folder = $txtOutputDir.Text
    if (Test-Path $folder) {
        [System.Diagnostics.Process]::Start("explorer.exe", $folder)
    } else {
        [System.Windows.MessageBox]::Show("Folder does not exist: $folder", "Notice", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
    }
})

# Process Tracking
$script:activeDownloadProc = $null
$script:activeTempLog = $null
$script:pollTimer = $null
$script:logReadPos = 0

$btnCancel.Add_Click({
    Append-Log "Canceling download process..."
    if ($script:pollTimer) { $script:pollTimer.Stop() }
    if ($script:activeDownloadProc -and -not $script:activeDownloadProc.HasExited) {
        try {
            & taskkill /f /t /pid $script:activeDownloadProc.Id 2>$null
        } catch {}
    }
    if ($script:activeTempLog -and (Test-Path $script:activeTempLog)) {
        try { Remove-Item $script:activeTempLog -Force } catch {}
    }
    $script:activeDownloadProc = $null
    $btnDownload.IsEnabled = $true
    $btnCancel.Visibility = [System.Windows.Visibility]::Collapsed
    $lblCurrentStatus.Text = "Task canceled."
    Append-Log "Task canceled by user."
})

$btnDownload.Add_Click({
    $url = $txtUrl.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($url)) {
        [System.Windows.MessageBox]::Show("Please enter or paste a media URL (YouTube, X.com, Facebook, etc.).", "Missing URL", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
        return
    }

    $runner     = Get-YtDlpRunner
    $ffmpegPath = Find-Binary "ffmpeg"

    if (-not $runner) {
        $res = [System.Windows.MessageBox]::Show("yt-dlp is not found.`n`nWould you like to install it now via Python?", "Tools Required", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
        if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
            Install-Tools
        }
        return
    }

    $outputFolder = $txtOutputDir.Text.Trim()
    if (-not (Test-Path $outputFolder)) {
        New-Item -ItemType Directory -Path $outputFolder -Force | Out-Null
    }

    $selectedQuality = $cmbQuality.SelectedItem.Tag
    $isTranscriptMode = ($selectedQuality -eq "transcript-txt" -or $selectedQuality -eq "transcript-srt")

    if (-not $isTranscriptMode -and -not $ffmpegPath) {
        $res = [System.Windows.MessageBox]::Show("FFmpeg is required for video and audio muxing.`n`nWould you like to install tools now?", "FFmpeg Required", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
        if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
            Install-Tools
        }
        return
    }

    # Build Arguments
    $outputTemplate = Join-Path $outputFolder "%(title).80s [%(id)s].%(ext)s"
    $argParts = @()

    if ($runner.Type -eq "python") {
        $argParts += "-u"
        $argParts += "-m"
        $argParts += "yt_dlp"
    }

    # Solve latest YouTube player challenges
    $argParts += "--remote-components"
    $argParts += "ejs:github"

    # Enforce safe Windows filename lengths and characters (vital for Facebook/X/Instagram descriptions)
    $argParts += "--windows-filenames"
    $argParts += "--trim-filenames"
    $argParts += "80"

    $argParts += "--no-playlist"
    $argParts += "--force-overwrites"
    $argParts += "-o"
    $argParts += "`"$outputTemplate`""
    $argParts += "--newline"

    if ($ffmpegPath) {
        $argParts += "--ffmpeg-location"
        $argParts += "`"$ffmpegPath`""
    }

    $dlCookieArgs = Get-CookieArgs -ForCmdLine $true -TargetUrl $url
    if ($dlCookieArgs.Count -gt 0) {
        $argParts += $dlCookieArgs
    }

    # Time range clipping (if not in transcript mode)
    if (-not $isTranscriptMode -and ($chkEnableClip.IsChecked -eq $true)) {
        $start = $txtClipStart.Text.Trim()
        $end = $txtClipEnd.Text.Trim()

        $s = if ($start) { $start } else { "0" }
        $e = if ($end) { $end } else { "inf" }
        $section = "*$s-$e"

        $argParts += "--download-sections"
        $argParts += "`"$section`""
        $argParts += "--force-keyframes-at-cuts"
        Append-Log "Clipping enabled: from '$s' to '$e' (FFmpeg precision seek)"
    }

    # Mode logic
    switch ($selectedQuality) {
        "transcript-txt" {
            $argParts += "--skip-download"
            $argParts += "--write-auto-sub"
            $argParts += "--write-sub"
            $argParts += "--sub-lang"
            $argParts += "en.*,en"
            $argParts += "--sub-format"
            $argParts += "vtt/srt/best"
        }
        "transcript-srt" {
            $argParts += "--skip-download"
            $argParts += "--write-auto-sub"
            $argParts += "--write-sub"
            $argParts += "--sub-lang"
            $argParts += "en.*,en"
            $argParts += "--sub-format"
            $argParts += "srt/vtt/best"
        }
        "best-video" {
            # Prefer H.264 (AVC) + AAC for universal compatibility with X (Twitter), Facebook, Discord, etc.
            $argParts += "-f"
            $argParts += "`"bestvideo[vcodec^=avc1][ext=mp4]+bestaudio[ext=m4a]/bestvideo[ext=mp4]+bestaudio[ext=m4a]/bestvideo+bestaudio/best`""
            $argParts += "--merge-output-format"
            $argParts += "mp4"
            $argParts += "--postprocessor-args"
            $argParts += "`"Merger:-c:v libx264 -preset veryfast -crf 20 -c:a aac -b:a 192k -pix_fmt yuv420p -movflags +faststart`""
        }
        "1080p" {
            $argParts += "-f"
            $argParts += "`"bestvideo[height<=1080][vcodec^=avc1][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<=1080]+bestaudio/best[height<=1080]`""
            $argParts += "--merge-output-format"
            $argParts += "mp4"
            $argParts += "--postprocessor-args"
            $argParts += "`"Merger:-c:v libx264 -preset veryfast -crf 20 -c:a aac -b:a 192k -pix_fmt yuv420p -movflags +faststart`""
        }
        "720p" {
            $argParts += "-f"
            $argParts += "`"bestvideo[height<=720][vcodec^=avc1][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<=720]+bestaudio/best[height<=720]`""
            $argParts += "--merge-output-format"
            $argParts += "mp4"
            $argParts += "--postprocessor-args"
            $argParts += "`"Merger:-c:v libx264 -preset veryfast -crf 20 -c:a aac -b:a 192k -pix_fmt yuv420p -movflags +faststart`""
        }
        "audio-mp3" {
            $argParts += "-x"
            $argParts += "--audio-format"
            $argParts += "mp3"
            $argParts += "--audio-quality"
            $argParts += "320K"
        }
    }

    $argParts += "`"$url`""
    $fullArguments = ($argParts -join " ")

    # UI updates
    $btnDownload.IsEnabled = $false
    $btnCancel.Visibility = [System.Windows.Visibility]::Visible
    $pbDownload.Value = 0
    $lblPercentage.Text = "0%"
    $lblCurrentStatus.Text = "Starting task..."
    Append-Log "--------------------------------------------------"
    Append-Log "Starting download using $($runner.Display)..."
    Append-Log "URL: $url"
    Append-Log "Selected mode: $selectedQuality"
    Append-Log "Output folder: $outputFolder"

    $tempLog = [System.IO.Path]::GetTempFileName()
    $script:activeTempLog = $tempLog
    $script:logReadPos = 0

    $cmdLine = "/c `"`"$($runner.Exe)`" $fullArguments > `"$tempLog`" 2>&1`""

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "cmd.exe"
    $psi.Arguments = $cmdLine
    $psi.CreateNoWindow = $true
    $psi.UseShellExecute = $false

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $script:activeDownloadProc = $proc
    } catch {
        Append-Log "ERROR starting process: $($_.Exception.Message)"
        $btnDownload.IsEnabled = $true
        $btnCancel.Visibility = [System.Windows.Visibility]::Collapsed
        $lblCurrentStatus.Text = "Failed to start"
        return
    }

    $script:pollTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:pollTimer.Interval = [TimeSpan]::FromMilliseconds(80)
    $script:pollTimer.Add_Tick({
        if (Test-Path $script:activeTempLog) {
            try {
                $fs = [System.IO.File]::Open($script:activeTempLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                if ($fs.Length -gt $script:logReadPos) {
                    $fs.Seek($script:logReadPos, [System.IO.SeekOrigin]::Begin) | Out-Null
                    $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                    $chunk = $sr.ReadToEnd()
                    $script:logReadPos = $fs.Position
                    $sr.Close()
                    $fs.Close()

                    if ($chunk) {
                        foreach ($line in ($chunk -split "`r?`n")) {
                            if ([string]::IsNullOrWhiteSpace($line)) { continue }

                            Append-Log $line

                            if ($line -match '\[download\]\s+(\d{1,3}(?:\.\d+)?)%') {
                                $pct = [double]$Matches[1]
                                $pbDownload.Value = $pct
                                $lblPercentage.Text = "$([math]::Round($pct, 1))%"
                                $lblCurrentStatus.Text = "Downloading: $($Matches[0])"
                            }
                            elseif ($line -match 'has already been downloaded') {
                                $pbDownload.Value = 100
                                $lblPercentage.Text = "100%"
                                $lblCurrentStatus.Text = "File already downloaded."
                            }
                            elseif ($line -match '100% of') {
                                $pbDownload.Value = 100
                                $lblPercentage.Text = "100%"
                                $lblCurrentStatus.Text = "Download complete. Processing..."
                            }
                            elseif ($line -match '\[info\] Writing video subtitles') {
                                $lblCurrentStatus.Text = "Saving transcript / subtitles..."
                            }
                            elseif ($line -match '\[Merger\]|\[ffmpeg\]|\[ExtractAudio\]|\[VideoConvertor\]') {
                                $lblCurrentStatus.Text = "FFmpeg is muxing / encoding..."
                            }
                            elseif ($line -match '\[info\]') {
                                $lblCurrentStatus.Text = "Retrieving media info..."
                            }
                        }
                    }
                } else {
                    $fs.Close()
                }
            } catch {}
        }

        if ($script:activeDownloadProc -and $script:activeDownloadProc.HasExited) {
            $script:pollTimer.Stop()
            $code = $script:activeDownloadProc.ExitCode

            $btnDownload.IsEnabled = $true
            $btnCancel.Visibility = [System.Windows.Visibility]::Collapsed

            if ($code -eq 0) {
                if ($selectedQuality -eq "transcript-txt") {
                    $subFiles = Get-ChildItem -LiteralPath $outputFolder | Where-Object { $_.Extension -match '\.(vtt|srt)$' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                    if ($subFiles -and ((Get-Date) - $subFiles.LastWriteTime).TotalMinutes -lt 2) {
                        $txtTarget = $subFiles.FullName -replace '\.(?:[a-z]{2}(?:-[a-zA-Z0-9]+)?)?\.(?:vtt|srt)$', '.txt'
                        if ($txtTarget -eq $subFiles.FullName) {
                            $txtTarget = [System.IO.Path]::ChangeExtension($subFiles.FullName, ".txt")
                        }
                        Convert-VttToTxt -VttPath $subFiles.FullName -TxtPath $txtTarget -DeleteOriginal $true
                        Append-Log "Converted clean plain-text transcript: $txtTarget"
                    } else {
                        Append-Log "Notice: No subtitle tracks found for this video."
                    }
                } elseif ($selectedQuality -match 'best-video|1080p|720p') {
                    # Verify output file is universally compatible H.264/AAC for X/Twitter
                    $recentMp4 = Get-ChildItem -LiteralPath $outputFolder | Where-Object { $_.Extension -eq '.mp4' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                    if ($recentMp4 -and ((Get-Date) - $recentMp4.LastWriteTime).TotalMinutes -lt 2 -and $ffmpegPath) {
                        try {
                            $probeInfo = & $ffmpegPath -i $recentMp4.FullName 2>&1 | Out-String
                            if ($probeInfo -match 'Video:\s*([a-zA-Z0-9_-]+)' -and $Matches[1] -ne 'h264') {
                                Append-Log "Detected non-H.264 stream ($($Matches[1])). Transcoding to X-compatible H.264/AAC..."
                                $lblCurrentStatus.Text = "Transcoding for 100% X/Twitter compatibility..."
                                $tempFixed = [System.IO.Path]::Combine($outputFolder, [System.IO.Path]::GetFileNameWithoutExtension($recentMp4.FullName) + ".xcompatible.mp4")
                                & $ffmpegPath -y -i $recentMp4.FullName -c:v libx264 -preset veryfast -crf 20 -c:a aac -b:a 192k -pix_fmt yuv420p -movflags +faststart $tempFixed 2>&1 | Out-Null
                                if (Test-Path $tempFixed) {
                                    Move-Item $tempFixed $recentMp4.FullName -Force
                                    Append-Log "Universal H.264 transcoding complete."
                                }
                            }
                        } catch {}
                    }
                }

                $pbDownload.Value = 100
                $lblPercentage.Text = "100%"
                $lblCurrentStatus.Text = "Complete! Task finished."
                Append-Log "SUCCESS: Operation completed. Output saved in $outputFolder"
                [System.Media.SystemSounds]::Asterisk.Play()
            } else {
                $lblCurrentStatus.Text = "Process ended with code $code"
                Append-Log "Process terminated with exit code $code."
            }

            if ($script:activeTempLog -and (Test-Path $script:activeTempLog)) {
                try { Remove-Item $script:activeTempLog -Force } catch {}
            }
            $script:activeDownloadProc = $null
        }
    })
    $script:pollTimer.Start()
})

# Initial dependency check on startup
[void](Check-Dependencies)

# Auto-Paste & Preview from Clipboard if it looks like a media link
try {
    $clip = [System.Windows.Clipboard]::GetText()
    if ($clip -and ($clip -match "youtube\.com|youtu\.be|x\.com|twitter\.com|facebook\.com|fb\.watch|fb\.gg|instagram\.com|tiktok\.com|reddit\.com|redd\.it")) {
        $txtUrl.Text = $clip.Trim()
        Update-Preview -Force $true
    }
} catch {}

# Display Window
Append-Log "Universal Media Downloader v2.0 loaded. Ready for YouTube, X.com, Facebook, and more."
$window.ShowDialog() | Out-Null
