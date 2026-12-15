; Inbox for Windows: a per-user installer, no admin rights needed.
; Built by .github/workflows/desktop-release.yml:  iscc /DAppVersion=1.2.3 inbox.iss  (from desktop/packaging/windows)

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{6E2B1C4A-3F0D-4C2B-9A57-1D8E5B7C9F30}
AppName=Inbox
AppVersion={#AppVersion}
AppPublisher=Inbox
AppPublisherURL=https://github.com/smallfry132/inbox
DefaultDirName={localappdata}\Programs\Inbox
DefaultGroupName=Inbox
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=inbox.ico
UninstallDisplayIcon={app}\inbox.exe
UninstallDisplayName=Inbox
OutputDir=..\..\target\installer
OutputBaseFilename=Inbox-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\..\target\release\inbox.exe"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Inbox"; Filename: "{app}\inbox.exe"
Name: "{userdesktop}\Inbox"; Filename: "{app}\inbox.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\inbox.exe"; Description: "{cm:LaunchProgram,Inbox}"; Flags: nowait postinstall skipifsilent
