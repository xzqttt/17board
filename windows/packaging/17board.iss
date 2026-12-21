#ifndef MyAppVersion
  #define MyAppVersion "0.2.0"
#endif

[Setup]
AppId={{B4A17B0D-7170-4A31-9B17-17B0A12D0001}
AppName=17board
AppVersion={#MyAppVersion}
AppPublisher=17board
AppPublisherURL=https://xzqttt.github.io/17board/
DefaultDirName={autopf}\17board
DefaultGroupName=17board
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputBaseFilename=17board-v{#MyAppVersion}-windows-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\board17.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\17board"; Filename: "{app}\board17.exe"
Name: "{autodesktop}\17board"; Filename: "{app}\board17.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\board17.exe"; Description: "{cm:LaunchProgram,17board}"; Flags: nowait postinstall skipifsilent
