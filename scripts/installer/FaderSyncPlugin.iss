#ifndef Version
  #error Pass the version read from FaderSyncPlugin.csproj.
#endif
#ifndef FileVersion
  #error Pass the numeric version read from FaderSyncPlugin.csproj.
#endif
#ifndef PluginBinary
  #error Pass the path to the built Windows DLL.
#endif
#ifndef LicensePath
  #error Pass the path to the packaged LICENSE.
#endif
#ifndef LicensePagePath
  #error Pass the path to the license shown in Setup.
#endif

#define PluginName "GoXLR Fader Sync"
#define DllName "FaderSyncPlugin.dll"
#define Url "https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin"
#define OriginalLicensePath SourcePath + "..\..\LICENSE"
#define UninstallRoot "{commonappdata}\obs-studio\FaderSyncPlugin-installs"
#define RegistryRoot "SOFTWARE\FaderSyncPlugin"

[Setup]
AppName={#PluginName}
AppId=FaderSyncPlugin-{code:InstallKey}
AppVersion={#Version}
AppPublisher=NOFEXtreme
AppPublisherURL={#Url}
AppSupportURL={#Url}/issues
AppUpdatesURL={#Url}/releases
AppCopyright=Copyright (C) Malte Linke
VersionInfoVersion={#FileVersion}
VersionInfoProductVersion={#FileVersion}
VersionInfoProductTextVersion={#Version}
VersionInfoTextVersion={#Version}
SetupArchitecture=x64
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
WizardStyle=modern dynamic
DisableStartupPrompt=yes
SetupIconFile=FaderSyncPlugin.ico
LicenseFile={#LicensePagePath}
DefaultDirName={#UninstallRoot}
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
DirExistsWarning=no
UsePreviousAppDir=no
UsePreviousLanguage=no
UninstallDisplayName={code:DisplayName}
UninstallDisplayIcon={uninstallexe}
UninstallLogMode=overwrite
SetupMutex=Global\FaderSyncPluginSetup
AppMutex=OBSStudioCore
CloseApplications=no
RestartApplications=no
OutputBaseFilename=FaderSyncPlugin-win-x64-installer
Compression=lzma2
SolidCompression=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "{#PluginBinary}"; Flags: dontcopy
Source: "{#LicensePath}"; Flags: dontcopy

[Dirs]
Name: "{code:DataDir}"

[Registry]
Root: HKLM; Subkey: "{#RegistryRoot}"; ValueType: none; Flags: dontcreatekey uninsdeletekeyifempty
Root: HKLM; Subkey: "{#RegistryRoot}\Installations"; ValueType: none; Flags: dontcreatekey uninsdeletekeyifempty
Root: HKLM; Subkey: "{code:InstallRegistryKey}"; ValueType: none; Flags: dontcreatekey uninsdeletekey

[UninstallDelete]
Type: dirifempty; Name: "{code:LicenseDir}\bin\64bit"; Check: IsLegacyStandard
Type: dirifempty; Name: "{code:LicenseDir}\bin"; Check: IsLegacyStandard
Type: dirifempty; Name: "{code:DataDir}"
Type: dirifempty; Name: "{code:LicenseDir}"
Type: dirifempty; Name: "{app}"
Type: dirifempty; Name: "{#UninstallRoot}"

[Messages]
AboutSetupNote=This installer uses RemObjects Pascal Script (Carlo Kok and RemObjects Software). https://github.com/remobjects/pascalscript
ExitSetupMessage=Are you sure you want to exit Setup?
FinishedHeadingLabel=Installation complete
FinishedLabelNoIcons=GoXLR Fader Sync is installed. Open OBS Studio and add the Sync volume with GoXLR Channel filter to an audio source.

[Code]
const
  ModuleName = 'FaderSyncPlugin';
  ModuleFile = '{#DllName}';
  LicenseHash = '{#GetSHA256OfFile(LicensePath)}';
  OriginalLicenseHash = '{#GetSHA256OfFile(OriginalLicensePath)}';
  InstallsKey = '{#RegistryRoot}\Installations';
  UninstallKey = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\';
  UnknownMode = 0;
  StandardMode = 1;
  PortableMode = 2;
  MinimumObsMajor = 30;
  ObsExe = '\bin\64bit\obs64.exe';

#include "ObsInstallations.iss"
#include "PluginFiles.iss"
