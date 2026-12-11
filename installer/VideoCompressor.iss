; Video Compressor installer script (Inno Setup 6)
; Build: ISCC.exe /DMyAppVersion=1.2.0 installer\VideoCompressor.iss

#define MyAppName "Video Compressor"
#define MyAppPublisher "shelby1ex"
#define MyAppURL "https://github.com/shelby1ex/video-compressor"
#ifndef MyAppVersion
  #define MyAppVersion "0.0.0"
#endif

[Setup]
AppId={{B6C8C3B0-6EA1-4F42-9E36-3D6B2C1A7F10}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
VersionInfoVersion={#MyAppVersion}
DefaultDirName={localappdata}\Programs\VideoCompressor
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=Output
OutputBaseFilename=VideoCompressorSetup-{#MyAppVersion}
SetupIconFile=..\app.ico
UninstallDisplayIcon={app}\app.ico
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=no
MinVersion=10.0

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\compress.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\launch.vbs"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\app.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\version.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "bin\ffmpeg.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "bin\ffprobe.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "bin\mpv\*"; DestDir: "{app}\mpv"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\launch.vbs"; WorkingDir: "{app}"; IconFilename: "{app}\app.ico"; Comment: "Compress videos to HEVC or H.264"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\launch.vbs"; WorkingDir: "{app}"; IconFilename: "{app}\app.ico"; Comment: "Compress videos to HEVC or H.264"

[Run]
Filename: "wscript.exe"; Parameters: """{app}\launch.vbs"""; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent
