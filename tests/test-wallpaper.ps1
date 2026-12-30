# Run in a fresh PowerShell process. This replaces only the Windows API boundary;
# image validation, rendering, installation, and read-back checks run unchanged.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ('DeliberatePractice.DesktopWallpaper' -as [type]) {
    throw 'Run this test in a fresh PowerShell process.'
}
# Exercise the real discovery code in its own process before mocking installation.
& powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'test-monitor-discovery.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Monitor discovery regression tests failed.' }
Add-Type @'
using System;
using System.Collections.Generic;
namespace DeliberatePractice {
    public sealed class Monitor {
        public uint Index;
        public string Id, DeviceId, Current;
        public int Left, Top, Width, Height;
        public bool Connected;
    }
    public static class DesktopWallpaper {
        public static Monitor[] Screens;
        public static List<string> Calls = new List<string>();
        public static bool IgnoreSet;
        public static int Position = 4;
        public static Monitor[] GetMonitors() { return Screens; }
        public static void Set(string id, string path) {
            Calls.Add(id);
            var monitor = Array.Find(Screens, m => m.Id == id && m.Connected);
            if (id == null || (id.Length > 0 && String.IsNullOrWhiteSpace(id)) || monitor == null)
                throw new Exception("Only connected, explicitly identified monitors may be changed.");
            if (!IgnoreSet) monitor.Current = path;
        }
        public static void Fit() { Position = 3; }
        public static int GetPosition() { return Position; }
    }
}
'@
Add-Type -AssemblyName System.Drawing
$projectDirectory = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $projectDirectory 'set-wallpaper.ps1'
$temporaryRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$testDirectory = Join-Path $temporaryRoot ('wallpaper-tests-' + [guid]::NewGuid().ToString('N'))
$cache = Join-Path $testDirectory 'installed images'
$sources = Join-Path $testDirectory 'source images'

function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
}

function New-Monitor([uint32]$Index, [string]$Id, [int]$Width, [int]$Height, [bool]$Connected = $true, [string]$DeviceId = $null, [int]$Left = 0, [int]$Top = 0) {
    $monitor = New-Object DeliberatePractice.Monitor
    $monitor.Index = $Index
    $monitor.Id = $Id
    $monitor.DeviceId = $DeviceId
    $monitor.Left = $Left
    $monitor.Top = $Top
    $monitor.Width = $Width
    $monitor.Height = $Height
    $monitor.Connected = $Connected
    $monitor.Current = 'original.png'
    return $monitor
}

try {
    [DeliberatePractice.DesktopWallpaper]::Screens = @(
        (New-Monitor 0 'display#laptop' 2880 1800 $true $null 0 0),
        (New-Monitor 1 '' 1440 2560 $true 'display#portrait' 5440 -479),
        (New-Monitor 2 'display#portrait-explicit' 1440 2560 $true $null 6880 0),
        (New-Monitor 3 'display#landscape' 2560 1440 $true $null 2880 -1254),
        (New-Monitor 4 'display#duplicate' 2560 1440 $true $null -2560 0),
        (New-Monitor 5 'display#disconnected' 0 0 $false),
        (New-Monitor 6 '' 0 0 $false)
    )
    $listOutput = @(& $installer -List -Dir $sources -ImageDirectory $cache)
    Assert ($listOutput[1] -like '1 portrait 1440x2560 *') 'Listing must display the physical device name for active blank-ID monitors.'
    Assert ([DeliberatePractice.DesktopWallpaper]::Calls.Count -eq 0) 'Listing must not set wallpaper.'
    Assert (-not (Test-Path -LiteralPath $testDirectory)) 'Listing must not write files.'
    Write-Output 'PASS: listing has no side effects, including active/disconnected blank IDs'

    foreach ($theme in @('dark', 'light', 'light')) {
        [DeliberatePractice.DesktopWallpaper]::Calls.Clear()
        & $installer -Theme $theme -Dir $projectDirectory -ImageDirectory $cache -BlankSettleMilliseconds 0 | Out-Null
        $calls = [DeliberatePractice.DesktopWallpaper]::Calls
        Assert ($calls.Count -eq 5) 'Every connected monitor must be set exactly once.'
        Assert ($calls[0] -eq '') 'Active blank-ID monitors must be applied first.'
        Assert ($calls[1] -eq 'display#portrait-explicit') 'Portrait explicit-ID monitors must be applied before landscape monitors.'
        Assert (($calls[2] -eq 'display#landscape' -and $calls[3] -eq 'display#duplicate') -or
                ($calls[2] -eq 'display#duplicate' -and $calls[3] -eq 'display#landscape')) 'Non-primary landscape monitors must follow portrait monitors.'
        Assert ($calls[4] -eq 'display#laptop') 'Primary landscape monitor (0,0) must be applied last.'
        Assert ([DeliberatePractice.DesktopWallpaper]::Position -eq 3) 'Fit must be used.'
        foreach ($monitor in [DeliberatePractice.DesktopWallpaper]::Screens) {
            if (-not $monitor.Connected) {
                Assert ($monitor.Current -eq 'original.png') 'Disconnected monitors must remain unchanged.'
                continue
            }
            Assert ($monitor.Current.StartsWith($cache)) 'Installed files must outlive the repository.'
            $expectedImage = Join-Path $projectDirectory "deliberate-practice-$theme-$($monitor.Width)x$($monitor.Height).png"
            Assert ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($monitor.Current)) -ceq
                [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($expectedImage))) 'Installed bytes must match the requested theme and resolution.'
            $image = [System.Drawing.Image]::FromFile($monitor.Current)
            try {
                Assert ($image.Width -eq $monitor.Width -and $image.Height -eq $monitor.Height) 'Image dimensions must match each screen.'
            } finally { $image.Dispose() }
        }
    }
    Assert (@(Get-ChildItem -LiteralPath $cache -File).Count -eq 6) 'Duplicate resolutions and repeated runs must reuse cached images.'
    Write-Output 'PASS: both themes, three aspect ratios, duplicate resolutions, persistent copies, and repeat runs'

    # Real browser rendering: one missing landscape image and a portrait file
    # whose filename claims the right dimensions but whose contents are wrong.
    New-Item -ItemType Directory -Path $sources -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $projectDirectory 'deliberate-practice-dark-2560x1440.png') -Destination (Join-Path $sources 'deliberate-practice-dark-800x1280.png')
    [DeliberatePractice.DesktopWallpaper]::Screens = @(
        (New-Monitor 0 'display#new-landscape' 1280 800),
        (New-Monitor 1 'display#new-portrait' 800 1280)
    )
    [DeliberatePractice.DesktopWallpaper]::Calls.Clear()
    & $installer -Dir $sources -ImageDirectory $cache | Out-Null
    foreach ($monitor in [DeliberatePractice.DesktopWallpaper]::Screens) {
        $image = [System.Drawing.Image]::FromFile($monitor.Current)
        try { Assert ($image.Width -eq $monitor.Width -and $image.Height -eq $monitor.Height) 'Generated image must match the display.' }
        finally { $image.Dispose() }
    }
    Write-Output 'PASS: actual browser generates missing and incorrectly sized images in paths with spaces'

    [DeliberatePractice.DesktopWallpaper]::Screens = @(
        (New-Monitor 0 'display#valid' 1280 800),
        (New-Monitor 1 'display#unsupported' 20000 1000)
    )
    [DeliberatePractice.DesktopWallpaper]::Calls.Clear()
    $failed = $false
    try { & $installer -Dir $sources -ImageDirectory $cache | Out-Null }
    catch { $failed = $true }
    Assert $failed 'Unsupported rendering dimensions must fail.'
    Assert ([DeliberatePractice.DesktopWallpaper]::Calls.Count -eq 0) 'Preparation failures must not change any wallpaper.'
    Write-Output 'PASS: all images are prepared before any wallpaper is changed'

    [DeliberatePractice.DesktopWallpaper]::Screens = @((New-Monitor 0 'display#silent-failure' 1280 800))
    [DeliberatePractice.DesktopWallpaper]::IgnoreSet = $true
    $failed = $false
    try { & $installer -Dir $sources -ImageDirectory $cache | Out-Null }
    catch { $failed = $_.Exception.Message -like '*did not retain*' }
    Assert $failed 'A silent Windows assignment failure must be detected.'
    Write-Output 'PASS: assignment verification detects silent failures'

    [DeliberatePractice.DesktopWallpaper]::Screens = @((New-Monitor 0 '' 0 0 $false))
    [DeliberatePractice.DesktopWallpaper]::Calls.Clear()
    $failed = $false
    try { & $installer -Dir $sources -ImageDirectory $cache | Out-Null }
    catch { $failed = $_.Exception.Message -like '*No connected monitors*' }
    Assert $failed 'No connected monitors must produce a clear error.'
    Assert ([DeliberatePractice.DesktopWallpaper]::Calls.Count -eq 0) 'No monitors must not set a global wallpaper.'
    Write-Output 'PASS: no connected monitors fails without changing wallpaper'

    # Non-mutating test of scheduled task staging and XML generation.
    $taskRegistrar = Join-Path $projectDirectory 'register-wallpaper-task.ps1'
    $stagedApp = Join-Path $testDirectory 'staged app'
    $exportedXml = Join-Path $testDirectory 'task export.xml'
    & $taskRegistrar -Theme dark -AppDirectory $stagedApp -ImageDirectory $cache -ExportXmlPath $exportedXml | Out-Null
    foreach ($expectedFile in @('set-wallpaper.ps1', 'render-wallpaper.ps1', 'wallpaper.html', 'fonts\Inter-latin.woff2')) {
        Assert (Test-Path -LiteralPath (Join-Path $stagedApp $expectedFile) -PathType Leaf) "Missing staged file: $expectedFile"
    }
    Assert (@(Get-ChildItem -LiteralPath $stagedApp -Filter 'deliberate-practice-dark-*.png' -File).Count -gt 0) 'Dark PNGs must be staged.'
    [xml]$taskXml = Get-Content -LiteralPath $exportedXml -Raw
    $principal = $taskXml.Task.Principals.Principal
    $settings = $taskXml.Task.Settings
    $exec = $taskXml.Task.Actions.Exec
    Assert ($principal.LogonType -eq 'InteractiveToken') 'Task must run with InteractiveToken.'
    Assert ($principal.RunLevel -eq 'LeastPrivilege') 'Task must run with LeastPrivilege.'
    Assert ($settings.DisallowStartIfOnBatteries -eq 'false') 'Task must run on battery.'
    Assert ($settings.StopIfGoingOnBatteries -eq 'false') 'Task must not stop on battery.'
    Assert ($exec.Command -like '*\conhost.exe') 'Task must invoke conhost.exe.'
    Assert ($exec.Arguments -like '--headless *') 'Task must run headless.'
    Assert ($exec.Arguments -like ("*`"{0}`"*" -f (Join-Path $stagedApp 'set-wallpaper.ps1'))) 'Task must quote the staged set-wallpaper.ps1 path.'
    Assert ($exec.Arguments -like ("*-Dir `"{0}`"*" -f $stagedApp)) 'Task must quote the staged -Dir path.'
    Assert ($exec.Arguments -like ("*-ImageDirectory `"{0}`"*" -f $cache)) 'Task must quote the -ImageDirectory path.'
    Write-Output 'PASS: autostart staging and task XML generation handle spaces and least-privilege settings'
} finally {
    $cleanupPath = [System.IO.Path]::GetFullPath($testDirectory)
    if ([System.IO.Path]::GetDirectoryName($cleanupPath) -ne $temporaryRoot.TrimEnd('\') -or
        [System.IO.Path]::GetFileName($cleanupPath) -notmatch '^wallpaper-tests-[0-9a-f]{32}$') {
        throw "Unexpected test cleanup path: $cleanupPath"
    }
    if (Test-Path -LiteralPath $cleanupPath) { Remove-Item -LiteralPath $cleanupPath -Recurse -Force }
}
