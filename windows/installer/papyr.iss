; Inno Setup script for the Papyr Windows installer.
; Built by .github/workflows/build.yml:
;   iscc /DAppVersion=1.2.0-beta.1 /DAppNumericVersion=1.2.0 /DSourceDir=<build\windows\x64\runner\Release> /O<output dir> windows\installer\papyr.iss
; Installs per user, with no administrator rights needed. For all users,
; run it with /ALLUSERS. The wizard images are drawn by
; tool/generate_installer_images.py, one per Windows display scale.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef AppNumericVersion
  ; Windows file versions take numbers only (no "-beta.1").
  #define AppNumericVersion "0.0.0"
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
AppPublisherURL=https://github.com/priynshuchouhn/papyr
AppSupportURL=https://github.com/priynshuchouhn/papyr/issues
AppUpdatesURL=https://github.com/priynshuchouhn/papyr/releases
VersionInfoVersion={#AppNumericVersion}
VersionInfoProductName=Papyr
VersionInfoDescription=Papyr installer
DefaultDirName={autopf}\Papyr
DefaultGroupName=Papyr
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=commandline
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=Papyr-{#AppVersion}-Windows-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\papyr.exe
UninstallDisplayName=Papyr
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
WizardImageFile=wizard-large-*.bmp
WizardSmallImageFile=wizard-small-*.bmp
; Welcome page with the Papyr panel, then folder, then install: no
; separate "ready" page.
DisableWelcomePage=no
DisableReadyPage=yes
CloseApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
WelcomeLabel1=Welcome to Papyr
WelcomeLabel2=This installs Papyr [name/ver] on your computer.%n%nWrite by hand, mark up PDFs and type notes. Your notebooks stay on this computer.%n%nClick Next to continue.
SelectDirBrowseLabel=Papyr will be installed in this folder. Click Next to continue, or Browse to choose another.
FinishedHeadingLabel=Papyr is ready
FinishedLabelNoIcons=Papyr is installed on your computer.
FinishedLabel=Papyr is installed. Open it any time from the Start menu.
ClickFinish=Click Finish to close this window.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Papyr"; Filename: "{app}\papyr.exe"
Name: "{autodesktop}\Papyr"; Filename: "{app}\papyr.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\papyr.exe"; Description: "{cm:LaunchProgram,Papyr}"; Flags: nowait postinstall skipifsilent
