const
  OriginalSymbolsName = 'UtilityClient.pdb';
  OriginalSymbolsHash = '860e04d432caee9729a1f47cc5ad2ee9b7d79c66f2121df22b6b21a4fcd015aa';

type
  TProcessEntry = record
    Size, UseCount, ID, Padding: DWORD;
    Heap: NativeUInt;
    ModuleID, Threads, ParentID: DWORD;
    Priority: Longint;
    Flags: DWORD;
    Name: array[0..259] of Char;
    TailPadding: DWORD;
  end;

  TPluginFile = record
    Path, BackupName, PayloadHash, PreviousHash: string;
    Changed: Boolean;
  end;

var
  Files: array of TPluginFile;
  CreatedDirs: TArrayOfString;
  Backup, PreviousUninstallDir: string;
  BackupCreated, Replacing, Installed: Boolean;
  PreviousUninstallFiles: TArrayOfString;
  UninstallGate: THandle;

function GetAttributes(Path: string): DWORD;
  external 'GetFileAttributesW@kernel32.dll stdcall';
function OpenFile(Path: string; Access, Share: DWORD; Security: NativeUInt; Creation, Flags: DWORD; Template: THandle): THandle;
  external 'CreateFileW@kernel32.dll stdcall';
function MoveFileReplace(Source, Destination: string; Flags: DWORD): Boolean;
  external 'MoveFileExW@kernel32.dll stdcall setuponly';
function CloseHandle(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';
function SetFileInformationByHandle(Handle: THandle; InfoClass: Integer; var Info: Byte;
  Size: DWORD): Integer;
  external 'SetFileInformationByHandle@kernel32.dll stdcall uninstallonly';
function CreateMutex(Security: NativeUInt; InitialOwner: LongBool; Name: string): THandle;
  external 'CreateMutexW@kernel32.dll stdcall uninstallonly';
function TakeProcessSnapshot(Flags, ID: DWORD): THandle;
  external 'CreateToolhelp32Snapshot@kernel32.dll stdcall';
function FirstProcess(Handle: THandle; var Entry: TProcessEntry): Boolean;
  external 'Process32FirstW@kernel32.dll stdcall';
function NextProcess(Handle: THandle; var Entry: TProcessEntry): Boolean;
  external 'Process32NextW@kernel32.dll stdcall';
function ComputeCrc32(Initial: DWORD; const Data: AnsiString; Size: Integer): DWORD;
  external 'RtlComputeCrc32@ntdll.dll stdcall setuponly';

procedure RequireClosedObs;
var
  Handle: THandle;
  Entry: TProcessEntry;
  Name: string;
  I: Integer;
  Found: Boolean;
begin
  Handle := TakeProcessSnapshot(2, 0);
  if Handle = THandle(-1) then RaiseException('Could not check if OBS Studio is running.');
  try
    Entry.Size := SizeOf(Entry);
    if not FirstProcess(Handle, Entry) then RaiseException('Could not check if OBS Studio is running.');
    repeat
      Name := '';
      for I := 0 to 259 do begin
        if Entry.Name[I] = #0 then Break;
        Name := Name + Entry.Name[I];
      end;
      if CompareText(Name, 'obs64.exe') = 0 then
        RaiseException('Close OBS Studio before continuing.');
      Found := NextProcess(Handle, Entry);
    until not Found;
  finally
    CloseHandle(Handle);
  end;
end;

procedure CheckPath(Path: string; Directory: Boolean);
var
  Attr: DWORD;
  ErrorCode: Integer;
begin
  if (Length(Path) < 3) or (Copy(Path, 2, 2) <> ':\') then
    RaiseException('Setup requires a local drive path: ' + Path);
  while Path <> '' do begin
    Attr := GetAttributes(Path);
    if Attr = $FFFFFFFF then begin
      ErrorCode := DLLGetLastError;
      if (ErrorCode <> 2) and (ErrorCode <> 3) then
        RaiseException('Could not access ' + Path + ': ' + SysErrorMessage(ErrorCode));
    end
    else if ((Attr and $400) <> 0) or (((Attr and $10) <> 0) <> Directory) then
      RaiseException('Setup cannot safely use this redirected or conflicting path: ' + Path);
    if (Length(Path) = 3) and (Path[3] = '\') then Exit;
    Path := ExtractFileDir(Path);
    Directory := True;
  end;
end;

procedure CheckReplaceable(Path: string);
var
  Handle: THandle;
begin
  CheckPath(Path, False);
  if not FileExists(Path) then Exit;
  if (GetAttributes(Path) and 1) <> 0 then RaiseException('A plugin file is read-only: ' + Path);
  Handle := OpenFile(Path, $10000, 7, 0, 3, $200000, 0);
  if Handle = THandle(-1) then
    RaiseException('A plugin file is locked or cannot be replaced: ' + Path);
  CloseHandle(Handle);
end;

procedure AddFile(Path, BackupName, PayloadHash: string);
var
  I: Integer;
begin
  for I := 0 to GetArrayLength(Files) - 1 do
    if PathSame(Files[I].Path, Path) then Exit;
  I := GetArrayLength(Files);
  SetArrayLength(Files, I + 1);
  Files[I].Path := Path;
  Files[I].BackupName := BackupName;
  Files[I].PayloadHash := PayloadHash;
end;

function IsLegacyStandard: Boolean;
begin
  Result := (Target.Mode = StandardMode) and (Target.Major < 33);
end;

function IsPluginLicense(Path: string): Boolean;
const
  SourceLine = 'Plugin source and build scripts: {#Url}';
  CommitPrefix = SourceLine + '/tree/';
var
  Lines: TArrayOfString;
  Bytes: AnsiString;
  Text, Revision: string;
  I, J: Integer;
begin
  Result := False;
  if not LoadStringsFromFile(Path, Lines) then Exit;
  for I := 0 to GetArrayLength(Lines) - 1 do begin
    if Lines[I] = SourceLine then begin
      Result := True;
      Exit;
    end;
    if Copy(Lines[I], 1, Length(CommitPrefix)) <> CommitPrefix then Continue;
    Revision := Copy(Lines[I], Length(CommitPrefix) + 1, Length(Lines[I]));
    if Length(Revision) <> 40 then Continue;
    for J := 1 to 40 do begin
      if Pos(Revision[J], '0123456789abcdefABCDEF') = 0 then Break;
      if J = 40 then begin
        Result := True;
        Exit;
      end;
    end;
  end;

  if not LoadStringFromFile(Path, Bytes) then Exit;
  Text := Bytes;
  StringChangeEx(Text, #13#10, #10, True);
  Result := CompareText(GetSHA256OfString(Text), OriginalLicenseHash) = 0;
end;

function IsPluginDll(Path: string): Boolean;
var
  Bytes: AnsiString;
  Image: string;
begin
  Result := False;
  if not ReadX64Image(Path, Bytes) then Exit;
  Image := Bytes;
  { Search for the ASCII export names and UTF-16LE copyright marker. }
  Result := (Pos(ModuleFile + #0, Image) > 0) and
    (Pos('obs_module_load' + #0, Image) > 0) and
    (Pos('obs_module_set_pointer' + #0, Image) > 0) and
    (Pos('M'#0'a'#0'l'#0't'#0'e'#0' '#0'L'#0'i'#0'n'#0'k'#0'e'#0, Image) > 0);
end;

procedure CheckPluginOwner(Path: string);
var
  Owned: Boolean;
begin
  if CompareText(ExtractFileName(Path), ModuleFile) = 0 then Owned := IsPluginDll(Path)
  else if CompareText(ExtractFileName(Path), OriginalSymbolsName) = 0 then
    Owned := CompareText(GetSHA256OfFile(Path), OriginalSymbolsHash) = 0
  else Owned := IsPluginLicense(Path);
  if not Owned then RaiseException('This file does not belong to {#PluginName}: ' + Path);
end;

procedure CheckPluginFile(Path: string);
begin
  CheckReplaceable(Path);
  if FileExists(Path) then CheckPluginOwner(Path);
end;

procedure AddLegacyLicense(Path, BackupName: string);
begin
  if IsPluginLicense(Path) then AddFile(Path, BackupName, '');
end;

procedure AddOriginalSymbols(Dir, BackupName: string);
var
  Path: string;
begin
  Path := Dir + '\' + OriginalSymbolsName;
  if FileExists(Path) and ((GetAttributes(Path) and $400) = 0) and
    (CompareText(GetSHA256OfFile(Path), OriginalSymbolsHash) = 0) then
    AddFile(Path, BackupName, '');
end;

procedure PlanFiles;
var
  LegacyBin, LegacyData, Modern: string;
begin
  SetArrayLength(Files, 0);
  LegacyBin := Target.Root + '\obs-plugins\64bit';
  LegacyData := Target.Root + '\data\obs-plugins\' + ModuleName;
  if Target.Mode = PortableMode then Modern := Target.Root + '\plugins\' + ModuleName
  else Modern := SharedPluginRoot;

  AddFile(ModuleDir(Target) + '\' + ModuleFile, 'previous.dll', '{#GetSHA256OfFile(PluginBinary)}');
  AddFile(PluginRoot(Target) + '\LICENSE', 'previous-LICENSE', LicenseHash);
  AddFile(Modern + '\' + ModuleFile, 'modern.dll', '');
  AddLegacyLicense(Modern + '\LICENSE', 'modern-LICENSE');
  if Target.Mode = StandardMode then begin
    AddFile(Modern + '\bin\64bit\' + ModuleFile, 'programdata-legacy.dll', '');
    AddOriginalSymbols(Modern + '\bin\64bit', 'programdata-UtilityClient.pdb');
  end;
  AddFile(LegacyBin + '\' + ModuleFile, 'obs-root.dll', '');
  AddLegacyLicense(LegacyData + '\LICENSE', 'obs-root-LICENSE');
  if IsPluginDll(LegacyBin + '\' + ModuleFile) then AddOriginalSymbols(LegacyBin, 'obs-root-UtilityClient.pdb');
end;

procedure CheckOverride(Dir: string; Modern: Boolean);
var
  I: Integer;
  FileName: string;
begin
  if Dir = '' then Exit;
  Dir := NormalizeRoot(Dir);
  if Modern then Dir := Dir + '\' + ModuleName;
  FileName := Dir + '\' + ModuleFile;
  for I := 0 to GetArrayLength(Files) - 1 do
    if PathSame(FileName, Files[I].Path) then Exit;
  if FileExists(FileName) then
    RaiseException('A plugin copy exists in an OBS custom plugin path. Resolve the duplicate before installing: ' + FileName);
end;

procedure CheckOtherInstallations;
var
  Keys: TArrayOfString;
  Key, Directory: string;
  Existing: TObsInstall;
  I: Integer;
begin
  Key := InstallKey('');
  Directory := PluginRoot(Target);
  if RegGetSubkeyNames(HKLM64, InstallsKey, Keys) then
    for I := 0 to GetArrayLength(Keys) - 1 do
      if (CompareText(Key, Keys[I]) <> 0) and
        ReadPluginRegistration(InstallsKey + '\' + Keys[I], Existing) and
        (PathSame(Existing.Root, Target.Root) or PathSame(PluginRoot(Existing), Directory)) then
        RaiseException('Another Fader Sync installation already uses this OBS folder or plugin location. Uninstall it from Windows Installed apps before changing the installation type.');

  if Target.Mode <> StandardMode then Exit;
  for I := 0 to GetArrayLength(Installs) - 1 do begin
    if (Installs[I].Mode <> StandardMode) or (Installs[I].Major < MinimumObsMajor) then Continue;
    if (Installs[I].Major < 33) <> (Target.Major < 33) then
      RaiseException('OBS ' + Installs[I].Version + ' at ' + Installs[I].Root +
        ' needs a different layout in the shared ProgramData directory. Choose a Portable installation to keep them independent.');
    if (Target.Major < 33) and not PathSame(Installs[I].Root, Target.Root) and
      FileExists(Installs[I].Root + '\obs-plugins\64bit\' + ModuleFile) then
      RaiseException('Another OBS installation has a separate copy of the plugin: ' + Installs[I].Root +
        '. Resolve that duplicate or select that installation first.');
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): string;
var
  I: Integer;
  Current: TObsInstall;
begin
  Result := '';
  try
    RequireClosedObs;
    if not ReadObsInstall(Target.Root, Target.Mode, Current) or
      (Current.Major <> Target.Major) or (Current.Mode <> Target.Mode) then
      RaiseException('The selected OBS Studio installation changed. Restart Setup and select it again.');
    CheckOtherInstallations;
    PlanFiles;
    if Target.Major >= 33 then begin
      CheckOverride(GetEnv('OBS_PLUGINS_PATH'), True);
      if GetEnv('OBS_LEGACY_PLUGINS_DATA_PATH') <> '' then
        CheckOverride(GetEnv('OBS_LEGACY_PLUGINS_PATH'), False);
    end
    else if GetEnv('OBS_PLUGINS_DATA_PATH') <> '' then
      CheckOverride(GetEnv('OBS_PLUGINS_PATH'), False);
    CheckPath(ExpandConstant('{app}'), True);
    // Registry exports must stay outside the selected Portable folder and Inno's disposable {tmp}.
    Backup := ExpandConstant('{localappdata}\FaderSyncPlugin-rollback-') + InstallKey('');
    CheckPath(Backup, True);
    if DirExists(Backup) then
      RaiseException('Recovery files from an earlier setup are in ' + Backup + '. Review them before trying again.');
    for I := 0 to GetArrayLength(Files) - 1 do CheckPluginFile(Files[I].Path);
  except
    Result := GetExceptionMessage;
  end;
end;

procedure SavePreviousFiles;
var
  I: Integer;
  CopyPath: string;
begin
  for I := 0 to GetArrayLength(Files) - 1 do begin
    CheckPluginFile(Files[I].Path);
    if not FileExists(Files[I].Path) then Continue;
    Files[I].PreviousHash := GetSHA256OfFile(Files[I].Path);
    CopyPath := Backup + '\' + Files[I].BackupName;
    if not CopyFile(Files[I].Path, CopyPath, True) or
      (CompareText(GetSHA256OfFile(CopyPath), Files[I].PreviousHash) <> 0) then
      RaiseException('Could not back up ' + Files[I].Path);
  end;
end;

procedure RequireOriginal(Index: Integer);
var
  Path: string;
begin
  Path := Files[Index].Path;
  CheckReplaceable(Path);
  if Files[Index].PreviousHash = '' then begin
    if not FileExists(Path) then Exit;
  end
  else if FileExists(Path) and (CompareText(GetSHA256OfFile(Path), Files[Index].PreviousHash) = 0) then Exit;
  RaiseException('A plugin file changed during setup: ' + Path);
end;

procedure EnsureDirectory(Path: string);
var
  I: Integer;
  Parent: string;
begin
  CheckPath(Path, True);
  if DirExists(Path) then Exit;
  Parent := ExtractFileDir(Path);
  if (Parent = '') or PathSame(Path, Parent) then RaiseException('Installation drive is unavailable: ' + Path);
  EnsureDirectory(Parent);
  if not CreateDir(Path) then RaiseException('Could not create the plugin directory: ' + Path);
  I := GetArrayLength(CreatedDirs);
  SetArrayLength(CreatedDirs, I + 1);
  CreatedDirs[I] := Path;
end;

procedure ReplaceFile(Source, Destination, ExpectedHash: string);
var
  Temporary: string;
begin
  CheckPath(Destination, False);
  EnsureDirectory(ExtractFileDir(Destination));
  Temporary := Destination + '.setup-' + IntToStr(Random(1000000000)) + '.tmp';
  CheckPath(Temporary, False);
  if FileExists(Temporary) then RaiseException('A setup file already exists: ' + Temporary);
  try
    if not CopyFile(Source, Temporary, True) or
      (CompareText(GetSHA256OfFile(Temporary), ExpectedHash) <> 0) then
      RaiseException('Could not stage or verify the plugin file: ' + Destination);
    if not MoveFileReplace(Temporary, Destination, 9) then
      RaiseException('Could not replace ' + Destination + ': ' + SysErrorMessage(DLLGetLastError));
  finally
    DeleteFile(Temporary);
  end;
end;

function InstalledAppsKey: string;
var
  AppId: AnsiString;
begin
  AppId := 'FaderSyncPlugin-' + InstallKey('');
  // Inno shortens ASCII AppIds over 57 characters when it builds the registry key.
  Result := AppId;
  if Length(AppId) > 57 then
    Result := Copy(Result, 1, 48) + '~' + Format('%.8x', [ComputeCrc32(0, AppId, Length(AppId))]);
  Result := UninstallKey + Result + '_is1';
end;

procedure ExportRegistration(Key, Destination: string);
var
  ExitCode: Integer;
begin
  if not Exec(ExpandConstant('{sys}\reg.exe'), 'export "HKLM\' + Key + '" "' + Destination + '" /y',
    '', SW_HIDE, ewWaitUntilTerminated, ExitCode) or (ExitCode <> 0) then
    RaiseException('Could not back up the existing installation registration.');
end;

procedure SaveUninstallFile(Path: string);
var
  CopyPath: string;
  Index: Integer;
begin
  CheckPath(Path, False);
  if not FileExists(Path) then Exit;
  CopyPath := Backup + '\' + ExtractFileName(Path);
  if not CopyFile(Path, CopyPath, True) or (GetSHA256OfFile(CopyPath) <> GetSHA256OfFile(Path)) then
    RaiseException('Could not back up ' + Path);
  Index := GetArrayLength(PreviousUninstallFiles);
  SetArrayLength(PreviousUninstallFiles, Index + 1);
  PreviousUninstallFiles[Index] := Path;
end;

procedure SaveRegistration;
var
  Path, Name, Key: string;
  Previous: TObsInstall;
begin
  Key := InstallRegistryKey('');
  if RegKeyExists(HKLM64, Key) then ExportRegistration(Key, Backup + '\target.reg');
  Key := InstalledAppsKey;
  if not RegKeyExists(HKLM64, Key) then Exit;
  ExportRegistration(Key, Backup + '\uninstall.reg');
  if not ReadPluginRegistration(InstallRegistryKey(''), Previous) or
    not RegQueryStringValue(HKLM64, Key, 'UninstallString', Path) then
    RaiseException('Could not read the existing plugin installation record.');
  Path := RemoveQuotes(Path);
  Name := Lowercase(ExtractFileName(Path));
  if (Previous.Mode <> Target.Mode) or
    ((Target.Mode = PortableMode) and not PathSame(Previous.Root, Target.Root)) or
    not PathSame(ExtractFileDir(Path), PluginRoot(Previous)) or (Length(Name) <> 12) or
    (Copy(Name, 1, 5) <> 'unins') or (Copy(Name, 9, 4) <> '.exe') or
    (StrToIntDef(Copy(Name, 6, 3), -1) < 0) then
    RaiseException('Uninstall the existing copy from Windows Installed apps before continuing.');
  PreviousUninstallDir := ExtractFileDir(Path);
  SaveUninstallFile(Path);
  SaveUninstallFile(ChangeFileExt(Path, '.dat'));
  SaveUninstallFile(ChangeFileExt(Path, '.msg'));
end;

procedure RestoreRegistration(Key, Name: string);
var
  Saved, Current: string;
  ExitCode: Integer;
begin
  Saved := Backup + '\' + Name;
  if RegKeyExists(HKLM64, Key) then begin
    if FileExists(Saved) then begin
      Current := ExpandConstant('{tmp}\current.reg');
      ExportRegistration(Key, Current);
      if GetSHA256OfFile(Current) = GetSHA256OfFile(Saved) then Exit;
    end;
    if not RegDeleteKeyIncludingSubkeys(HKLM64, Key) then
      RaiseException('Could not clear an incomplete installation registration.');
  end;
  if FileExists(Saved) and
    (not Exec(ExpandConstant('{sys}\reg.exe'), 'import "' + Saved + '"', '', SW_HIDE, ewWaitUntilTerminated, ExitCode) or
      (ExitCode <> 0)) then
    RaiseException('Could not restore the previous installation registration.');
end;

procedure InstallPayload;
var
  I: Integer;
  Key, Path: string;
begin
  { Inno does not restore overwritten files and allows skipping failed copies.
    Commit the payload as one unit and let Inno own its install/uninstall records. }
  ExtractTemporaryFile(ModuleFile);
  ExtractTemporaryFile('LICENSE');
  RequireClosedObs;
  CheckPath(Backup, True);
  EnsureDirectory(ExtractFileDir(Backup));
  if not CreateDir(Backup) then RaiseException('Could not create the rollback directory: ' + Backup);
  BackupCreated := True;
  SavePreviousFiles;
  SaveRegistration;
  Key := InstallRegistryKey('');
  Replacing := True;

  for I := 0 to GetArrayLength(Files) - 1 do begin
    if (Files[I].PayloadHash = '') and (Files[I].PreviousHash = '') then Continue;
    RequireOriginal(I);
    Path := Files[I].Path;
    if Files[I].PayloadHash <> '' then
      ReplaceFile(AddBackslash(ExpandConstant('{tmp}')) + ExtractFileName(Path), Path, Files[I].PayloadHash)
    else if not DeleteFile(Path) then
      RaiseException('Could not remove the old plugin file: ' + Path);
    Files[I].Changed := True;
    if Files[I].PayloadHash <> '' then Log('Installed plugin file ' + Path)
    else Log('Removed old plugin file ' + Path);
  end;

  if (PreviousUninstallDir <> '') and not PathSame(PreviousUninstallDir, ExpandConstant('{app}')) then
    for I := 0 to GetArrayLength(PreviousUninstallFiles) - 1 do begin
      Path := PreviousUninstallFiles[I];
      CheckReplaceable(Path);
      if (GetSHA256OfFile(Path) <> GetSHA256OfFile(Backup + '\' + ExtractFileName(Path))) or not DeleteFile(Path) then
        RaiseException('Could not remove the previous uninstaller file: ' + Path);
    end;

  if not RegWriteStringValue(HKLM64, Key, 'Root', Target.Root) or
    not RegWriteDWordValue(HKLM64, Key, 'Mode', Target.Mode) or
    not RegWriteDWordValue(HKLM64, Key, 'Major', Target.Major) then
    RaiseException('Could not register the selected OBS installation.');
end;

procedure RemoveEmptyDir(Path: string);
begin
  if (GetAttributes(Path) and $410) = $10 then RemoveDir(Path);
end;

procedure RemoveOldDirectories;
var
  I: Integer;
  Dir: string;
begin
  RemoveEmptyDir(PluginRoot(Target) + '\data');
  for I := 0 to GetArrayLength(Files) - 1 do begin
    if not Files[I].Changed or (Files[I].PayloadHash <> '') then Continue;
    Dir := ExtractFileDir(Files[I].Path);
    if PathSame(Dir, SharedPluginRoot + '\bin\64bit') then begin
      RemoveEmptyDir(Dir);
      RemoveEmptyDir(ExtractFileDir(Dir));
    end
    else if not PathSame(Dir, Target.Root + '\obs-plugins\64bit') and
      not PathSame(Dir, PluginRoot(Target)) then begin
      RemoveEmptyDir(Dir + '\data');
      RemoveEmptyDir(Dir);
    end;
  end;
  if (PreviousUninstallDir <> '') and not PathSame(PreviousUninstallDir, ExpandConstant('{app}')) then
    RemoveEmptyDir(PreviousUninstallDir);
end;

procedure CurStepChanged(Step: TSetupStep);
begin
  if Step = ssInstall then InstallPayload;
  if Step = ssPostInstall then begin
    Installed := True;
    RemoveOldDirectories;
  end;
end;

procedure CurPageChanged(PageID: Integer);
begin
  if PageID = wpLicense then
    WizardForm.NextButton.Caption := SetupMessage(msgButtonInstall);
end;

procedure RestoreFile(Index: Integer);
var
  Path, CopyPath: string;
begin
  Path := Files[Index].Path;
  CheckPath(Path, False);
  if Files[Index].PreviousHash = '' then begin
    if FileExists(Path) and not DeleteFile(Path) then RaiseException('Could not remove ' + Path);
    Exit;
  end;
  if FileExists(Path) and (CompareText(GetSHA256OfFile(Path), Files[Index].PreviousHash) = 0) then Exit;

  CopyPath := Backup + '\' + Files[Index].BackupName;
  CheckPath(CopyPath, False);
  ReplaceFile(CopyPath, Path, Files[Index].PreviousHash);
end;

function RollBack: string;
var
  I: Integer;
  Path, CopyPath, Hash: string;
begin
  Result := '';
  for I := GetArrayLength(Files) - 1 downto 0 do
    if Files[I].Changed then begin
      try
        RestoreFile(I);
      except
        Result := Result + #13#10 + GetExceptionMessage;
      end;
    end;
  for I := 0 to GetArrayLength(PreviousUninstallFiles) - 1 do begin
    try
      Path := PreviousUninstallFiles[I];
      CopyPath := Backup + '\' + ExtractFileName(Path);
      Hash := GetSHA256OfFile(CopyPath);
      CheckPath(Path, False);
      if not FileExists(Path) or (GetSHA256OfFile(Path) <> Hash) then ReplaceFile(CopyPath, Path, Hash);
    except
      Result := Result + #13#10 + GetExceptionMessage;
    end;
  end;
  try
    RestoreRegistration(InstallRegistryKey(''), 'target.reg');
  except
    Result := Result + #13#10 + GetExceptionMessage;
  end;
  try
    RestoreRegistration(InstalledAppsKey, 'uninstall.reg');
  except
    Result := Result + #13#10 + GetExceptionMessage;
  end;
  if Result = '' then begin
    RegDeleteKeyIfEmpty(HKLM64, InstallsKey);
    RegDeleteKeyIfEmpty(HKLM64, '{#RegistryRoot}');
  end;
end;

procedure DeinitializeSetup;
var
  I: Integer;
  Errors, Instructions: string;
  Notes: TArrayOfString;
begin
  if Replacing and not Installed then begin
    Errors := RollBack;
    if Errors <> '' then begin
      Errors := 'Setup could not restore the previous installation.' + Errors + #13#10 +
        'Recovery files are in ' + Backup;
      Instructions := Errors + #13#10#13#10 + 'Close OBS Studio before restoring these files.' + #13#10;
      for I := 0 to GetArrayLength(Files) - 1 do
        if Files[I].PreviousHash <> '' then
          Instructions := Instructions + Files[I].BackupName + ' -> ' + Files[I].Path + #13#10;
      for I := 0 to GetArrayLength(PreviousUninstallFiles) - 1 do
        Instructions := Instructions + ExtractFileName(PreviousUninstallFiles[I]) + ' -> ' + PreviousUninstallFiles[I] + #13#10;
      Instructions := Instructions + 'Import any saved .reg files as an administrator.';
      SetArrayLength(Notes, 1);
      Notes[0] := Instructions;
      Log(Instructions);
      if not SaveStringsToUTF8File(Backup + '\Recovery.txt', Notes, False) then
        Log('Could not write recovery instructions.');
      SuppressibleMsgBox(Errors, mbError, MB_OK, IDOK);
      Exit;
    end;
    Log('Previous plugin files and registration restored.');
  end;
  if BackupCreated then
    if ((GetAttributes(Backup) and $410) <> $10) or not DelTree(Backup, True, True, False) then
      Log('Could not remove the temporary rollback files: ' + Backup);
  if not Installed then
    for I := GetArrayLength(CreatedDirs) - 1 downto 0 do RemoveDir(CreatedDirs[I]);
end;

function InitializeUninstall: Boolean;
var
  Keys: TArrayOfString;
  I: Integer;
  AppDir: string;
begin
  Result := False;
  try
    RequireClosedObs;
    UninstallGate := CreateMutex(0, False, 'Global\FaderSyncPluginSetup');
    if UninstallGate = 0 then RaiseException('Could not lock the plugin installation.');
    if DLLGetLastError = 183 then RaiseException('Close the other plugin setup or uninstaller before continuing.');
    AppDir := ExpandConstant('{app}');
    CheckPath(AppDir, True);
    if RegGetSubkeyNames(HKLM64, InstallsKey, Keys) then
      for I := 0 to GetArrayLength(Keys) - 1 do
        if ReadPluginRegistration(InstallsKey + '\' + Keys[I], Target) and PathSame(PluginRoot(Target), AppDir) then begin
          Result := True;
          Exit;
        end;
    RaiseException('The plugin installation record is missing.');
  except
    if UninstallGate <> 0 then CloseHandle(UninstallGate);
    UninstallGate := 0;
    SuppressibleMsgBox(GetExceptionMessage, mbError, MB_OK, IDOK);
  end;
end;

function OpenPluginForRemoval(Path: string): THandle;
var
  KnownFile: Boolean;
  ErrorCode: Integer;
begin
  CheckPath(Path, False);
  KnownFile := FileExists(Path);
  if KnownFile then CheckPluginOwner(Path);
  Result := OpenFile(Path, $10000, 1, 0, 3, $200000, 0);
  if Result = THandle(-1) then begin
    ErrorCode := DLLGetLastError;
    if (ErrorCode <> 2) and (ErrorCode <> 3) then
      RaiseException('Could not open the plugin file for removal: ' + Path + '. ' + SysErrorMessage(ErrorCode));
    Result := 0;
  end
  else if not KnownFile then begin
    CloseHandle(Result);
    RaiseException('A plugin file appeared during removal: ' + Path);
  end;
end;

function SetRemoval(Handle: THandle; DeleteOnClose: Byte): Boolean;
begin
  if Handle = 0 then Result := True
  else Result := SetFileInformationByHandle(Handle, 4, DeleteOnClose, SizeOf(DeleteOnClose)) <> 0;
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Binary, License: THandle;
  ErrorCode: Integer;
begin
  if Step <> usUninstall then Exit;
  RequireClosedObs;
  // Reserve delete access to both files before either can become delete-pending.
  Binary := OpenPluginForRemoval(ModuleDir(Target) + '\' + ModuleFile);
  try
    License := OpenPluginForRemoval(PluginRoot(Target) + '\LICENSE');
    try
      if not SetRemoval(License, 1) then
        RaiseException('Could not remove the plugin license. ' + SysErrorMessage(DLLGetLastError));
      if not SetRemoval(Binary, 1) then begin
        ErrorCode := DLLGetLastError;
        if not SetRemoval(License, 0) then
          RaiseException('Could not cancel removal of the plugin license. ' + SysErrorMessage(DLLGetLastError));
        RaiseException('Could not remove the plugin binary. ' + SysErrorMessage(ErrorCode));
      end;
    finally
      if License <> 0 then CloseHandle(License);
    end;
  finally
    if Binary <> 0 then CloseHandle(Binary);
  end;
end;

procedure DeinitializeUninstall;
begin
  if UninstallGate <> 0 then CloseHandle(UninstallGate);
end;
