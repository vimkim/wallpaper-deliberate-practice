[CmdletBinding()]
param(
    [ValidateSet('dark', 'light')][string]$Theme = 'dark',
    [string]$Dir = $PSScriptRoot,
    [string]$ImageDirectory = (Join-Path $env:LOCALAPPDATA 'DeliberatePracticeWallpaper\desktop'),
    [ValidateRange(0, 30000)][int]$BlankSettleMilliseconds = 2000,
    [switch]$List
)

$ErrorActionPreference = 'Stop'
if (-not ('DeliberatePractice.DesktopWallpaper' -as [type])) {
    Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace DeliberatePractice {
    [StructLayout(LayoutKind.Sequential)]
    internal struct Rect { public int Left, Top, Right, Bottom; }

    [ComImport, Guid("B92B56A9-8B55-4E14-9A89-0199BBB6F93B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IDesktopWallpaper {
        void SetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string monitorID, [MarshalAs(UnmanagedType.LPWStr)] string wallpaper);
        [return: MarshalAs(UnmanagedType.LPWStr)] string GetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string monitorID);
        [return: MarshalAs(UnmanagedType.LPWStr)] string GetMonitorDevicePathAt(uint monitorIndex);
        uint GetMonitorDevicePathCount();
        [PreserveSig] int GetMonitorRECT([MarshalAs(UnmanagedType.LPWStr)] string monitorID, out Rect rect);
        void SetBackgroundColor(uint color);
        uint GetBackgroundColor();
        void SetPosition(int position);
        int GetPosition();
    }

    [ComImport, Guid("C2CF3110-460E-4fc1-B9D0-8A1C0C9CC4BD")]
    internal class DesktopWallpaperClass { }

    public sealed class Monitor {
        public uint Index;
        public string Id, DeviceId, Current;
        public int Left, Top, Width, Height;
        public bool Connected;
    }

    public static class DesktopWallpaper {
        [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct MonitorInfo {
            public int Size;
            public Rect Bounds, WorkArea;
            public uint Flags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DisplayDevice {
            public int Size;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
            public uint Flags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key;
        }

        private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, ref Rect rect, IntPtr data);
        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc callback, IntPtr data);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool EnumDisplayDevices(string name, uint index, ref DisplayDevice device, uint flags);

        private static Monitor[] ReadActiveMonitors() {
            var monitors = new List<Monitor>();
            int error = 0;
            bool completed = EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero,
                delegate(IntPtr handle, IntPtr dc, ref Rect rect, IntPtr data) {
                    var info = new MonitorInfo();
                    info.Size = Marshal.SizeOf(info);
                    if (!GetMonitorInfo(handle, ref info)) {
                        error = Marshal.GetLastWin32Error();
                        return false;
                    }
                    for (uint i = 0; ; i++) {
                        var device = new DisplayDevice();
                        device.Size = Marshal.SizeOf(device);
                        // EDD_GET_DEVICE_INTERFACE_NAME returns the full monitor ID,
                        // including the port identity for otherwise identical models.
                        if (!EnumDisplayDevices(info.DeviceName, i, ref device, 1)) break;
                        if ((device.Flags & 1) == 0 || (device.Flags & 8) != 0 ||
                            String.IsNullOrWhiteSpace(device.Id)) continue;
                        monitors.Add(new Monitor {
                            Id = device.Id, DeviceId = device.Id, Connected = true,
                            Left = info.Bounds.Left, Top = info.Bounds.Top,
                            Width = info.Bounds.Right - info.Bounds.Left,
                            Height = info.Bounds.Bottom - info.Bounds.Top
                        });
                    }
                    return true;
                }, IntPtr.Zero);
            if (!completed) throw new System.ComponentModel.Win32Exception(
                error != 0 ? error : Marshal.GetLastWin32Error());
            return monitors.ToArray();
        }

        public static Monitor[] GetMonitors() {
            // Read physical pixels even when monitors have different Windows scaling.
            IntPtr previousContext = IntPtr.Zero;
            try { previousContext = SetThreadDpiAwarenessContext(new IntPtr(-4)); }
            catch (EntryPointNotFoundException) { SetProcessDPIAware(); }
            IDesktopWallpaper desktop = null;
            try {
                desktop = (IDesktopWallpaper)new DesktopWallpaperClass();
                return ReadMonitors(desktop, ReadActiveMonitors());
            } finally {
                if (desktop != null) Marshal.ReleaseComObject(desktop);
                if (previousContext != IntPtr.Zero) SetThreadDpiAwarenessContext(previousContext);
            }
        }

        internal static Monitor[] ReadMonitors(IDesktopWallpaper desktop, Monitor[] activeMonitors) {
            var monitors = new List<Monitor>();
            var activeById = new Dictionary<string, Monitor>(StringComparer.OrdinalIgnoreCase);
            foreach (Monitor active in activeMonitors) {
                if (active.Connected && !String.IsNullOrWhiteSpace(active.Id) &&
                    active.Width > 0 && active.Height > 0 && !activeById.ContainsKey(active.Id))
                    activeById.Add(active.Id, active);
            }
            uint count = desktop.GetMonitorDevicePathCount();
            var comIds = new string[count];
            var explicitComIds = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            bool hasBlankSlot = false;
            for (uint i = 0; i < count; i++) {
                comIds[i] = desktop.GetMonitorDevicePathAt(i);
                if (comIds[i] != null && comIds[i].Length == 0) hasBlankSlot = true;
                else if (!String.IsNullOrWhiteSpace(comIds[i])) explicitComIds.Add(comIds[i]);
            }
            bool blankConnected = false;
            Rect blankRect = new Rect();
            string blankDeviceId = null;
            var claimedByBlank = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (hasBlankSlot) {
                int blankResult = desktop.GetMonitorRECT("", out blankRect);
                if (blankResult != unchecked((int)0x80004005) && blankResult != unchecked((int)0x80070057)) {
                    if (blankResult < 0) Marshal.ThrowExceptionForHR(blankResult);
                    int blankWidth = blankRect.Right - blankRect.Left;
                    int blankHeight = blankRect.Bottom - blankRect.Top;
                    blankConnected = blankResult == 0 && blankWidth > 0 && blankHeight > 0;
                    if (blankConnected) {
                        foreach (Monitor active in activeMonitors) {
                            if (!String.IsNullOrWhiteSpace(active.Id) &&
                                activeById.ContainsKey(active.Id) &&
                                !explicitComIds.Contains(active.Id) &&
                                active.Left == blankRect.Left && active.Top == blankRect.Top &&
                                active.Width == blankWidth && active.Height == blankHeight) {
                                blankDeviceId = active.Id;
                                claimedByBlank.Add(active.Id);
                                break;
                            }
                        }
                        if (blankDeviceId == null) {
                            var checkedExplicit = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                            foreach (Monitor active in activeMonitors) {
                                if (!String.IsNullOrWhiteSpace(active.Id) &&
                                    activeById.ContainsKey(active.Id) &&
                                    explicitComIds.Contains(active.Id) &&
                                    active.Left == blankRect.Left && active.Top == blankRect.Top &&
                                    active.Width == blankWidth && active.Height == blankHeight &&
                                    checkedExplicit.Add(active.Id)) {
                                    Rect explicitRect;
                                    int explicitResult = desktop.GetMonitorRECT(active.Id, out explicitRect);
                                    bool staleOrDisconnected =
                                        explicitResult == unchecked((int)0x80004005) ||
                                        explicitResult == unchecked((int)0x80070057) ||
                                        (explicitResult >= 0 && (explicitResult != 0 ||
                                            explicitRect.Right <= explicitRect.Left ||
                                            explicitRect.Bottom <= explicitRect.Top));
                                    if (staleOrDisconnected) {
                                        blankDeviceId = active.Id;
                                        claimedByBlank.Add(active.Id);
                                        break;
                                    }
                                    if (explicitResult < 0) Marshal.ThrowExceptionForHR(explicitResult);
                                }
                            }
                        }
                    }
                }
            }
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var matchedActiveIds = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (uint i = 0; i < count; i++) {
                string id = comIds[i];
                var monitor = new Monitor { Index = i, Id = id };
                // Never query a null or whitespace-only non-empty ID: NULL targets ALL monitors.
                // An empty string ("") returned by GetMonitorDevicePathAt can represent an
                // active monitor slot whose device path Windows omitted; verify with GetMonitorRECT.
                if (id == null || (id.Length > 0 && String.IsNullOrWhiteSpace(id)) || !seen.Add(id)) {
                    monitors.Add(monitor);
                    continue;
                }
                if (id.Length == 0) {
                    if (blankConnected) {
                        monitor.Connected = true;
                        monitor.Left = blankRect.Left;
                        monitor.Top = blankRect.Top;
                        monitor.Width = blankRect.Right - blankRect.Left;
                        monitor.Height = blankRect.Bottom - blankRect.Top;
                        if (blankDeviceId != null) {
                            monitor.DeviceId = blankDeviceId;
                            matchedActiveIds.Add(blankDeviceId);
                        }
                        monitor.Current = desktop.GetWallpaper(id);
                    }
                    monitors.Add(monitor);
                    continue;
                }
                if (claimedByBlank.Contains(id)) {
                    monitors.Add(monitor);
                    continue;
                }
                Monitor active;
                if (activeById.TryGetValue(id, out active)) {
                    matchedActiveIds.Add(active.Id);
                    monitor.DeviceId = active.Id;
                    monitor.Connected = true;
                    monitor.Left = active.Left;
                    monitor.Top = active.Top;
                    monitor.Width = active.Width;
                    monitor.Height = active.Height;
                    monitor.Current = desktop.GetWallpaper(id);
                    monitors.Add(monitor);
                    continue;
                }
                Rect rect;
                int result = desktop.GetMonitorRECT(id, out rect);
                // Windows also returns E_FAIL for stale device paths after docking
                // or reconnecting a display (and E_INVALIDARG for an inactive empty ID),
                // rather than the documented S_FALSE. Do not abort discovery.
                if (result == unchecked((int)0x80004005)) {
                    monitors.Add(monitor);
                    continue;
                }
                if (result < 0) Marshal.ThrowExceptionForHR(result);
                int width = rect.Right - rect.Left;
                int height = rect.Bottom - rect.Top;
                monitor.Connected = result == 0 && width > 0 && height > 0;
                if (monitor.Connected) {
                    monitor.Left = rect.Left;
                    monitor.Top = rect.Top;
                    monitor.Width = width;
                    monitor.Height = height;
                }
                monitor.Current = desktop.GetWallpaper(id);
                monitors.Add(monitor);
            }
            // Recover any active physical monitor still omitted by the wallpaper API.
            foreach (Monitor active in activeMonitors) {
                if (!String.IsNullOrWhiteSpace(active.Id) &&
                    activeById.ContainsKey(active.Id) &&
                    !matchedActiveIds.Contains(active.Id) &&
                    seen.Add(active.Id)) {
                    Monitor recovered = activeById[active.Id];
                    matchedActiveIds.Add(recovered.Id);
                    monitors.Add(new Monitor {
                        Index = (uint)monitors.Count, Id = recovered.Id, DeviceId = recovered.Id,
                        Connected = true, Left = recovered.Left, Top = recovered.Top,
                        Width = recovered.Width, Height = recovered.Height,
                        Current = desktop.GetWallpaper(recovered.Id)
                    });
                }
            }
            return monitors.ToArray();
        }

        internal static void Set(IDesktopWallpaper desktop, string id, string path) {
            if (id == null || (id.Length > 0 && String.IsNullOrWhiteSpace(id)))
                throw new ArgumentException("A specific monitor ID is required.", "id");
            if (id.Length == 0) {
                Rect rect;
                int result = desktop.GetMonitorRECT(id, out rect);
                if (result != 0 || rect.Right <= rect.Left || rect.Bottom <= rect.Top)
                    throw new ArgumentException("A specific monitor ID is required.", "id");
            }
            desktop.SetWallpaper(id, path);
        }

        public static void Set(string id, string path) {
            var desktop = (IDesktopWallpaper)new DesktopWallpaperClass();
            try { Set(desktop, id, path); }
            finally { Marshal.ReleaseComObject(desktop); }
        }

        public static void Fit() {
            var desktop = (IDesktopWallpaper)new DesktopWallpaperClass();
            try { desktop.SetPosition(3); } // DWPOS_FIT: preserve proportions without cropping.
            finally { Marshal.ReleaseComObject(desktop); }
        }

        public static int GetPosition() {
            var desktop = (IDesktopWallpaper)new DesktopWallpaperClass();
            try { return desktop.GetPosition(); }
            finally { Marshal.ReleaseComObject(desktop); }
        }
    }
}
'@
}

$monitors = @([DeliberatePractice.DesktopWallpaper]::GetMonitors())
if ($List) {
    foreach ($monitor in $monitors) {
        $size = if ($monitor.Connected) { "$($monitor.Width)x$($monitor.Height)" } else { '? (disconnected)' }
        $displayId = if ($monitor.DeviceId) { $monitor.DeviceId } else { $monitor.Id }
        $name = if ($displayId) { ($displayId -split '#')[1] } else { '(unknown)' }
        if (-not $name) { $name = if ($displayId) { $displayId } else { '(unknown)' } }
        Write-Output "$($monitor.Index) $name $size $($monitor.Current)"
    }
    return
}

$connected = @($monitors | Where-Object {
    $_.Connected -and $null -ne $_.Id -and ($_.Id -eq '' -or -not [string]::IsNullOrWhiteSpace($_.Id))
})
if ($connected.Count -eq 0) { throw 'No connected monitors were found. No wallpapers were changed.' }
if (-not $Dir) { $Dir = $PSScriptRoot }
$Dir = [System.IO.Path]::GetFullPath($Dir)
$ImageDirectory = [System.IO.Path]::GetFullPath($ImageDirectory)
Add-Type -AssemblyName System.Drawing
$images = @{}

function Get-WallpaperHash([string]$Path) {
    $stream = [System.IO.File]::OpenRead($Path)
    $hasher = [System.Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($hasher.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() }
    finally { $stream.Dispose(); $hasher.Dispose() }
}

# Prepare every resolution before changing the desktop. Missing or incorrectly sized
# images are rendered from the source instead of substituting a landscape fallback.
foreach ($monitor in $connected) {
    $width = $monitor.Width
    $height = $monitor.Height
    $size = "${width}x${height}"
    if ($images.ContainsKey($size)) { continue }
    $sourceImage = Join-Path $Dir "deliberate-practice-$Theme-$size.png"
    $valid = $false
    if (Test-Path -LiteralPath $sourceImage -PathType Leaf) {
        $image = [System.Drawing.Image]::FromFile($sourceImage)
        try { $valid = $image.Width -eq $width -and $image.Height -eq $height }
        finally { $image.Dispose() }
    }
    if (-not $valid) {
        & (Join-Path $PSScriptRoot 'render-wallpaper.ps1') -Width $width -Height $height -Theme $Theme -OutputDirectory $Dir
    }
    $image = [System.Drawing.Image]::FromFile($sourceImage)
    try {
        if ($image.Width -ne $width -or $image.Height -ne $height) {
            throw "Wallpaper $sourceImage must be ${width}x${height}. No wallpapers were changed."
        }
    } finally { $image.Dispose() }

    # Windows must retain a path outside a temporary Git worktree. A content hash
    # also prevents Windows from reusing a stale cached image after a design edit.
    $hash = Get-WallpaperHash $sourceImage
    $installedImage = Join-Path $ImageDirectory "deliberate-practice-$Theme-$size-$hash.png"
    New-Item -ItemType Directory -Path $ImageDirectory -Force | Out-Null
    if (-not (Test-Path -LiteralPath $installedImage -PathType Leaf) -or
        (Get-WallpaperHash $installedImage) -ine $hash) {
        Copy-Item -LiteralPath $sourceImage -Destination $installedImage -Force
    }
    $images[$size] = $installedImage
}

# Apply active blank-ID slots first, wait for Windows' asynchronous global flush
# to finish clearing per-monitor caches, then apply portrait explicit-ID displays,
# non-primary landscape displays, and finally the primary landscape display (0,0)
# last so Windows' fallback TranscodedWallpaper remains landscape.
$blankMonitors = @($connected | Where-Object { $_.Id -eq '' })
$explicitMonitors = @($connected | Where-Object { $_.Id -ne '' })
$portraitExplicit = @($explicitMonitors | Where-Object { $_.Width -lt $_.Height })
$landscapeExplicit = @($explicitMonitors | Where-Object { $_.Width -ge $_.Height })
$nonPrimaryLandscape = @($landscapeExplicit | Where-Object { -not ($_.Left -eq 0 -and $_.Top -eq 0) })
$primaryLandscape = @($landscapeExplicit | Where-Object { $_.Left -eq 0 -and $_.Top -eq 0 })
foreach ($monitor in $blankMonitors) {
    $size = "$($monitor.Width)x$($monitor.Height)"
    [DeliberatePractice.DesktopWallpaper]::Set($monitor.Id, $images[$size])
}
if ($blankMonitors.Count -gt 0 -and $explicitMonitors.Count -gt 0 -and $BlankSettleMilliseconds -gt 0) {
    # Windows processes SetWallpaper("", path) asynchronously as a global update
    # that clears per-monitor caches. Let it settle before applying explicit IDs.
    Start-Sleep -Milliseconds $BlankSettleMilliseconds
}
foreach ($monitor in (@($portraitExplicit) + @($nonPrimaryLandscape) + @($primaryLandscape))) {
    $size = "$($monitor.Width)x$($monitor.Height)"
    [DeliberatePractice.DesktopWallpaper]::Set($monitor.Id, $images[$size])
}
[DeliberatePractice.DesktopWallpaper]::Fit()
if ($blankMonitors.Count -gt 0 -and $BlankSettleMilliseconds -gt 0) {
    Start-Sleep -Milliseconds ([Math]::Min($BlankSettleMilliseconds, 1000))
}

# Read Windows' assignments back; do not report success on a silent failure.
$currentMonitors = @([DeliberatePractice.DesktopWallpaper]::GetMonitors())
foreach ($monitor in $connected) {
    $size = "$($monitor.Width)x$($monitor.Height)"
    $current = @($currentMonitors | Where-Object { $_.Connected -and $null -ne $_.Id -and $_.Id -ieq $monitor.Id }) | Select-Object -First 1
    if (-not $current -or $current.Current -ine $images[$size]) {
        throw "Windows did not retain the requested wallpaper for monitor $($monitor.Index)."
    }
    Write-Output "monitor $($monitor.Index) $size -> $(Split-Path -Path $images[$size] -Leaf)"
}
if ([DeliberatePractice.DesktopWallpaper]::GetPosition() -ne 3) {
    throw 'Windows did not retain the Fit wallpaper position.'
}
