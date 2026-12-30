[CmdletBinding()]
param(
    [ValidateSet('dark', 'light')][string]$Theme = 'dark',
    [string]$TaskName = 'DeliberatePracticeWallpaper',
    [string]$AppDirectory = (Join-Path $env:LOCALAPPDATA 'DeliberatePracticeWallpaper\app'),
    [string]$ImageDirectory = (Join-Path $env:LOCALAPPDATA 'DeliberatePracticeWallpaper\desktop'),
    [ValidateRange(0, 300)][int]$LogonDelaySeconds = 10,
    [ValidateRange(0, 300)][int]$UnlockDelaySeconds = 5,
    [switch]$Unregister,
    [switch]$Status,
    [string]$ExportXmlPath
)

$ErrorActionPreference = 'Stop'

if ($Status) {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $task) {
        Write-Output "Task '$TaskName': Not registered"
        return
    }
    $info = Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction SilentlyContinue
    $triggers = @($task.Triggers | ForEach-Object {
        $type = $_.CimClass.CimClassName
        if ($type -eq 'MSFT_TaskSessionStateChangeTrigger') {
            "$type($($_.StateChange), delay=$($_.Delay))"
        } else {
            "$type(delay=$($_.Delay))"
        }
    }) -join ', '
    $actions = @($task.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' | '
    Write-Output "Task '$TaskName': $($task.State)"
    Write-Output "Triggers: $triggers"
    Write-Output "Action: $actions"
    if ($info) {
        Write-Output "LastRunTime: $($info.LastRunTime)"
        Write-Output "LastTaskResult: $($info.LastTaskResult)"
    }
    return
}

if ($Unregister) {
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $existing) {
        Write-Output "Task '$TaskName' is not registered."
        return
    }
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Output "Unregistered task '$TaskName'."
    return
}

$AppDirectory = [System.IO.Path]::GetFullPath($AppDirectory)
$ImageDirectory = [System.IO.Path]::GetFullPath($ImageDirectory)

# Stage a self-contained copy outside the repository/worktree so future moves or
# worktree cleanup cannot break scheduled runs.
$stagedFonts = Join-Path $AppDirectory 'fonts'
New-Item -ItemType Directory -Path $stagedFonts -Force | Out-Null
foreach ($fileName in @('set-wallpaper.ps1', 'render-wallpaper.ps1', 'wallpaper.html')) {
    $sourceFile = Join-Path $PSScriptRoot $fileName
    if (-not (Test-Path -LiteralPath $sourceFile -PathType Leaf)) {
        throw "Required file missing: $sourceFile"
    }
    Copy-Item -LiteralPath $sourceFile -Destination (Join-Path $AppDirectory $fileName) -Force
}
$sourceFont = Join-Path $PSScriptRoot 'fonts\Inter-latin.woff2'
if (-not (Test-Path -LiteralPath $sourceFont -PathType Leaf)) {
    throw "Required font missing: $sourceFont"
}
Copy-Item -LiteralPath $sourceFont -Destination (Join-Path $stagedFonts 'Inter-latin.woff2') -Force

$themeImages = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter "deliberate-practice-$Theme-*.png" -File)
foreach ($imageFile in $themeImages) {
    Copy-Item -LiteralPath $imageFile.FullName -Destination (Join-Path $AppDirectory $imageFile.Name) -Force
}

$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$conhostPath = Join-Path $env:SystemRoot 'System32\conhost.exe'
$stagedScript = Join-Path $AppDirectory 'set-wallpaper.ps1'
$arguments = '--headless powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Theme {1} -Dir "{2}" -ImageDirectory "{3}"' -f $stagedScript, $Theme, $AppDirectory, $ImageDirectory

function New-TaskXml([bool]$IncludeUnlockTrigger) {
    $escUser = [System.Security.SecurityElement]::Escape($currentUser)
    $escCommand = [System.Security.SecurityElement]::Escape($conhostPath)
    $escArguments = [System.Security.SecurityElement]::Escape($arguments)
    $escWorkDir = [System.Security.SecurityElement]::Escape($AppDirectory)
    $logonDelay = if ($LogonDelaySeconds -gt 0) { "`r`n      <Delay>PT${LogonDelaySeconds}S</Delay>" } else { '' }
    $unlockTrigger = ''
    if ($IncludeUnlockTrigger) {
        $unlockDelay = if ($UnlockDelaySeconds -gt 0) { "`r`n      <Delay>PT${UnlockDelaySeconds}S</Delay>" } else { '' }
        $unlockTrigger = @"

    <SessionStateChangeTrigger>
      <Enabled>true</Enabled>
      <UserId>$escUser</UserId>
      <StateChange>SessionUnlock</StateChange>$unlockDelay
    </SessionStateChangeTrigger>
"@
    }
    return @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Author>$escUser</Author>
    <Description>Re-apply Deliberate Practice multi-monitor wallpapers after logon.</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$escUser</UserId>$logonDelay
    </LogonTrigger>$unlockTrigger
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$escUser</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT2M</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$escCommand</Command>
      <Arguments>$escArguments</Arguments>
      <WorkingDirectory>$escWorkDir</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@
}

$xmlWithUnlock = New-TaskXml -IncludeUnlockTrigger $true
if ($ExportXmlPath) {
    $ExportXmlPath = [System.IO.Path]::GetFullPath($ExportXmlPath)
    $exportParent = [System.IO.Path]::GetDirectoryName($ExportXmlPath)
    if ($exportParent -and -not (Test-Path -LiteralPath $exportParent)) {
        New-Item -ItemType Directory -Path $exportParent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($ExportXmlPath, $xmlWithUnlock, [System.Text.Encoding]::Unicode)
    Write-Output "Exported task XML to $ExportXmlPath (staged app: $AppDirectory)"
    return
}

$registeredTriggers = 'Logon, SessionUnlock'
try {
    Register-ScheduledTask -TaskName $TaskName -Xml $xmlWithUnlock -Force | Out-Null
} catch {
    $isAccessDenied =
        ($_.Exception -is [UnauthorizedAccessException]) -or
        ($_.CategoryInfo.Category -eq [System.Management.Automation.ErrorCategory]::PermissionDenied) -or
        ($_.Exception.Message -match 'Access is denied|0x80070005')
    if (-not $isAccessDenied) { throw }
    Write-Warning "Session-unlock trigger was rejected without administrator rights ($($_.Exception.Message)). Registering logon trigger only."
    $xmlLogonOnly = New-TaskXml -IncludeUnlockTrigger $false
    Register-ScheduledTask -TaskName $TaskName -Xml $xmlLogonOnly -Force | Out-Null
    $registeredTriggers = 'Logon'
}

Write-Output "Registered task '$TaskName' (theme: $Theme, triggers: $registeredTriggers)"
Write-Output "Staged app: $AppDirectory"
