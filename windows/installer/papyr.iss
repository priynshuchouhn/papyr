; Inno Setup script for the Papyr Windows installer.
; Built by .github/workflows/build.yml:
;   iscc /DAppVersion=1.2.0 /DSourceDir=<build\windows\x64\runner\Release> /O<output dir> windows\installer\papyr.iss
; Installs per user (no administrator rights needed); the user can pick
; "all users" on the first page instead.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{6F3C2B8E-5D1A-4E7B-9C2F-8A1D4B6E3F70}
AppName=Papyr
AppVersion={#AppVersion}
AppVerName=Papyr {#AppVersion}
AppPublisher=Papyr
DefaultDirName={autopf}\Papyr
DefaultGroupName=Papyr
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=Papyr-{#AppVersion}-Windows-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\papyr.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Papyr"; Filename: "{app}\papyr.exe"
Name: "{autodesktop}\Papyr"; Filename: "{app}\papyr.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\papyr.exe"; Description: "{cm:LaunchProgram,Papyr}"; Flags: nowait postinstall skipifsilent
