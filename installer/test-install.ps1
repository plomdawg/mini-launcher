# Silent install/uninstall check for the per-user setup.exe (run by release.yml;
# also usable by hand on a test machine, where it installs and uninstalls for the
# current user and leaves any existing config/logs in place).
#   pwsh installer/test-install.ps1 -Setup <setup.exe> -Version <x.y.z>
param(
    [Parameter(Mandatory)][string]$Setup,
    [Parameter(Mandatory)][string]$Version
)
$ErrorActionPreference = 'Stop'

$dir = Join-Path $env:LOCALAPPDATA 'Programs\Mini Launcher'
$tray = Join-Path $dir 'mini-launcher-tray.exe'
$shortcut = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Mini Launcher.lnk'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{2CF94C44-B086-4260-A67B-B6EEFF027C09}_is1'
$files = 'mini-launcher-tray.exe', 'mini-launcher.exe', 'LICENSE.txt', 'DepartureMono-OFL.txt',
    'driver\CH341SER.INF', 'driver\CH341SER.CAT', 'driver\CH341S64.sys'
# The bundled CH340 driver, and where pnputil puts it (the readerdriver task is on by default on a PC without it).
$bundledSys = Join-Path $PSScriptRoot 'drivers\ch341ser\CH341S64.sys'
$storeSys = Join-Path $env:SystemRoot 'System32\DriverStore\FileRepository\ch341ser.inf_*\CH341S64.sys'
# User data lives outside the install dir and must survive uninstall.
$userFiles = @(
    (Join-Path $env:APPDATA 'mini-launcher\config\config.toml'),
    (Join-Path $env:LOCALAPPDATA 'mini-launcher\logs\install-test.log')
)

function Check([bool]$ok, [string]$what) {
    if (-not $ok) { throw "FAILED: $what" }
    Write-Host "ok: $what"
}
function RunValue { (Get-ItemProperty $runKey -ErrorAction SilentlyContinue).'Mini Launcher' }
function SetRunValue([string]$value) {
    if ([string]::IsNullOrEmpty($value)) { Remove-ItemProperty $runKey 'Mini Launcher' -ErrorAction SilentlyContinue }
    else { New-ItemProperty $runKey 'Mini Launcher' -Value $value -Force | Out-Null }
}
function Invoke([string]$exe, [string[]]$arguments) {
    $p = Start-Process $exe -ArgumentList $arguments -Wait -PassThru
    Check ($p.ExitCode -eq 0) "$(Split-Path $exe -Leaf) $arguments exited with $($p.ExitCode)"
}

# Uninstall, then wait for the files, the uninstall entry and (unless it should
# survive) the Run value to go: the uninstaller re-launches itself from %TEMP%.
function Uninstall([string]$log, [bool]$keepRunValue) {
    Invoke (Join-Path $dir 'unins000.exe') '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$log"
    for ($i = 0; $i -lt 30; $i++) {
        if (-not (Test-Path $dir) -and -not (Test-Path $uninstallKey) -and
            ($keepRunValue -or $null -eq (RunValue))) { break }
        Start-Sleep -Seconds 1
    }
    Check (-not (Test-Path $dir)) 'install dir removed'
    Check (-not (Test-Path $shortcut)) 'Start menu shortcut removed'
    Check (-not (Test-Path $uninstallKey)) 'uninstall entry removed'
}

$quiet = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
$trayValue = "`"$tray`""
# Restored at the end, for runs by hand.
$savedRunValue = RunValue
SetRunValue $null

$created = @()
foreach ($f in $userFiles) {
    if (-not (Test-Path $f)) {
        New-Item -ItemType File -Force $f -Value 'user data' | Out-Null
        $created += $f
    }
}
$userHashes = $userFiles | ForEach-Object { (Get-FileHash $_).Hash }
Check (-not (Test-Path $dir)) "not installed yet at $dir"

# 1. Install without the start-at-login task.
Invoke $Setup ($quiet + '/MERGETASKS=!autostart', '/LOG=install-notask.log')
foreach ($f in $files) { Check (Test-Path (Join-Path $dir $f)) "installed $f" }
Check ($null -eq (RunValue)) 'no Run value without the autostart task'
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
Check ((Test-Path $shortcut) -and $lnk.TargetPath -eq $tray) "Start menu shortcut -> $($lnk.TargetPath)"
$entry = Get-ItemProperty $uninstallKey
Check ($entry.DisplayVersion -eq $Version) "HKCU uninstall entry, version $($entry.DisplayVersion)"
Select-String -Path install-notask.log -Pattern 'CH340|pnputil|Tasks' | ForEach-Object { Write-Host "  log: $($_.Line)" }
$want = [version](Get-Item $bundledSys).VersionInfo.FileVersionRaw
$have = @(Get-Item $storeSys -ErrorAction SilentlyContinue | ForEach-Object { $_.VersionInfo.FileVersionRaw })
Check (@($have | Where-Object { $_ -ge $want }).Count -gt 0) "CH340 driver $want in the driver store (found: $($have -join ', '))"

# 2. Reinstall over it with the task: same Run value core::autostart writes for the tray.
Invoke $Setup ($quiet + '/TASKS=autostart', '/LOG=install-task.log')
Check ((RunValue) -eq $trayValue) "Run value = $(RunValue)"

# 3. Upgrades follow the current start-at-login state: kept while on ...
Invoke $Setup ($quiet + '/LOG=upgrade-on.log')
# The driver from step 1 is now current: shown as installed, with its INF package version.
$pkg = ((Get-Content (Join-Path $PSScriptRoot 'drivers\ch341ser\CH341SER.INF') | Where-Object { $_ -match '^DriverVer' }) -split ',')[-1].Trim()
Check ([bool](Select-String -Path upgrade-on.log -SimpleMatch "CH340 driver already installed: $pkg")) "setup sees driver $pkg as installed"
Check ((RunValue) -eq $trayValue) "upgrade keeps start at login on: $(RunValue)"
# ... turned off when the task is unticked ...
Invoke $Setup ($quiet + '/MERGETASKS=!autostart', '/LOG=upgrade-untick.log')
Check ($null -eq (RunValue)) 'unticking the task on upgrade removes the Run value'
# ... and not turned back on once off (as after unticking it in the tray).
Invoke $Setup ($quiet + '/LOG=upgrade-off.log')
Check ($null -eq (RunValue)) 'upgrade keeps start at login off'

# 4. Upgrading over a running tray app closes it and starts the new one. Waits for
# setup.exe only: Start-Process -Wait would also wait for the started tray.
function Trays { @(Get-Process mini-launcher-tray -ErrorAction SilentlyContinue | Where-Object Path -eq $tray) }
$old = Start-Process $tray -PassThru
Start-Sleep 3
$p = Start-Process $Setup -ArgumentList ($quiet + '/LOG=upgrade-running.log') -PassThru
$null = $p.Handle  # keeps ExitCode readable after exit
$p.WaitForExit()
Check ($p.ExitCode -eq 0) "upgrade over the running app exited with $($p.ExitCode)"
Check $old.HasExited 'upgrade closed the running tray app'
for ($i = 0; $i -lt 20 -and (Trays).Count -eq 0; $i++) { Start-Sleep -Milliseconds 500 }
$new = Trays
Check ($new.Count -eq 1 -and $new[0].Id -ne $old.Id) 'upgrade started the tray app again'
Start-Sleep 3

# 5. Uninstall closes the running tray app (and doesn't restart it) and removes a
# CLI-style Run value (`autostart enable`) for this install.
SetRunValue "`"$(Join-Path $dir 'mini-launcher.exe')`" run"
Uninstall 'uninstall.log' $false
Check ($new[0].HasExited -and (Trays).Count -eq 0) 'uninstall closed the tray app'
Check ($null -eq (RunValue)) 'CLI-style Run value removed'

# 6. ... but leaves one that starts another copy (a sibling dir must not match).
Invoke $Setup ($quiet + '/MERGETASKS=!autostart', '/LOG=install-again.log')
$foreign = "`"${dir}2\mini-launcher-tray.exe`""
SetRunValue $foreign
Uninstall 'uninstall-foreign.log' $true
Check ((RunValue) -eq $foreign) "Run value for another copy kept: $(RunValue)"

SetRunValue $savedRunValue
for ($i = 0; $i -lt $userFiles.Count; $i++) {
    Check ((Test-Path $userFiles[$i]) -and (Get-FileHash $userFiles[$i]).Hash -eq $userHashes[$i]) "kept $($userFiles[$i])"
}
$created | Remove-Item
