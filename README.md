<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/hero-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="./assets/readme/hero-light.svg">
    <img src="./assets/readme/hero-light.svg" width="100%" alt="wallpaper-deliberate-practice: render and apply native-resolution wallpapers on Windows">
  </picture>
</p>

<p align="center"><strong>English</strong> · <a href="./README.ko.md">한국어</a></p>

`wallpaper-deliberate-practice` renders a minimal HTML/CSS wallpaper built around four deliberate-practice principles at each connected monitor's exact physical pixel resolution on Windows, then applies it to the desktop and lock screen. The design lives in `wallpaper.html` with a bundled Inter font in `fonts/Inter-latin.woff2`.

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/how-it-works-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="./assets/readme/how-it-works-light.svg">
    <img src="./assets/readme/how-it-works-light.svg" width="100%" alt="Workflow showing wallpaper.html, monitor discovery, headless Edge or Chrome rendering, SHA-256 caching, and read-back verification">
  </picture>
</p>

`set-wallpaper.ps1` enumerates connected displays through Windows' `IDesktopWallpaper` COM interface and `EnumDisplayMonitors`, skipping blank or stale `E_FAIL` device IDs so it only targets active screens. For any missing or wrongly sized PNG, `render-wallpaper.ps1` runs headless Microsoft Edge or Google Chrome against `wallpaper.html?theme=<dark|light>` and verifies pixel dimensions before saving. Prepared images are copied under SHA-256 filenames in `%LOCALAPPDATA%\DeliberatePracticeWallpaper`, applied with `DWPOS_FIT` (and the WinRT lock-screen API for the primary display), and read back from Windows to confirm each assignment stuck.

## Quickstart

Requires Windows and Microsoft Edge or Google Chrome. Use `just` (or `just --choose` to pick a recipe):

```powershell
just install
just light
just --choose
```

`just install` applies the dark theme to every connected monitor and the lock screen; `just light` applies the light theme.

## Generate wallpapers

Render dark and light PNGs beside `wallpaper.html` without changing your desktop:

```powershell
just generate                   # Dark and light at 2560x1600 (16:10)
just generate 2880 1800          # Dark and light at another resolution
just generate 2560 1600 dark     # Dark only
```

The renderer writes `deliberate-practice-<theme>-<width>x<height>.png` beside the source and validates PNG dimensions before replacing an existing file. It invokes the browser's [headless screenshot mode](https://developer.chrome.com/docs/automation-and-testing/headless-cli) with a temporary user profile, leaving your regular browser profile untouched.

You can also run the renderer directly or specify a browser executable:

```powershell
.\render-wallpaper.ps1 -Width 2560 -Height 1600 -Theme both
.\render-wallpaper.ps1 -BrowserPath 'C:\Program Files\Google\Chrome\Application\chrome.exe'
```

## Apply wallpapers

```powershell
just install        # Apply dark to the desktop and lock screen
just light          # Apply light to the desktop and lock screen
just wallpaper      # Apply only the desktop wallpaper
just lock-screen    # Apply only the lock-screen image
just monitors       # List monitor resolutions and current wallpaper files
just autostart      # Re-apply dark wallpapers automatically at logon (and unlock if allowed)
just autostart-status
just disable-autostart
just                # Show all commands
```

`just wallpaper` and `just install` detect every connected monitor's physical pixel resolution, including portrait rotation and mixed Windows display scaling. Each monitor receives an exact-size image, and missing or wrongly sized images are regenerated before any desktop wallpaper changes. Disconnected monitors keep their current assignments; rerun after reconnecting or rotating a display.

Stale device IDs saved by Windows after docking or reconnecting return `E_FAIL` and are skipped. If the wallpaper API assigns an active monitor an empty device path (`""`), `set-wallpaper.ps1` verifies its active rectangle via `GetMonitorRECT`, pairs it with the physical display identity from Windows' active desktop inventory (`EnumDisplayMonitors` and `EnumDisplayDevices`)—even when a stale explicit COM entry for the same bounds returns `E_FAIL`—skips the stale duplicate, and updates the live slot directly. Active monitors omitted from the wallpaper API altogether are still recovered by full device ID. Identical monitor models stay separate targets. Portrait displays are applied before landscape displays, with the primary landscape display `(0,0)` last, so Windows' default fallback `TranscodedWallpaper` stays landscape instead of a portrait image. After updating an active blank-ID (`""`) slot, `set-wallpaper.ps1` waits briefly (`-BlankSettleMilliseconds`, default `2000`) for Windows' asynchronous global wallpaper flush to finish before writing explicit monitor IDs. Numbers in `just monitors` are zero-based discovery indexes including saved disconnected entries; recovered monitors are appended, so those numbers may differ from Windows Display Settings.

Windows uses [Fit](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/ne-shobjidl_core-desktop_wallpaper_position) (`DWPOS_FIT`) to preserve proportions without cropping. `wallpaper.html` uses four columns on landscape monitors and a 2x2 grid on portrait monitors.

PowerShell works directly without `just`:

```powershell
.\set-wallpaper.ps1 -List
.\set-wallpaper.ps1              # Apply dark to every connected monitor
.\set-wallpaper.ps1 -Theme light
```

Desktop images are copied to content-addressed files in `%LOCALAPPDATA%\DeliberatePracticeWallpaper\desktop`, so moving the repository or removing a task worktree does not break installed wallpapers. The lock screen uses the primary monitor's resolution (falling back to `2560x1440` if missing), keeps a content-addressed copy in `%LOCALAPPDATA%\DeliberatePracticeWallpaper`, and calls the [Windows lock-screen API](https://learn.microsoft.com/en-us/uwp/api/windows.system.userprofile.lockscreen.setimagefileasync) through 64-bit Windows PowerShell with no administrator rights required.

## Automatic re-apply at logon

```powershell
just autostart            # Register dark theme task (or: just autostart light)
just autostart-status     # Check task state, triggers, and last result
just disable-autostart    # Remove the scheduled task
```

`register-wallpaper-task.ps1` stages a self-contained copy of the scripts, font, and theme PNGs in `%LOCALAPPDATA%\DeliberatePracticeWallpaper\app`, so moving the repository or removing a worktree does not break scheduled runs. It registers a least-privilege Windows Scheduled Task (`DeliberatePracticeWallpaper`) running headlessly via `conhost.exe --headless` after logon (and after session unlock if non-admin registration allows that trigger; otherwise logon only with a warning).

## Development and license

Run the simulated multi-monitor and discovery regression suites without changing your desktop (rendering checks require Edge or Chrome):

```powershell
just test
powershell.exe -NoProfile -File .\tests\test-wallpaper.ps1
```

`tests/test-wallpaper.ps1` covers both themes, portrait and landscape resolutions, disconnected and blank IDs, repeat installations, missing or wrongly sized renders, and silent-failure read-back checks. It first runs `tests/test-monitor-discovery.ps1`, which exercises `ReadMonitors` against simulated COM failures including `E_FAIL` stale paths, blank or missing active IDs, rejected rectangles, and duplicate device IDs.

To regenerate `assets/readme/how-it-works-{light,dark}.svg` after editing `assets/readme/source/how-it-works.json`, run Archify `finalize workflow` with `--repo-root . --quality showcase --json` into a temporary HTML file and export both `light` and `dark` SVGs with `export-svg.mjs`.

This repository does not currently include a `LICENSE` file.
