# Compile the actual Windows API boundary with a fake COM implementation, so
# discovery failures can be reproduced without changing the real desktop.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$installer = Join-Path (Split-Path -Parent $PSScriptRoot) 'set-wallpaper.ps1'
$source = Get-Content -LiteralPath $installer -Raw
$typeDefinition = [regex]::Match($source, "(?s)Add-Type @'\r?\n(.*?)\r?\n'@").Groups[1].Value
if (-not $typeDefinition) { throw 'Could not find the desktop wallpaper API definition.' }
$fixture = @'
namespace DeliberatePractice {
    public static class MonitorDiscoveryTests {
        private sealed class FakeDesktop : IDesktopWallpaper {
            public string[] Ids;
            public bool BlankActive;
            public Rect BlankRect = new Rect { Left = 5440, Top = -479, Right = 6880, Bottom = 2081 };
            public int BlankRectResult = unchecked((int)0x80070057);
            public readonly Dictionary<string, int> RectResults = new Dictionary<string, int>(System.StringComparer.OrdinalIgnoreCase);
            public readonly Dictionary<string, Rect> RectValues = new Dictionary<string, Rect>(System.StringComparer.OrdinalIgnoreCase);
            public readonly List<string> RectangleReads = new List<string>();
            public readonly List<string> WallpaperReads = new List<string>();
            public readonly List<string> WallpaperWrites = new List<string>();
            public readonly Dictionary<string, string> Wallpapers = new Dictionary<string, string>(System.StringComparer.OrdinalIgnoreCase);
            public uint GetMonitorDevicePathCount() { return (uint)Ids.Length; }
            public string GetMonitorDevicePathAt(uint index) { return Ids[index]; }
            public int GetMonitorRECT(string id, out Rect rect) {
                RectangleReads.Add(id);
                rect = new Rect();
                if (id == null) throw new System.Exception("A null device ID must never be queried.");
                if (id == "") {
                    if (BlankActive) {
                        rect = BlankRect;
                        return 0;
                    }
                    return BlankRectResult;
                }
                int customResult;
                if (RectResults.TryGetValue(id, out customResult)) {
                    Rect customRect;
                    if (RectValues.TryGetValue(id, out customRect)) rect = customRect;
                    return customResult;
                }
                if (id == "samsung#portrait") return unchecked((int)0x80070057);
                if (id == "active-stale-rect") return unchecked((int)0x80004005);
                if (id.StartsWith("stale")) return unchecked((int)0x80004005);
                if (id == "denied") return unchecked((int)0x80070005);
                if (id == "detached") return 1;
                if (id == "empty") return 0;
                if (id == "portrait") {
                    rect.Left = 5440; rect.Top = -479; rect.Right = 6880; rect.Bottom = 2081;
                } else {
                    rect.Right = 2880; rect.Bottom = 1800;
                }
                return 0;
            }
            public string GetWallpaper(string id) {
                if (id == null) throw new System.Exception("A null device ID must never be queried.");
                if (id.StartsWith("stale")) throw new System.Exception("A stale monitor must not be queried again.");
                if (id == "" && !BlankActive) throw new System.Exception("An inactive empty device ID must not be queried.");
                WallpaperReads.Add(id);
                string value;
                if (Wallpapers.TryGetValue(id, out value)) return value;
                return (id == "" ? "blank-slot" : id) + ".png";
            }
            public void SetWallpaper(string id, string path) {
                if (id == null) throw new System.Exception("NULL must never be passed to SetWallpaper.");
                WallpaperWrites.Add(id + "=" + path);
                Wallpapers[id] = path;
            }
            public void SetBackgroundColor(uint color) { throw new System.Exception("Discovery must not change color."); }
            public uint GetBackgroundColor() { throw new System.NotSupportedException(); }
            public void SetPosition(int position) { throw new System.Exception("Discovery must not change position."); }
            public int GetPosition() { throw new System.NotSupportedException(); }
        }

        private static void Assert(bool condition, string message) {
            if (!condition) throw new System.Exception("FAIL: " + message);
        }

        public static void Run() {
            // Keep active displays on both sides of stale, detached, null, whitespace,
            // inactive-blank, and empty-rect entries: discovery must continue safely.
            var desktop = new FakeDesktop {
                Ids = new [] { "landscape", "stale-old-port", "portrait", "stale-dock", "detached", null, "   ", "", "empty" }
            };
            Monitor[] monitors = DesktopWallpaper.ReadMonitors(desktop, new Monitor[0]);
            Assert(monitors.Length == 9, "Monitor indices must stay stable.");
            Assert(monitors[0].Connected && monitors[0].Width == 2880 && monitors[0].Height == 1800,
                "Landscape pixels must be retained.");
            Assert(monitors[2].Connected && monitors[2].Id == "portrait" && monitors[2].Index == 2 &&
                monitors[2].Width == 1440 && monitors[2].Height == 2560 && monitors[2].Current == "portrait.png",
                "A portrait display after a stale entry must still be discovered correctly.");
            foreach (int index in new [] { 1, 3, 4, 5, 6, 7, 8 }) {
                Assert(!monitors[index].Connected && monitors[index].Width == 0 && monitors[index].Height == 0,
                    "Stale, detached, null, whitespace, inactive-blank, and empty displays must not become connected targets.");
            }
            Assert(!desktop.RectangleReads.Contains(null) && !desktop.RectangleReads.Contains("   ") &&
                !desktop.WallpaperReads.Contains(null) && !desktop.WallpaperReads.Contains("   ") &&
                !desktop.WallpaperReads.Contains(""),
                "Null, whitespace, and inactive empty device IDs must never be queried for wallpaper.");
            Assert(monitors[1].Current == null && monitors[3].Current == null && monitors[7].Current == null,
                "Stale and inactive empty monitor wallpaper reads must be skipped.");
            Assert(monitors[4].Current == "detached.png", "Normal detached assignments must still be listed.");

            // Set must refuse null, whitespace, and an empty ID that is not an active COM monitor.
            foreach (string invalidId in new [] { null, "   ", "" }) {
                bool rejected = false;
                try { DesktopWallpaper.Set(desktop, invalidId, "x.png"); }
                catch (System.ArgumentException) { rejected = true; }
                Assert(rejected, "Invalid or inactive monitor ID must be rejected by Set.");
            }
            Assert(desktop.WallpaperWrites.Count == 0, "Rejected Set calls must never write wallpaper.");

            desktop = new FakeDesktop { Ids = new [] { "stale-only" } };
            monitors = DesktopWallpaper.ReadMonitors(desktop, new Monitor[0]);
            Assert(monitors.Length == 1 && !monitors[0].Connected, "Only stale entries must not produce an active target.");

            desktop = new FakeDesktop { Ids = new [] { "denied" } };
            bool failed = false;
            try { DesktopWallpaper.ReadMonitors(desktop, new Monitor[0]); }
            catch (System.UnauthorizedAccessException) { failed = true; }
            Assert(failed, "Other Windows failures must still propagate.");

            // Reproduce the real laptop + two identical Samsungs: COM assigns "" to
            // the live portrait monitor at (5440,-479,1440x2560) and rejects UID4165.
            desktop = new FakeDesktop {
                Ids = new [] { "laptop", "", "samsung#landscape", "stale-port", "stale-port" },
                BlankActive = true
            };
            var active = new [] {
                new Monitor { Id = "laptop", Connected = true, Left = 0, Top = 0, Width = 2880, Height = 1800 },
                new Monitor { Id = "samsung#portrait", Connected = true, Left = 5440, Top = -479, Width = 1440, Height = 2560 },
                new Monitor { Id = "samsung#landscape", Connected = true, Left = 2880, Top = -1254, Width = 2560, Height = 1440 },
                new Monitor { Id = "SAMSUNG#PORTRAIT", Connected = true, Left = 5440, Top = -479, Width = 1440, Height = 2560 },
                new Monitor { Id = "", Connected = true, Width = 1920, Height = 1080 },
                new Monitor { Id = "inactive", Connected = false, Width = 1920, Height = 1080 },
                new Monitor { Id = "zero-size", Connected = true, Width = 0, Height = 1080 }
            };
            monitors = DesktopWallpaper.ReadMonitors(desktop, active);
            Assert(monitors.Length == 5,
                "Active blank-ID slot must pair with the physical portrait display without duplicating it.");
            Assert(monitors[0].Connected && monitors[0].Width == 2880 && monitors[0].Height == 1800 &&
                monitors[2].Connected && monitors[2].Width == 2560 && monitors[2].Height == 1440,
                "Explicitly enumerated displays must use physical active-desktop dimensions.");
            Assert(monitors[1].Connected && monitors[1].Id == "" && monitors[1].DeviceId == "samsung#portrait" &&
                monitors[1].Index == 1 && monitors[1].Width == 1440 && monitors[1].Height == 2560 &&
                monitors[1].Current == "blank-slot.png",
                "The live blank-ID Samsung must keep its COM key, display identity, portrait pixels, and wallpaper.");
            Assert(desktop.RectangleReads.Count == 2 && desktop.RectangleReads.Contains("") &&
                desktop.RectangleReads.Contains("stale-port"),
                "Only the blank COM slot and first stale path should query COM rectangles.");
            Assert(desktop.WallpaperReads.Count == 3 && desktop.WallpaperReads.Contains(""),
                "Every active monitor must be queried via its live COM key exactly once.");
            DesktopWallpaper.Set(desktop, monitors[1].Id, "portrait-dark.png");
            Assert(desktop.WallpaperWrites.Count == 1 && desktop.WallpaperWrites[0] == "=portrait-dark.png",
                "Set must target the verified active blank-ID COM slot directly.");
            monitors = DesktopWallpaper.ReadMonitors(desktop, active);
            Assert(monitors[1].Current == "portrait-dark.png",
                "Read-back discovery must reflect the updated wallpaper on the blank-ID slot.");

            // If COM omits an active display completely (blank entry is inactive), still recover by full ID.
            desktop = new FakeDesktop {
                Ids = new [] { "laptop", "", "samsung#landscape", "stale-port" },
                BlankActive = false
            };
            monitors = DesktopWallpaper.ReadMonitors(desktop, active);
            Assert(monitors.Length == 5 && !monitors[1].Connected &&
                monitors[4].Connected && monitors[4].Id == "samsung#portrait" &&
                monitors[4].Width == 1440 && monitors[4].Height == 2560 && monitors[4].Current == "samsung#portrait.png",
                "An active display omitted by COM must still be recovered with its exact ID and portrait pixels.");

            desktop = new FakeDesktop { Ids = new [] { "SAMSUNG#PORTRAIT", "samsung#portrait", "active-stale-rect" } };
            monitors = DesktopWallpaper.ReadMonitors(desktop, new [] {
                active[1], new Monitor { Id = "active-stale-rect", Connected = true, Width = 2560, Height = 1440 }
            });
            Assert(monitors.Length == 3 && monitors[0].Connected && !monitors[1].Connected && monitors[2].Connected &&
                monitors[0].Width == 1440 && monitors[2].Width == 2560 && desktop.RectangleReads.Count == 0 &&
                desktop.WallpaperReads.Count == 2,
                "Exact IDs must match without case sensitivity, avoid duplicate targets, and recover stale COM rectangles.");

            desktop = new FakeDesktop { Ids = new string[0] };
            monitors = DesktopWallpaper.ReadMonitors(desktop, new [] { active[1] });
            Assert(monitors.Length == 1 && monitors[0].Connected && monitors[0].Id == "samsung#portrait",
                "Active inventory must still work when COM enumerates no saved monitors.");

            // Reproduce the post-reboot bug: COM assigns "" to the live 2560x1440 landscape
            // monitor while retaining a stale explicit entry (E_FAIL) for samsung#landscape.
            var landscapeRect = new Rect { Left = 2880, Top = -1254, Right = 5440, Bottom = 186 };
            var liveMonitors = new [] { active[0], active[1], active[2] };
            desktop = new FakeDesktop {
                Ids = new [] { "laptop", "samsung#portrait", "", "stale-port", "samsung#landscape" },
                BlankActive = true,
                BlankRect = landscapeRect
            };
            desktop.RectResults["samsung#landscape"] = unchecked((int)0x80004005);
            monitors = DesktopWallpaper.ReadMonitors(desktop, liveMonitors);
            Assert(monitors.Length == 5 &&
                monitors[0].Connected && monitors[0].Width == 2880 && monitors[0].Height == 1800 &&
                monitors[1].Connected && monitors[1].Width == 1440 && monitors[1].Height == 2560 &&
                monitors[2].Connected && monitors[2].Id == "" && monitors[2].DeviceId == "samsung#landscape" &&
                monitors[2].Width == 2560 && monitors[2].Height == 1440 &&
                !monitors[3].Connected && monitors[3].Current == null &&
                !monitors[4].Connected && monitors[4].Current == null,
                "Active blank-ID slot must claim a stale explicit COM entry at the same bounds without duplicating it.");

            // Same scenario with the stale explicit COM entry listed before "".
            desktop = new FakeDesktop {
                Ids = new [] { "samsung#landscape", "laptop", "samsung#portrait", "" },
                BlankActive = true,
                BlankRect = landscapeRect
            };
            desktop.RectResults["samsung#landscape"] = unchecked((int)0x80004005);
            monitors = DesktopWallpaper.ReadMonitors(desktop, liveMonitors);
            Assert(monitors.Length == 4 &&
                !monitors[0].Connected && monitors[0].Current == null &&
                monitors[1].Connected && monitors[2].Connected &&
                monitors[3].Connected && monitors[3].Id == "" && monitors[3].DeviceId == "samsung#landscape" &&
                monitors[3].Width == 2560 && monitors[3].Height == 1440,
                "Stale explicit COM entry before blank-ID slot must still be superseded regardless of COM index order.");

            // If the explicit COM entry is actually live, "" must not steal its identity.
            desktop = new FakeDesktop {
                Ids = new [] { "laptop", "samsung#portrait", "", "samsung#landscape" },
                BlankActive = true,
                BlankRect = landscapeRect
            };
            desktop.RectResults["samsung#landscape"] = 0;
            desktop.RectValues["samsung#landscape"] = landscapeRect;
            monitors = DesktopWallpaper.ReadMonitors(desktop, liveMonitors);
            Assert(monitors.Length == 4 &&
                monitors[2].Connected && monitors[2].Id == "" && monitors[2].DeviceId == null &&
                monitors[3].Connected && monitors[3].Id == "samsung#landscape" && monitors[3].DeviceId == "samsung#landscape",
                "A live explicit COM entry must not be claimed by a blank-ID slot.");
        }
    }
}
'@
Add-Type -TypeDefinition ($typeDefinition + [Environment]::NewLine + $fixture)
[DeliberatePractice.MonitorDiscoveryTests]::Run()
Write-Output 'PASS: real discovery targets live blank-ID slots, guards Set, recovers omitted active IDs, skips stale paths, and propagates other API failures'
