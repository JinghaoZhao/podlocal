; Inno Setup installer script for PodLocal Windows x64 standalone desktop app
#ifndef MyAppVersion
  #define MyAppVersion "0.6.0"
#endif

[Setup]
AppId={{8D6B5F2E-1C4A-4B9E-9A7D-2F4E6C8A1B3D}
AppName=PodLocal
AppVersion={#MyAppVersion}
AppPublisher=MadVincent (PodLocal Open Source)
AppPublisherURL=https://podlocal.madvincent.app
AppSupportURL=https://github.com/JinghaoZhao/podlocal/issues
AppUpdatesURL=https://github.com/JinghaoZhao/podlocal/releases
DefaultDirName={autopf}\PodLocal
DefaultGroupName=PodLocal
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=..\..\dist
OutputBaseFilename=PodLocal-Windows-x64-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\..\dist\podlocal.ico
UninstallDisplayIcon={app}\PodLocal.exe

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\dist\PodLocal\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\PodLocal"; Filename: "{app}\PodLocal.exe"
Name: "{group}\{cm:UninstallProgram,PodLocal}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\PodLocal"; Filename: "{app}\PodLocal.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\PodLocal.exe"; Description: "{cm:LaunchProgram,PodLocal}"; Flags: nowait postinstall skipifsilent
