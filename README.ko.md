<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/hero-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="./assets/readme/hero-light.svg">
    <img src="./assets/readme/hero-light.svg" width="100%" alt="wallpaper-deliberate-practice: Windows 모니터 네이티브 해상도 배경화면 생성 및 적용 도구">
  </picture>
</p>

<p align="center"><a href="./README.md">English</a> · <strong>한국어</strong></p>

`wallpaper-deliberate-practice`는 의식적 연습(deliberate practice) 네 가지 원칙을 담은 미니멀 HTML/CSS 배경화면을 Windows에 연결된 각 모니터의 실제 물리 픽셀 해상도로 렌더링하고, 바탕화면과 잠금 화면에 적용합니다. 디자인 원본은 `wallpaper.html`이며 Inter 폰트(`fonts/Inter-latin.woff2`)가 함께 들어 있습니다.

## 동작 방식

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/how-it-works-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="./assets/readme/how-it-works-light.svg">
    <img src="./assets/readme/how-it-works-light.svg" width="100%" alt="wallpaper.html, 모니터 탐색, Edge/Chrome 헤드리스 렌더링, SHA-256 캐시, 적용 후 재확인 흐름">
  </picture>
</p>

`set-wallpaper.ps1`은 Windows의 `IDesktopWallpaper` COM 인터페이스와 `EnumDisplayMonitors`로 연결된 디스플레이를 찾고, 빈 ID나 `E_FAIL`을 반환하는 오래된 장치 경로를 건너뜁니다. 해상도에 맞는 PNG가 없거나 크기가 다르면 `render-wallpaper.ps1`이 헤드리스 Microsoft Edge 또는 Google Chrome으로 `wallpaper.html?theme=<dark|light>`를 렌더링하고 픽셀 크기를 검사합니다. 준비된 이미지는 SHA-256 파일명으로 `%LOCALAPPDATA%\DeliberatePracticeWallpaper`에 복사한 뒤 `DWPOS_FIT`과 WinRT 잠금 화면 API로 적용하고, 마지막에 Windows에서 설정값을 다시 읽어 실제로 반영되었는지 확인합니다.

## 빠른 시작

Windows와 Microsoft Edge 또는 Google Chrome이 필요합니다. `just`로 바로 실행하거나 `just --choose`로 명령을 고를 수 있습니다.

```powershell
just install
just light
just --choose
```

`just install`은 연결된 모든 모니터와 잠금 화면에 다크 테마를 적용하며, `just light`는 라이트 테마를 적용합니다.

## 배경화면 생성

바탕화면을 바꾸지 않고 `wallpaper.html` 옆에 다크·라이트 PNG를 생성할 수 있습니다.

```powershell
just generate                   # Dark and light at 2560x1600 (16:10)
just generate 2880 1800          # Dark and light at another resolution
just generate 2560 1600 dark     # Dark only
```

렌더러는 원본 옆에 `deliberate-practice-<theme>-<width>x<height>.png`를 만들고, 기존 파일을 덮어쓰기 전에 PNG 크기를 검사합니다. 브라우저의 [헤드리스 스크린샷 모드](https://developer.chrome.com/docs/automation-and-testing/headless-cli)를 별도 임시 프로필로 실행하므로 평소 쓰는 브라우저 프로필은 건드리지 않습니다.

렌더러를 직접 호출하거나 브라우저 실행 파일 경로를 지정할 수도 있습니다.

```powershell
.\render-wallpaper.ps1 -Width 2560 -Height 1600 -Theme both
.\render-wallpaper.ps1 -BrowserPath 'C:\Program Files\Google\Chrome\Application\chrome.exe'
```

## 배경화면 적용

```powershell
just install        # Apply dark to the desktop and lock screen
just light          # Apply light to the desktop and lock screen
just wallpaper      # Apply only the desktop wallpaper
just lock-screen    # Apply only the lock-screen image
just monitors       # List monitor resolutions and current wallpaper files
just                # Show all commands
```

`just wallpaper`와 `just install`은 세로 회전과 모니터별 배율 혼합 환경을 포함해 연결된 모든 모니터의 실제 물리 픽셀 해상도를 읽습니다. 각 모니터에 크기가 정확히 맞는 이미지를 배정하며, 없거나 크기가 틀린 이미지는 바탕화면을 바꾸기 전에 먼저 다시 렌더링합니다. 연결이 끊어진 모니터의 기존 설정은 유지하므로, 다시 연결하거나 회전한 뒤에 명령을 한 번 더 실행하면 됩니다.

도킹 해제나 재연결 뒤에 Windows가 남긴 오래된 장치 ID는 `E_FAIL`을 반환하므로 건너뜁니다. Wallpaper API가 활성 모니터의 ID를 비워 두거나 영역 조회를 거부하면, `set-wallpaper.ps1`이 `EnumDisplayMonitors`와 `EnumDisplayDevices`로 전체 장치 ID와 물리 크기를 복구합니다. 같은 모델의 모니터 여러 대도 서로 다른 대상으로 취급합니다. `just monitors`가 출력하는 숫자는 저장된 비연결 항목을 포함한 0 기반 탐색 인덱스이며 복구된 모니터는 뒤에 붙으므로, Windows 디스플레이 설정의 번호와 다를 수 있습니다.

Windows에는 비율을 유지하고 잘라내지 않는 [Fit](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/ne-shobjidl_core-desktop_wallpaper_position)(`DWPOS_FIT`) 방식을 지정합니다. `wallpaper.html`은 가로 모니터에서 4열, 세로 모니터에서 2x2 격자로 배치됩니다.

`just` 없이 PowerShell에서 직접 실행할 수도 있습니다.

```powershell
.\set-wallpaper.ps1 -List
.\set-wallpaper.ps1              # Apply dark to every connected monitor
.\set-wallpaper.ps1 -Theme light
```

바탕화면 이미지는 `%LOCALAPPDATA%\DeliberatePracticeWallpaper\desktop`에 내용 해시 기반 파일명으로 복사하므로, 저장소를 옮기거나 작업 worktree를 지워도 배경화면이 깨지지 않습니다. 잠금 화면은 주 모니터 해상도 이미지를 쓰며(없으면 `2560x1440` 사용), `%LOCALAPPDATA%\DeliberatePracticeWallpaper`에 사본을 두고 관리자 권한 없이 64비트 Windows PowerShell로 [Windows 잠금 화면 API](https://learn.microsoft.com/en-us/uwp/api/windows.system.userprofile.lockscreen.setimagefileasync)를 호출합니다.

## 개발 및 라이선스

실제 바탕화면을 바꾸지 않고 다중 모니터 설치와 탐색 회귀 테스트를 실행할 수 있습니다. 렌더링 검증에는 Edge 또는 Chrome이 필요합니다.

```powershell
just test
powershell.exe -NoProfile -File .\tests\test-wallpaper.ps1
```

`tests/test-wallpaper.ps1`은 두 테마, 가로·세로 해상도, 비연결·빈 ID, 반복 실행, 누락·크기 불일치 렌더링, 반영 실패 재확인 검사를 수행합니다. 먼저 `tests/test-monitor-discovery.ps1`을 실행해 `E_FAIL` 오래된 경로, 빈 ID, 활성 ID 누락, 영역 거부, 중복 장치 ID 같은 모의 COM 실패 상황에서 `ReadMonitors` 동작을 검증합니다.

`assets/readme/source/how-it-works.json`을 수정한 뒤 `assets/readme/how-it-works-{light,dark}.svg`를 다시 만들려면 Archify `finalize workflow`를 `--repo-root . --quality showcase --json`과 임시 HTML 출력 경로로 실행한 다음 `export-svg.mjs`로 `light`, `dark` SVG를 각각 내보냅니다.

이 저장소에는 현재 `LICENSE` 파일이 없습니다.
