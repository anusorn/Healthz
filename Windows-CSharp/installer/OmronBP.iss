; ============================================================================
; OmronBP.iss - Inno Setup 6 script for the Omron BP C# WPF app (HEM-7600T)
; Testing note: the app is tested via virtual Bluetooth using
; "emulator HEM7600T\omron_emulator.py" (bless) or the direct-feed mock.
; Build: ISCC.exe OmronBP.iss  ->  Output\OmronBP-Setup-<version>.exe
; ============================================================================

#define MyAppName "Omron BP"
#define MyAppVersion "1.0.0"
#define MyAppPublisher "Anusorn"
#define MyAppExeName "OmronBP.exe"
#define PublishDir "..\OmronBP\OmronBP\bin\Release\net8.0-windows10.0.19041.0\win-x64\publish"

; ---- [Setup]: general installer settings. Per-user install, no UAC needed ----
[Setup]
AppId={{6F1D2B7A-3C4E-4A8B-9E21-A1B2C3D4E5F6}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={localappdata}\Programs\OmronBP
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=Output
OutputBaseFilename=OmronBP-Setup-{#MyAppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#MyAppExeName}

; ---- [Tasks]: optional desktop shortcut checkbox ----
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

; ---- [Files]: copy the whole framework-dependent publish folder ----
[Files]
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

; ---- [Icons]: Start-menu, uninstall and optional desktop shortcuts ----
[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autoprograms}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

; ---- [Run]: offer to launch the app after install (skipped when silent) ----
[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent

; ---- [UninstallDelete]: remove anything left in the install folder ----
[UninstallDelete]
Type: filesandordirs; Name: "{app}"

; ---- [Code]: .NET 8 Desktop Runtime check + download/install if missing ----
[Code]
const
  DotNetUrl = 'https://aka.ms/dotnet/8.0/windowsdesktop-runtime-win-x64.exe';

var
  DownloadPage: TDownloadWizardPage;

{ True if any Microsoft.WindowsDesktop.App 8.* folder exists in the x64 dotnet dir }
function IsDesktopRuntime8Installed(): Boolean;
var
  FindRec: TFindRec;
begin
  Result := False;
  if FindFirst(ExpandConstant('{commonpf64}\dotnet\shared\Microsoft.WindowsDesktop.App\8.*'), FindRec) then
  begin
    try
      repeat
        if (FindRec.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
          Result := True;
      until Result or (not FindNext(FindRec));
    finally
      FindClose(FindRec);
    end;
  end;
end;

{ Create the download page used when the runtime is missing }
procedure InitializeWizard();
begin
  DownloadPage := CreateDownloadPage(SetupMessage(msgWizardPreparing), 'Downloading .NET 8 Desktop Runtime...', nil);
end;

{ Before installing: if .NET 8 is missing, download and run the official
  installer quietly. NOTE: the Microsoft runtime installer needs admin
  rights, so Windows will show a UAC prompt for this step only. }
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ResultCode: Integer;
  Exe: String;
begin
  Result := '';
  if IsDesktopRuntime8Installed() then Exit;
  if not WizardSilent() then
    MsgBox('.NET 8 Desktop Runtime is not installed. Setup will download and install it (requires administrator approval / UAC).', mbInformation, MB_OK);
  DownloadPage.Clear;
  DownloadPage.Add(DotNetUrl, 'windowsdesktop-runtime-8-x64.exe', '');
  DownloadPage.Show;
  try
    try
      DownloadPage.Download;
    except
      Result := 'Failed to download .NET 8 Desktop Runtime: ' + GetExceptionMessage;
      Exit;
    end;
  finally
    DownloadPage.Hide;
  end;
  Exe := ExpandConstant('{tmp}\windowsdesktop-runtime-8-x64.exe');
  { 'runas' elevates the Microsoft installer (admin needed) }
  if not ShellExec('runas', Exe, '/install /quiet /norestart', '', SW_SHOW, ewWaitUntilTerminated, ResultCode) then
    Result := '.NET 8 runtime installer could not be started (admin rights needed).'
  else if (ResultCode <> 0) and (ResultCode <> 3010) and (ResultCode <> 1638) then
    Result := '.NET 8 runtime installer failed, exit code ' + IntToStr(ResultCode)
  else if ResultCode = 3010 then
    NeedsRestart := True;
end;
