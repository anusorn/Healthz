; HR Monitor - per-user Windows installer (no admin / no UAC)
; Build from project root after `flutter build windows --release`:
;   ISCC.exe /O"installer" windows\installer\hr_monitor.iss
#define AppName "HR Monitor"
#define AppVersion "1.1.0"
#define AppExe "hr_monitor.exe"
#define ReleaseDir "..\..\build\windows\x64\runner\Release"

[Setup]
AppId={{6B1E2A4C-7D3F-4C58-9A0E-48E2A1F0C7B3}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Anusorn
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=
DefaultDirName={localappdata}\Programs\HR Monitor
DefaultGroupName=HR Monitor
DisableProgramGroupPage=yes
DisableDirPage=auto
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
OutputBaseFilename=HRMonitor-Setup-{#AppVersion}
OutputDir=..\..\build\installer
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Files]
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\HR Monitor\HR Monitor"; Filename: "{app}\{#AppExe}"; IconFilename: "{app}\{#AppExe}"
Name: "{userprograms}\HR Monitor\Uninstall HR Monitor"; Filename: "{uninstallexe}"
; Named with the version so it does not overwrite the older "HR Monitor.lnk" (Python POC) on the Desktop.
Name: "{userdesktop}\HR Monitor 1.1.0"; Filename: "{app}\{#AppExe}"; IconFilename: "{app}\{#AppExe}"

[Run]
Filename: "{app}\{#AppExe}"; Description: "Launch HR Monitor"; Flags: nowait postinstall skipifsilent unchecked
