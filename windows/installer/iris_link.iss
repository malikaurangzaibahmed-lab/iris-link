; Optional Inno Setup 6 script for IRIS Link Windows distribution
[Setup]
AppId={{8D6B4F3E-4A9E-4B1E-9E71-3F5D219A0510}
AppName=IRIS Link
AppVersion=0.5.1
AppPublisher=IRIS Link
DefaultDirName={localappdata}\Programs\IRIS Link
DefaultGroupName=IRIS Link
PrivilegesRequired=lowest
OutputDir=..\..\build\installer
OutputBaseFilename=IRISLink-InnoSetup-0.5.1
SetupIconFile=..\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"
Name: "autostartwake"; Description: "Start Universal Wiggle Wake at Windows login"; GroupDescription: "Background services:"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\IRIS Link"; Filename: "{app}\iris_link.exe"
Name: "{group}\Uninstall IRIS Link"; Filename: "{uninstallexe}"
Name: "{autodesktop}\IRIS Link"; Filename: "{app}\iris_link.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\IRISLink"; ValueType: string; ValueName: "InstallDir"; ValueData: "{app}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\IRISLink"; ValueType: string; ValueName: "AppPath"; ValueData: "{app}\iris_link.exe"
Root: HKCU; Subkey: "Software\IRISLink"; ValueType: dword; ValueName: "WakeEnabled"; ValueData: 1
Root: HKCU; Subkey: "Software\IRISLink"; ValueType: dword; ValueName: "HideOnClose"; ValueData: 1
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "IRISLinkWake"; ValueData: """{app}\iris_link_wake.exe"""; Tasks: autostartwake; Flags: uninsdeletevalue

[Run]
Filename: "{app}\iris_link_wake.exe"; Flags: nowait runhidden
Filename: "{app}\iris_link.exe"; Description: "Launch IRIS Link"; Flags: nowait postinstall skipifsilent
