; VoiceAccept — Inno Setup installer definition (v2.0.3)
;
; Builds the small per-user Windows installer (no ffmpeg/ffplay/ffprobe):
;   iscc /DAppVersion=2.0.3 /DAppTag=v2.0.3 ^
;        /DSourceDir="..\..\build\windows\x64\runner\Release" ^
;        /DOutputDir="..\.." windows\installer\voiceaccept.iss
;
; Defaults match the repository layout so the script also works when opened
; directly in the Inno Setup IDE after `flutter build windows --release`.
;
; - Installs per user into %LOCALAPPDATA%\Programs\VoiceAccept — NO admin/UAC.
; - Creates a Desktop shortcut (optional task) and a Start Menu shortcut.
; - Ships a clean built-in uninstaller (unins000.exe) whose "delete data"
;   question never touches the user's %APPDATA%\VoiceAccept data unless chosen.

#ifndef AppVersion
  #define AppVersion "2.0.3"
#endif
#ifndef AppTag
  #define AppTag "v" + AppVersion
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir ""
#endif

[Setup]
AppId={{8F3C2A64-7B1E-4F0D-9A52-6D2E5C1B8A47}
AppName=VoiceAccept
AppVersion={#AppVersion}
AppVerName=VoiceAccept {#AppVersion}
AppPublisher=Pars Grand
AppPublisherURL=https://github.com/parsphoenix/voiceaccept
AppSupportURL=https://github.com/parsphoenix/voiceaccept/issues
AppUpdatesURL=https://github.com/parsphoenix/voiceaccept/releases
VersionInfoCompany=Pars Grand
VersionInfoDescription=VoiceAccept Offline Voice Dictation Setup
VersionInfoProductName=VoiceAccept
VersionInfoVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\VoiceAccept
DefaultGroupName=VoiceAccept
DisableProgramGroupPage=yes
DisableStartupPrompt=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputDir}
OutputBaseFilename=VoiceAccept-{#AppTag}-windows-x64-Setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\voiceaccept.exe
UninstallDisplayName=VoiceAccept {#AppVersion}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
AllowNoIcons=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: checkedonce

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\VoiceAccept"; Filename: "{app}\voiceaccept.exe"; WorkingDir: "{app}"; IconFilename: "{app}\voiceaccept.exe"
Name: "{autodesktop}\VoiceAccept"; Filename: "{app}\voiceaccept.exe"; WorkingDir: "{app}"; IconFilename: "{app}\voiceaccept.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\voiceaccept.exe"; Description: "{cm:LaunchProgram,VoiceAccept}"; Flags: nowait postinstall skipifsilent
