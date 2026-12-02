; Inno Setup script for the Katha Pustakam Windows installer.
; Build it with scripts\build_windows_installer.ps1, which passes the
; defines below. Building this file directly needs them on the command line:
;   ISCC.exe /DAppVersion=2.6.0 /DSourceDir=... /DOutputDir=... /DOutputBase=... KathaPustakam.iss
;
; Uninstalling removes the program only. The shop's data (database, licence,
; images, backups) lives in %APPDATA%\Vasista Technologies\BillingApp and is
; kept, so reinstalling or upgrading never loses it.

#ifndef AppVersion
  #error AppVersion is not defined. Build with scripts\build_windows_installer.ps1.
#endif
#ifndef SourceDir
  #error SourceDir is not defined. Build with scripts\build_windows_installer.ps1.
#endif
#ifndef OutputDir
  #define OutputDir ".."
#endif
#ifndef OutputBase
  #define OutputBase "KathaPustakam-" + AppVersion + "-setup"
#endif

#define AppName "Katha Pustakam"
#define AppExe "billing_guru.exe"
#define Publisher "Vasista Technologies"

[Setup]
; Never change AppId: Windows uses it to recognise upgrades and uninstalls.
AppId={{3638C33E-72DF-4FD5-8123-B9EA50DBC353}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#Publisher}
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoCompany={#Publisher}

; Installs for the current user without admin rights
; (%LOCALAPPDATA%\Programs\Katha Pustakam). The first page lets an admin
; choose "all users" (Program Files) instead.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
DefaultDirName={autopf}\{#AppName}
DisableProgramGroupPage=yes
DisableDirPage=auto

ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0

; Close a running copy before files are replaced.
CloseApplications=yes
RestartApplications=no

SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBase}

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; The Flutter release build plus the Visual C++ runtime DLLs, staged by the
; build script.
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
; Paired phones reach this PC's sync API on the shop network (TCP 47321, UDP
; 47322 for discovery). An "all users" (admin) install allows it on private
; networks here; a per-user install gets Windows' own "Allow access" prompt
; the first time the app starts instead.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#AppName} phone sync"""; Flags: runhidden; Check: IsAdminInstallMode
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""{#AppName} phone sync"" dir=in action=allow program=""{app}\{#AppExe}"" enable=yes profile=private,domain"; Flags: runhidden; Check: IsAdminInstallMode
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#AppName} phone sync"""; Flags: runhidden; RunOnceId: "RemoveFirewallRule"; Check: IsAdminInstallMode
