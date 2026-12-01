; Mini Launcher per-user installer (Inno Setup 6). No admin rights: installs to
; %LOCALAPPDATA%\Programs\Mini Launcher and writes only to HKCU. The one exception
; is the optional reader driver task, which asks for admin (UAC) just to run
; pnputil on the bundled CH340 driver.
;
; Build (see .github/workflows/release.yml):
;   ISCC.exe /DAppVersion=<cargo version> /DPayloadDir=<dir with both exes> /O<out dir> installer\mini-launcher.iss
; Relative paths below are relative to this file.

#define AppName "Mini Launcher"
#ifndef AppVersion
  #error Pass /DAppVersion=<version> (the [workspace.package] version in app/Cargo.toml)
#endif
#ifndef PayloadDir
  #define PayloadDir "..\app\target\dist"
#endif
#define TrayExe "mini-launcher-tray.exe"
#define RepoUrl "https://github.com/plomdawg/mini-launcher"
; Must match mini_launcher_core::autostart::VALUE_NAME.
#define RunKey "Software\Microsoft\Windows\CurrentVersion\Run"
#define RunValue "Mini Launcher"
; Must match mini_launcher_core::instance::NAME and QUIT_EVENT.
#define AppMutex "Local\mini-launcher"
#define QuitEvent "Local\mini-launcher-quit"
; WCH's signed CH340 driver package (see drivers\ch341ser\README.md). Offered when
; the installed CH341S64.SYS is missing or older than the bundled one.
#define DriverDir "drivers\ch341ser"
#define DriverSys "CH341S64.sys"
#define DriverVersion GetVersionNumbersString(AddBackslash(SourcePath) + DriverDir + "\" + DriverSys)
#if DriverVersion == ""
  #error Could not read the file version of drivers\ch341ser\CH341S64.sys
#endif
; The package version users see (INF DriverVer "mm/dd/yyyy, x.y.z.w"); the .sys file
; version above can differ (4.0.2025.2 in package 4.0.2026.02).
#define DriverVer ReadIni(AddBackslash(SourcePath) + DriverDir + "\CH341SER.INF", "Version", "DriverVer", "")
#define DriverPackageVersion Trim(Copy(DriverVer, Pos(",", DriverVer) + 1, 100))
#if DriverPackageVersion == "" || Pos(",", DriverVer) == 0
  #error Could not read DriverVer from drivers\ch341ser\CH341SER.INF
#endif

[Setup]
; Never change AppId: it identifies the install for upgrades and uninstall.
AppId={{2CF94C44-B086-4260-A67B-B6EEFF027C09}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=plomdawg
AppPublisherURL={#RepoUrl}
AppSupportURL={#RepoUrl}/issues
AppUpdatesURL={#RepoUrl}/releases
AppCopyright=Copyright (C) 2026 plomdawg and Mini Launcher contributors
; Per-user only; no PrivilegesRequiredOverridesAllowed. Setup itself never runs as
; admin; only the reader driver tasks elevate pnputil.
PrivilegesRequired=lowest
DefaultDirName={autopf}\{#AppName}
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
; Named mutex held by a running tray app or `mini-launcher run`. Setup and the
; uninstaller first ask a running tray app to quit (CloseRunningApp below); if it is
; still running after that, they ask the user to quit it.
AppMutex={#AppMutex}
SetupIconFile=..\app\assets\icon\mini-launcher.ico
UninstallDisplayIcon={app}\{#TrayExe}
UninstallDisplayName={#AppName}
OutputBaseFilename=mini-launcher-{#AppVersion}-windows-x86_64-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Don't restore the task choice from the last install: on an upgrade the code below
; ticks "autostart" only if start at login is currently on (the tray toggle wins).
UsePreviousTasks=no

[Tasks]
Name: "autostart"; Description: "Start {#AppName} when I sign in"
; At most one of these is listed, only when the PC needs it. Needs admin: Windows
; asks once, after the files.
Name: "readerdriver"; Description: "Install the reader's USB driver (CH340, version {#DriverPackageVersion}; asks for admin)"; Check: ReaderDriverMissing
Name: "readerdriverupdate"; Description: "Update the reader's USB driver to version {#DriverPackageVersion} (an older version is installed; asks for admin)"; Check: ReaderDriverOutdated

[Files]
Source: "{#PayloadDir}\{#TrayExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#PayloadDir}\mini-launcher.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion
; The settings window embeds Departure Mono; the OFL travels with it.
Source: "..\app\assets\fonts\DepartureMono-OFL.txt"; DestDir: "{app}"; Flags: ignoreversion
; Always copied, so the driver can also be installed later by hand (right-click the
; .INF > Install). Removed on uninstall; the installed driver stays (other devices
; may use it).
Source: "{#DriverDir}\*"; Excludes: "README.md"; DestDir: "{app}\driver"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#TrayExe}"

[Registry]
; Same value the tray's "Start at login" writes (core::autostart::enable(tray exe, &[])):
; the quoted exe path, no arguments. Removed on uninstall by the [Code] below.
Root: HKCU; Subkey: "{#RunKey}"; ValueType: string; ValueName: "{#RunValue}"; ValueData: """{app}\{#TrayExe}"""; Tasks: autostart

[Run]
Filename: "{app}\{#TrayExe}"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent; Check: not ClosedRunningApp
; Setup closed the running tray app: start the new one (silent installs too).
Filename: "{app}\{#TrayExe}"; Flags: nowait; Check: ClosedRunningApp

[Code]
// True if the start-at-login value starts a program from Dir (written by the task
// above, the tray's checkbox or `autostart enable`, with or without arguments).
// A value pointing at another copy doesn't count.
function RunValueInDir(Dir: String): Boolean;
var
  Command: String;
begin
  Result := (Dir <> '') and
    RegQueryStringValue(HKCU, '{#RunKey}', '{#RunValue}', Command) and
    (Pos(Lowercase('"' + AddBackslash(Dir)), Lowercase(Command)) = 1);
end;

// True if /TASKS= or /MERGETASKS= on the command line decides the autostart task.
function AutostartFromCommandLine(): Boolean;
var
  I: Integer;
  Param: String;
begin
  Result := False;
  for I := 1 to ParamCount do begin
    Param := Lowercase(ParamStr(I));
    if (Pos('/tasks=', Param) = 1) or
       ((Pos('/mergetasks=', Param) = 1) and (Pos('autostart', Param) > 0)) then
      Result := True;
  end;
end;

var
  TasksDefaulted: Boolean;

// Upgrade: default the task to the current state, so re-running setup doesn't turn
// start at login back on after the user turned it off in the tray. Runs for
// silent installs too (they still step through the pages).
procedure CurPageChanged(CurPageID: Integer);
begin
  if (CurPageID = wpSelectTasks) and not TasksDefaulted then begin
    TasksDefaulted := True;
    if (WizardForm.PrevAppDir <> '') and not AutostartFromCommandLine() and
       not RunValueInDir(WizardForm.PrevAppDir) then
      WizardSelectTasks('!autostart');
  end;
end;

const
  EVENT_MODIFY_STATE = 2;

function OpenEvent(DesiredAccess: DWORD; InheritHandle: Integer; Name: String): THandle;
  external 'OpenEventW@kernel32.dll stdcall';
function SetEvent(Handle_: THandle): BOOL;
  external 'SetEvent@kernel32.dll stdcall';
function CloseHandle(Handle_: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';

var
  ClosedApp, InstallDone: Boolean;
  PrevTrayExe: String;

// Asks a running tray app to quit (it listens on QuitEvent) and waits up to 10 s.
// The request repeats while waiting: the app does not quit while its Settings
// window is open (it may hold unsaved edits), but does once that is closed.
// True if it was running and has exited. `mini-launcher run` and older tray
// versions don't listen: the AppMutex prompt handles those.
function CloseRunningApp(): Boolean;
var
  QuitEvt: THandle;
  I: Integer;
begin
  Result := False;
  if not CheckForMutexes('{#AppMutex}') then
    Exit;
  QuitEvt := OpenEvent(EVENT_MODIFY_STATE, 0, '{#QuitEvent}');
  if QuitEvt = 0 then begin
    Log('Mini Launcher is running but does not listen for quit requests');
    Exit;
  end;
  Log('Asking the running Mini Launcher to quit');
  I := 0;
  while (I < 40) and not Result do begin
    SetEvent(QuitEvt);
    Sleep(250);
    Result := not CheckForMutexes('{#AppMutex}');
    I := I + 1;
  end;
  CloseHandle(QuitEvt);
  if Result then begin
    // The mutex goes just before the process ends: let it release its exe.
    Sleep(1000);
    Log('Mini Launcher quit');
  end
  else
    Log('Mini Launcher is still running (Settings open?)');
end;

// Runs before the AppMutex check, so that only prompts if this didn't work.
function InitializeSetup(): Boolean;
var
  Dir: String;
begin
  // The uninstall key of a previous install (AppId + '_is1').
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{2CF94C44-B086-4260-A67B-B6EEFF027C09}_is1',
     'InstallLocation', Dir) and (Dir <> '') then
    PrevTrayExe := AddBackslash(Dir) + '{#TrayExe}';
  ClosedApp := CloseRunningApp();
  Result := True;
end;

// [Run] check: start the app after install only if setup closed it.
function ClosedRunningApp(): Boolean;
begin
  Result := ClosedApp;
end;

// Setup closed the app but then didn't install (cancelled): start it again.
procedure DeinitializeSetup();
var
  ResultCode: Integer;
begin
  if ClosedApp and not InstallDone and (PrevTrayExe <> '') and FileExists(PrevTrayExe) then
    Exec(PrevTrayExe, '', '', SW_SHOWNORMAL, ewNoWait, ResultCode);
end;

// True if FileName exists and its version is at least the bundled driver's.
function UpToDate(const FileName: String): Boolean;
var
  Installed, Bundled: Int64;
begin
  Result := GetPackedVersion(FileName, Installed);
  if Result then begin
    Bundled := PackVersionComponents({#StringChange(DriverVersion, ".", ", ")});
    Result := ComparePackedVersion(Installed, Bundled) >= 0;
  end;
end;

const
  DRIVER_UNKNOWN = 0;
  DRIVER_CURRENT = 1;
  DRIVER_MISSING = 2;
  DRIVER_OUTDATED = 3;

var
  DriverStateCache: Integer;

// Checks the CH340 driver in use (System32\drivers) and in the driver store (where
// pnputil puts it when no reader is plugged in; Windows installs it from there when
// one is). Current if any copy is the bundled version or newer; outdated if only
// older copies exist; missing if there are none. Computed once.
function DriverState(): Integer;
var
  Store, Sys: String;
  Find: TFindRec;
  Found: Boolean;
  Version: Int64;
begin
  if DriverStateCache = DRIVER_UNKNOWN then begin
    Sys := ExpandConstant('{sys}\drivers\{#DriverSys}');
    Found := GetPackedVersion(Sys, Version);
    if UpToDate(Sys) then
      DriverStateCache := DRIVER_CURRENT;
    Store := ExpandConstant('{sys}\DriverStore\FileRepository\');
    if (DriverStateCache = DRIVER_UNKNOWN) and FindFirst(Store + 'ch341ser.inf_*', Find) then
      try
        repeat
          Sys := Store + Find.Name + '\{#DriverSys}';
          if GetPackedVersion(Sys, Version) then
            Found := True;
          if UpToDate(Sys) then
            DriverStateCache := DRIVER_CURRENT;
        until (DriverStateCache <> DRIVER_UNKNOWN) or not FindNext(Find);
      finally
        FindClose(Find);
      end;
    if DriverStateCache = DRIVER_CURRENT then
      Log('CH340 driver {#DriverVersion} or newer already installed')
    else if Found then begin
      DriverStateCache := DRIVER_OUTDATED;
      Log('Only CH340 drivers older than {#DriverVersion} installed');
    end
    else begin
      DriverStateCache := DRIVER_MISSING;
      Log('No CH340 driver installed');
    end;
  end;
  Result := DriverStateCache;
end;

// Task checks.
function ReaderDriverMissing(): Boolean;
begin
  Result := DriverState() = DRIVER_MISSING;
end;

function ReaderDriverOutdated(): Boolean;
begin
  Result := DriverState() = DRIVER_OUTDATED;
end;

const
  ERROR_CANCELLED = 1223;
  // pnputil: added to the driver store, no plugged-in device needed updating.
  ERROR_NO_MORE_ITEMS = 259;
  ERROR_SUCCESS_REBOOT_REQUIRED = 3010;
  Para = #13#10#13#10;

// Adds the bundled driver to the driver store and installs it on any plugged-in
// CH340. Elevates just pnputil (one UAC prompt). Never fails the install: the app
// works once the driver is there, so on failure say how to install it by hand.
procedure InstallReaderDriver();
var
  Args, Params: String;
  Code: Integer;
  Started: Boolean;
begin
  Args := ' /add-driver "' + ExpandConstant('{app}\driver\CH341SER.INF') + '" /install';
  // Only the 64-bit pnputil can install drivers on 64-bit Windows, and Setup is
  // 32-bit. Neither path works for it on every PC: with a real UAC prompt the
  // elevated process is started by a 64-bit service, which has no Sysnative (error
  // 3, path not found), while a 32-bit caller can't see System32\pnputil.exe at all
  // (error 2). So elevate cmd.exe, which exists in both views, and let it pick:
  // Sysnative if cmd turned out 32-bit, else System32. Its exit code is pnputil's.
  Params := '/d /s /c "if exist "%SystemRoot%\Sysnative\pnputil.exe" ' +
    '("%SystemRoot%\Sysnative\pnputil.exe"' + Args + ') ' +
    'else ("%SystemRoot%\System32\pnputil.exe"' + Args + ')"';
  Log('Running cmd.exe ' + Params);
  Started := ShellExec('runas', ExpandConstant('{cmd}'), Params, '', SW_HIDE,
                       ewWaitUntilTerminated, Code);
  if not Started then begin
    Log(Format('Could not start cmd.exe for pnputil: %d %s', [Code, SysErrorMessage(Code)]));
    if Code <> ERROR_CANCELLED then
      SuppressibleMsgBox('Could not install the reader''s USB driver: ' + SysErrorMessage(Code) +
        Para + 'To install it later, right-click CH341SER.INF in ' +
        ExpandConstant('{app}\driver') + ' and choose Install.', mbError, MB_OK, IDOK)
    else
      SuppressibleMsgBox('The reader''s USB driver was not installed.' + Para +
        'To install it later, right-click CH341SER.INF in ' + ExpandConstant('{app}\driver') +
        ' and choose Install, or run this setup again.', mbInformation, MB_OK, IDOK);
  end
  else if (Code = 0) or (Code = ERROR_NO_MORE_ITEMS) or (Code = ERROR_SUCCESS_REBOOT_REQUIRED) then
    Log(Format('pnputil exited with %d: driver installed', [Code]))
  else begin
    Log(Format('pnputil failed with %d', [Code]));
    SuppressibleMsgBox(Format('Installing the reader''s USB driver failed (pnputil exit code %d).', [Code]) +
      Para + 'To install it later, right-click CH341SER.INF in ' +
      ExpandConstant('{app}\driver') + ' and choose Install.', mbError, MB_OK, IDOK);
  end;
end;

// After the files: install the reader driver if that task is ticked, and turn
// start at login off if its task is unticked and it starts this install.
procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    InstallDone := True;
  if (CurStep = ssPostInstall) and (WizardIsTaskSelected('readerdriver') or WizardIsTaskSelected('readerdriverupdate')) then
    InstallReaderDriver();
  if (CurStep = ssPostInstall) and not WizardIsTaskSelected('autostart') and
     RunValueInDir(ExpandConstant('{app}')) then
    RegDeleteValue(HKCU, '{#RunKey}', '{#RunValue}');
end;

// Uninstall: remove the start-at-login value if it starts this install, leave one
// that points at another copy. User config and logs are not touched.
// Before its AppMutex check, the uninstaller asks a running tray app to quit too.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usAppMutexCheck then
    CloseRunningApp();
  if (CurUninstallStep = usUninstall) and RunValueInDir(ExpandConstant('{app}')) then
    RegDeleteValue(HKCU, '{#RunKey}', '{#RunValue}');
end;
