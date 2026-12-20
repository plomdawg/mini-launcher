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
#define DriverName "WCH CH341SER"
; Placeholders, replaced at runtime with the installed version (and matched to find
; the row): keep them unique among the task descriptions.
; No apostrophes: they are used inside Pascal strings.
#define UpdateCaption "Update the CH340 reader driver"
#define CurrentCaption "CH340 reader driver already installed"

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
; Exactly one of these is listed. Install/update need admin: Windows asks once,
; after the files. "readerdrivercurrent" only informs: it is shown ticked and
; greyed out and does nothing. CurPageChanged fills in the installed version.
Name: "readerdriver"; Description: "Install the reader's USB driver ({#DriverName} {#DriverPackageVersion}; asks for admin)"; Check: ReaderDriverMissing
Name: "readerdriverupdate"; Description: "{#UpdateCaption}"; Check: ReaderDriverOutdated
Name: "readerdrivercurrent"; Description: "{#CurrentCaption}"; Check: ReaderDriverCurrent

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

const
  DRIVER_UNKNOWN = 0;
  DRIVER_CURRENT = 1;
  DRIVER_MISSING = 2;
  DRIVER_OUTDATED = 3;

var
  DriverStateCache: Integer;
  // Highest installed CH340 driver: its package version (INF DriverVer), or the
  // .sys file version when there is no INF next to it.
  InstalledDriverVersion: String;
  // DriverState scratch: whether a copy was found, and the newest one's version.
  DriverFound: Boolean;
  DriverBest: Int64;

// Version to show for an installed copy of the driver: DriverVer from the INF next
// to Sys ("mm/dd/yyyy, x.y.z.w" -> "x.y.z.w"), else the file version of Sys.
function ShownVersion(const Sys: String): String;
var
  DriverVer: String;
begin
  DriverVer := GetIniString('Version', 'DriverVer', '', ExtractFilePath(Sys) + 'ch341ser.inf');
  if Pos(',', DriverVer) > 0 then
    Result := Trim(Copy(DriverVer, Pos(',', DriverVer) + 1, Length(DriverVer)))
  else if not GetVersionNumbersString(Sys, Result) then
    Result := '?';
end;

// Checks the CH340 driver in use (System32\drivers) and in the driver store (where
// pnputil puts it when no reader is plugged in; Windows installs it from there when
// one is). Current if any copy is the bundled version or newer; outdated if only
// older copies exist; missing if there are none. Computed once.
// Notes the driver copy at Sys if it is the newest seen so far. Called last for
// driver store copies, so they win a tie (they have the INF with the package version).
procedure ConsiderDriver(const Sys: String);
var
  Version: Int64;
begin
  if GetPackedVersion(Sys, Version) and
     (not DriverFound or (ComparePackedVersion(Version, DriverBest) >= 0)) then begin
    DriverFound := True;
    DriverBest := Version;
    InstalledDriverVersion := ShownVersion(Sys);
  end;
end;

function DriverState(): Integer;
var
  Store: String;
  Find: TFindRec;
begin
  if DriverStateCache = DRIVER_UNKNOWN then begin
    DriverFound := False;
    ConsiderDriver(ExpandConstant('{sys}\drivers\{#DriverSys}'));
    Store := ExpandConstant('{sys}\DriverStore\FileRepository\');
    if FindFirst(Store + 'ch341ser.inf_*', Find) then
      try
        repeat
          ConsiderDriver(Store + Find.Name + '\{#DriverSys}');
        until not FindNext(Find);
      finally
        FindClose(Find);
      end;
    if not DriverFound then begin
      DriverStateCache := DRIVER_MISSING;
      Log('No CH340 driver installed');
    end
    else if ComparePackedVersion(DriverBest, PackVersionComponents({#StringChange(DriverVersion, ".", ", ")})) >= 0 then begin
      DriverStateCache := DRIVER_CURRENT;
      Log('CH340 driver already installed: ' + InstalledDriverVersion);
    end
    else begin
      DriverStateCache := DRIVER_OUTDATED;
      Log('Older CH340 driver installed: ' + InstalledDriverVersion);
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

function ReaderDriverCurrent(): Boolean;
begin
  Result := DriverState() = DRIVER_CURRENT;
end;

// Tasks page: put the installed driver version in the update / already-installed
// row, and make the already-installed row a ticked, greyed-out note.
procedure ShowInstalledDriver();
var
  I: Integer;
  List: TNewCheckListBox;
begin
  List := WizardForm.TasksList;
  for I := 0 to List.Items.Count - 1 do
    if List.ItemCaption[I] = '{#UpdateCaption}' then
      List.ItemCaption[I] := 'Update the reader''s USB driver ({#DriverName}) from ' +
        InstalledDriverVersion + ' to {#DriverPackageVersion} (asks for admin)'
    else if List.ItemCaption[I] = '{#CurrentCaption}' then begin
      List.ItemCaption[I] := 'Reader''s USB driver already installed: {#DriverName} ' +
        InstalledDriverVersion;
      List.Checked[I] := True;
      List.ItemEnabled[I] := False;
    end;
end;

// Upgrade: default the task to the current state, so re-running setup doesn't turn
// start at login back on after the user turned it off in the tray. Runs for
// silent installs too (they still step through the pages).
procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpSelectTasks then
    ShowInstalledDriver();
  if (CurPageID = wpSelectTasks) and not TasksDefaulted then begin
    TasksDefaulted := True;
    if (WizardForm.PrevAppDir <> '') and not AutostartFromCommandLine() and
       not RunValueInDir(WizardForm.PrevAppDir) then
      WizardSelectTasks('!autostart');
  end;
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
