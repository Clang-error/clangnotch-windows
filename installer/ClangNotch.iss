; ClangNotch for Windows installer. Built by tools\build-installer.ps1, which stages the exe and
; the VC++ runtime it imports in .build-installer\ and passes that folder as Stage.
; Per user, no admin: it goes in %LOCALAPPDATA%\Programs\ClangNotch like the hooks and settings
; the app writes in the user's own folders.

#define AppName "ClangNotch"
#ifndef Arch
  #define Arch "x64"
#endif
; From Sources\ClangNotchWin\AppVersion.swift, through tools\build-installer.ps1.
#ifndef AppVersion
  #error AppVersion comes from tools\build-installer.ps1
#endif
#ifndef Stage
  #define Stage "..\.build-installer"
#endif

[Setup]
AppId={{6B0E5B47-2C1D-4E3B-9C7A-3E8F1D2A5C40}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Clang_error
AppPublisherURL=https://github.com/Clang-error/clangnotch
DefaultDirName={localappdata}\Programs\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
; Unix sockets on Windows came in 10 1803.
MinVersion=10.0.17134
#if Arch == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
OutputBaseFilename={#AppName}-Setup-{#AppVersion}-arm64
#else
; Windows 11 on ARM runs it too, emulated.
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename={#AppName}-Setup-{#AppVersion}
#endif
OutputDir=..\dist
SetupIconFile=ClangNotch.ico
UninstallDisplayIcon={app}\ClangNotch.ico
UninstallDisplayName={#AppName}
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
CloseApplications=no

[Languages]
Name: "korean"; MessagesFile: "compiler:Languages\Korean.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
korean.StartAtLogin=로그인 시 실행
english.StartAtLogin=Open at login

[Tasks]
Name: "startatlogin"; Description: "{cm:StartAtLogin}"

[Files]
Source: "{#Stage}\ClangNotch.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Stage}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "ClangNotch.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "Sounds\*.wav"; DestDir: "{app}\Sounds"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\ClangNotch.exe"; IconFilename: "{app}\ClangNotch.ico"

; The value the app's own 로그인 시 실행 switch reads and writes (LoginItem).
[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "ClangNotch"; \
  ValueData: """{app}\ClangNotch.exe"""; Tasks: startatlogin; Flags: uninsdeletevalue

[Run]
Filename: "{app}\ClangNotch.exe"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
; The app's own update runs this silently: the new copy comes back up.
Filename: "{app}\ClangNotch.exe"; Flags: nowait skipifnotsilent

; The hooks it put in Claude Code, Codex and Antigravity go before the files do.
[UninstallRun]
Filename: "{app}\ClangNotch.exe"; Parameters: "--uninstall"; Flags: waituntilterminated runhidden; RunOnceId: "RemoveHooks"

[UninstallDelete]
Type: filesandordirs; Name: "{localappdata}\ClangNotch"
Type: filesandordirs; Name: "{%USERPROFILE}\.clangnotch"

[Code]
procedure StopApp;
var
  Code: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/f /im ClangNotch.exe', '', SW_HIDE, ewWaitUntilTerminated, Code);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  StopApp;
  Result := '';
end;

function InitializeUninstall(): Boolean;
begin
  StopApp;
  Result := True;
end;
