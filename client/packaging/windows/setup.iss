#ifndef Stage
  #error Supply verified staging directory using tool/build_release.ps1.
#endif
#ifndef Manifest
  #error Supply the generated, explicit Files manifest.
#endif
#ifndef Output
  #error Supply the client dist directory.
#endif

[Setup]
AppId=Prism.Generation.2
AppName=Prism
AppVersion=2.0.0
VersionInfoVersion=2.0.0.0
AppPublisher=Prism
DefaultDirName={localappdata}\Programs\Prism-Next
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
DisableProgramGroupPage=yes
Uninstallable=not IsQa
CreateUninstallRegKey=not IsQa
UsePreviousAppDir=no
UsePreviousGroup=no
UsePreviousTasks=no
UsePreviousPrivileges=no
UsePreviousLanguage=no
SetupLogging=no
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\prism_client.exe
OutputBaseFilename=Prism-Setup-x64
OutputDir={#Output}
CloseApplications=yes
RestartApplications=no
ChangesEnvironment=no

[Files]
#include Manifest

[Icons]
Name: "{autoprograms}\Prism"; Filename: "{app}\prism_client.exe"; Check: not IsQa
Name: "{autoprograms}\Prism - 记一句"; Filename: "{app}\prism_client.exe"; Parameters: "--capture"; Check: not IsQa

[Run]
Filename: "{app}\prism_client.exe"; Description: "{cm:LaunchProgram,Prism}"; Flags: nowait postinstall skipifsilent; Check: not IsQa

[Code]
function IsQa: Boolean;
begin
  Result := ExpandConstant('{param:PRISMISOLATED|0}') = '1';
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  Dest: String;
begin
  Result := True;
  if CurPageID = wpSelectDir then
  begin
    Dest := AddBackslash(WizardDirValue);
    if FileExists(Dest + 'prism.sqlite') or FileExists(Dest + 'prism_v2.sqlite') or
       FileExists(Dest + 'vault.dpapi') then
    begin
      SuppressibleMsgBox('Choose an application folder outside the private data directory.',
        mbError, MB_OK, IDOK);
      Result := False;
    end;
  end;
end;
