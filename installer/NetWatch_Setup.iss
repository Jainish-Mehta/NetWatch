#define MyAppName "NetWatch"
#define MyAppVersion "1.0.0"
#define MyAppPublisher "JStudios"
#define MyAppExeName "net_watch.exe"

[Setup]
AppId={{8F9C4E12-7B3A-4D5E-9C1A-2B6E8D4F1A90}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=C:\dev\net_watch\installer\Output
OutputBaseFilename=NetWatch_Setup_v{#MyAppVersion}_x64
SetupIconFile=C:\dev\net_watch\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "C:\dev\net_watch\build\windows\x64\runner\Release\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "C:\dev\net_watch\installer\stage\*"; DestDir: "{app}"; Excludes: "{#MyAppExeName},*.PSDrop*,*.unk"; Flags: ignoreversion recursesubdirs createallsubdirs

[Dirs]
Name: "{app}\logs"; Permissions: users-modify
Name: "{app}\exports"; Permissions: users-modify

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent runascurrentuser

[UninstallRun]
Filename: "taskkill.exe"; Parameters: "/F /IM mitmdump.exe"; Flags: runhidden; RunOnceId: "KillMitmdump"
Filename: "certutil.exe"; Parameters: "-user -delstore Root mitmproxy"; Flags: runhidden; RunOnceId: "RemoveMitmCA"
