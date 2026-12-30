; Compile against the Flutter release bundle. See app/README.md for prerequisites.
#define AppVersion "0.1.3"
#define Exe "universal_file_transfer.exe"
#define Bundle "..\build\windows\x64\runner\Release"
#ifndef VCRedistDir
  #define VCRedistDir AddBackslash(GetEnv("VCToolsRedistDir")) + "x64\Microsoft.VC143.CRT"
#endif
#if !FileExists(AddBackslash(VCRedistDir) + "vcruntime140_1.dll")
  #error Provide /DVCRedistDir pointing to the x64 Microsoft.VC143.CRT redistributable directory.
#endif

[Setup]
AppId=com.jeerovan.universal_file_transfer
AppName=GlobalSend
AppVersion={#AppVersion}
AppPublisher=Jeerovan
VersionInfoVersion=0.1.3.4
VersionInfoProductVersion=0.1.3.4
VersionInfoProductTextVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\GlobalSend
PrivilegesRequired=lowest
MinVersion=10.0
UseSetupLdr=x64
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
DisableWelcomePage=no
WizardStyle=modern
UninstallDisplayIcon={app}\{#Exe}
SetupIconFile=runner\resources\app_icon.ico
OutputDir=..\build\distributions
OutputBaseFilename=GlobalSend-{#AppVersion}-Windows-x64
Compression=lzma2
SolidCompression=yes
CloseApplications=yes
RestartApplications=no

[Tasks]
Name: "startmenu"; Description: "Create a Start menu shortcut"
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "{#Bundle}\{#Exe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bundle}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bundle}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#VCRedistDir}\msvcp140.dll"; DestDir: "{app}"
Source: "{#VCRedistDir}\vcruntime140.dll"; DestDir: "{app}"
Source: "{#VCRedistDir}\vcruntime140_1.dll"; DestDir: "{app}"

[Icons]
Name: "{userprograms}\GlobalSend"; Filename: "{app}\{#Exe}"; WorkingDir: "{app}"; Tasks: startmenu
Name: "{userdesktop}\GlobalSend"; Filename: "{app}\{#Exe}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#Exe}"; Description: "Open GlobalSend"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent
