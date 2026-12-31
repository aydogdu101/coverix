; Inno Setup script for the Windows installer (Coverix-Setup.exe).
; Built by the release workflow:
;   ISCC /DAppVersion=1.2.3 /DSourceDir=<Release folder> /DOutputDir=<dir> windows\installer.iss
; Installs for the current user (no administrator rights needed), adds a
; Start menu entry, lists Coverix under "Open with" for video files, and can
; be removed from Windows' installed apps list.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

[Setup]
AppId={{6F3B2C5E-8D41-4E7A-9B0C-2A51C0E7D9A4}
AppName=Coverix
AppVersion={#AppVersion}
AppVerName=Coverix {#AppVersion}
AppPublisher=Coverix
AppPublisherURL=https://github.com/aydogdu101/coverix
AppComments=Video cover frame
DefaultDirName={autopf}\Coverix
DefaultGroupName=Coverix
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=Coverix-Setup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\coverix.exe
UninstallDisplayName=Coverix
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ChangesAssociations=yes
ShowLanguageDialog=auto

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "pt"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "ja"; MessagesFile: "compiler:Languages\Japanese.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Coverix"; Filename: "{app}\coverix.exe"
Name: "{autodesktop}\Coverix"; Filename: "{app}\coverix.exe"; Tasks: desktopicon

[Registry]
; "Open with" entry for video files; no file type is taken over.
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "Coverix"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\shell\open\command"; ValueType: string; ValueData: """{app}\coverix.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\SupportedTypes"; ValueType: string; ValueName: ".mkv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\SupportedTypes"; ValueType: string; ValueName: ".mp4"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\SupportedTypes"; ValueType: string; ValueName: ".m4v"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\SupportedTypes"; ValueType: string; ValueName: ".wmv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\SupportedTypes"; ValueType: string; ValueName: ".avi"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\SupportedTypes"; ValueType: string; ValueName: ".flv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\SupportedTypes"; ValueType: string; ValueName: ".ts"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\coverix.exe\SupportedTypes"; ValueType: string; ValueName: ".mpg"; ValueData: ""

[Run]
Filename: "{app}\coverix.exe"; Description: "{cm:LaunchProgram,Coverix}"; Flags: nowait postinstall skipifsilent
