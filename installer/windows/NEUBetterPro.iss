; NEU Better Windows installer (Inno Setup 6)
; Build with: tools\build_windows_installer.ps1

#ifndef MyAppVersion
  #define MyAppVersion "0.4.1"
#endif

#define MyAppName "NEUBetterPro"
#define MyAppPublisher "YYiLiC9"
#define MyAppURL "https://github.com/YYiLiC9/NEU-Better"
#define MyAppExeName "NEUBetterPro.exe"

[Setup]
AppId={{8C0B5E7A-3D49-4F2D-9C61-7E5B2A1D9F30}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={localappdata}\Programs\NEUBetterPro
DefaultGroupName={#MyAppName}
DisableDirPage=no
AlwaysShowDirOnReadyPage=yes
UsePreviousAppDir=yes
PrivilegesRequired=lowest
AllowNoIcons=yes
OutputDir=..\..\dist
OutputBaseFilename=NEU-Better-{#MyAppVersion}-x64-installer
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
CloseApplications=yes
RestartApplications=no
SetupLogging=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked

[Files]
Source: "..\..\build\windows\x64\runner\Release\NEUBetterPro.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\build\windows\x64\runner\Release\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\build\windows\x64\runner\Release\native_assets.json"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "..\..\build\windows\x64\runner\Release\data\app.so"; DestDir: "{app}\data"; Flags: ignoreversion
Source: "..\..\build\windows\x64\runner\Release\data\icudtl.dat"; DestDir: "{app}\data"; Flags: ignoreversion
Source: "..\..\build\windows\x64\runner\Release\data\flutter_assets\*"; DestDir: "{app}\data\flutter_assets"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\neu_better_pro"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\NEUBetterPro"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: files; Name: "{app}\.neu-setup-install"

[Code]
var
  UpdatingExistingInstall: Boolean;
  UpdateDirectory: String;

function NormalizeDir(Value: String): String;
begin
  Result := Value;
  if (Length(Result) >= 2) and (Copy(Result, 1, 1) = '"') and
     (Copy(Result, Length(Result), 1) = '"') then
    Result := Copy(Result, 2, Length(Result) - 2);
  Result := RemoveBackslashUnlessRoot(Result);
end;

function InitializeSetup(): Boolean;
var
  I: Integer;
  Argument: String;
begin
  for I := 1 to ParamCount do begin
    Argument := ParamStr(I);
    if CompareText(Argument, '/NEUUPDATE') = 0 then
      UpdatingExistingInstall := True;
    if CompareText(Copy(Argument, 1, 5), '/DIR=') = 0 then
      UpdateDirectory := NormalizeDir(Copy(Argument, 6, Length(Argument)));
  end;
  Result := not UpdatingExistingInstall or
    ((UpdateDirectory <> '') and FileExists(AddBackslash(UpdateDirectory) + '{#MyAppExeName}'));
  if not Result then
    MsgBox('The existing NEUBetterPro installation was not found.', mbError, MB_OK);
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := UpdatingExistingInstall and
    ((PageID = wpSelectDir) or (PageID = wpSelectProgramGroup) or (PageID = wpSelectTasks));
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if UpdatingExistingInstall then begin
    if CompareText(NormalizeDir(ExpandConstant('{app}')), UpdateDirectory) <> 0 then
      Result := 'The update must use the existing NEUBetterPro installation directory.'
    else if not FileExists(AddBackslash(ExpandConstant('{app}')) + '{#MyAppExeName}') then
      Result := 'The existing NEUBetterPro executable was not found.';
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    SaveStringToFile(AddBackslash(ExpandConstant('{app}')) + '.neu-setup-install', 'setup', False);
end;
