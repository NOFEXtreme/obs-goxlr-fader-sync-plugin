const
  Original120DllHash = 'c49f96845d2bc84de1e03a8210f6f99690d940a4d8d15156756f2132f2fae484';
  Original130SymbolsHash = '4d87df9f8ce7082d901ed704eed3642c39559f0b2a6028ddad8039ded7203b09';
  Original131SymbolsHash = '999a1ef9a8f61c96db839d909a38156f03e6c75f0b432c0b94c6b3f5d315c722';
  Original140SymbolsHash = '860e04d432caee9729a1f47cc5ad2ee9b7d79c66f2121df22b6b21a4fcd015aa';
  PluginSourceLine = 'Plugin source and build scripts: {#Url}';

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

var
  InstallationError: string;
  UninstallGate: THandle;

function GetAttributes(Path: string): DWORD;
  external 'GetFileAttributesW@kernel32.dll stdcall';
function OpenFile(Path: string; Access, Share: DWORD; Security: NativeUInt; Creation, Flags: DWORD; Template: THandle): THandle;
  external 'CreateFileW@kernel32.dll stdcall';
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

function InstallModuleDir(Param: string): string;
begin
  Result := ModuleDir(Target);
end;

function IsLegacyStandard: Boolean;
begin
  Result := (Target.Mode = StandardMode) and (Target.Major < 33);
end;

function IsPluginLicense(Path: string): Boolean;
var
  Lines: TArrayOfString;
  Bytes: AnsiString;
  Text, CommitPrefix, Revision: string;
  I, J: Integer;
begin
  Result := False;
  if not LoadStringsFromFile(Path, Lines) then Exit;
  CommitPrefix := PluginSourceLine + '/tree/';
  for I := 0 to GetArrayLength(Lines) - 1 do begin
    if Lines[I] = PluginSourceLine then begin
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
  if (Pos(ModuleFile + #0, Image) = 0) or (Pos('obs_module_load' + #0, Image) = 0) or
    (Pos('obs_module_set_pointer' + #0, Image) = 0) then Exit;
  Result := Pos('M'#0'a'#0'l'#0't'#0'e'#0' '#0'L'#0'i'#0'n'#0'k'#0'e'#0, Image) > 0;
  // The official 1.2.0 DLL did not include a copyright resource.
  if not Result then Result := CompareText(GetSHA256OfFile(Path), Original120DllHash) = 0;
end;

procedure CheckPluginOwner(Path: string);
var
  Owned: Boolean;
begin
  if CompareText(ExtractFileName(Path), ModuleFile) = 0 then Owned := IsPluginDll(Path)
  else Owned := IsPluginLicense(Path);
  if not Owned then RaiseException('This file does not belong to {#PluginName}: ' + Path);
end;

procedure CheckPluginFile(Path: string);
begin
  CheckPath(Path, False);
  if FileExists(Path) then CheckPluginOwner(Path);
end;

function ModulePaths(const Install: TObsInstall): TArrayOfString;
begin
  SetArrayLength(Result, 2);
  Result[0] := ModernPluginRoot(Install) + '\' + ModuleFile;
  Result[1] := Install.Root + '\obs-plugins\64bit\' + ModuleFile;
  if Install.Mode = StandardMode then begin
    SetArrayLength(Result, 3);
    Result[2] := SharedPluginRoot + '\bin\64bit\' + ModuleFile;
  end;
end;

function HasInstalledPlugin(const Install: TObsInstall): Boolean;
var
  Paths: TArrayOfString;
  I: Integer;
begin
  Paths := ModulePaths(Install);
  for I := 0 to GetArrayLength(Paths) - 1 do
    if IsPluginDll(Paths[I]) then begin
      Result := True;
      Exit;
    end;
  Result := False;
end;

procedure CheckOverride(const Paths: TArrayOfString; Dir: string; Modern: Boolean);
var
  I: Integer;
  FileName: string;
begin
  if Dir = '' then Exit;
  Dir := NormalizeRoot(Dir);
  if Modern then Dir := Dir + '\' + ModuleName;
  FileName := Dir + '\' + ModuleFile;
  for I := 0 to GetArrayLength(Paths) - 1 do
    if PathSame(FileName, Paths[I]) then Exit;
  if FileExists(FileName) then
    RaiseException('A plugin copy exists in an OBS custom plugin path. Resolve the duplicate before installing: ' + FileName);
end;

procedure RequireCurrentTarget;
var
  Current: TObsInstall;
  Error: string;
begin
  if not ReadObsInstall(Target.Root, Target.Mode, Current) or
    (Current.Major <> Target.Major) or (Current.Mode <> Target.Mode) then
    RaiseException('The selected OBS Studio installation changed. Restart Setup and select it again.');
  Error := SelectionError(Current);
  if Error <> '' then RaiseException(Error);
end;

procedure CheckInstall;
var
  Paths: TArrayOfString;
  I: Integer;
begin
  RequireClosedObs;
  RequireCurrentTarget;
  Paths := ModulePaths(Target);
  if Target.Major >= 33 then begin
    CheckOverride(Paths, GetEnv('OBS_PLUGINS_PATH'), True);
    if GetEnv('OBS_LEGACY_PLUGINS_DATA_PATH') <> '' then
      CheckOverride(Paths, GetEnv('OBS_LEGACY_PLUGINS_PATH'), False);
  end
  else if GetEnv('OBS_PLUGINS_DATA_PATH') <> '' then
    CheckOverride(Paths, GetEnv('OBS_PLUGINS_PATH'), False);
  CheckPluginFile(PluginRoot(Target) + '\LICENSE');
  for I := 0 to GetArrayLength(Paths) - 1 do CheckPluginFile(Paths[I]);
end;

function PrepareToInstall(var NeedsRestart: Boolean): string;
begin
  Result := '';
  try
    CheckInstall;
  except
    Result := GetExceptionMessage;
  end;
end;

procedure VerifyInstalledFile(Path, Hash: string);
begin
  CheckPath(Path, False);
  if not FileExists(Path) or (CompareText(GetSHA256OfFile(Path), Hash) <> 0) then
    RaiseException('Setup could not verify the installed file: ' + Path);
end;

procedure RemoveFile(Path: string);
begin
  CheckPath(Path, False);
  if not FileExists(Path) then Exit;
  if not DeleteFile(Path) then RaiseException('Could not remove the old plugin file: ' + Path);
  Log('Removed old plugin file ' + Path);
end;

procedure RemoveOriginalSymbols(Dir: string);
var
  Path, Hash: string;
begin
  Path := Dir + '\UtilityClient.pdb';
  if not FileExists(Path) or ((GetAttributes(Path) and $400) <> 0) then Exit;
  try
    Hash := Lowercase(GetSHA256OfFile(Path));
    if (Hash = Original130SymbolsHash) or (Hash = Original131SymbolsHash) or
      (Hash = Original140SymbolsHash) then RemoveFile(Path);
  except
    Log(GetExceptionMessage);
  end;
end;

procedure RemoveEmptyDir(Path: string);
begin
  if (GetAttributes(Path) and $410) = $10 then RemoveDir(Path);
end;

procedure RemoveInterruptedUninstallerCopies(Uninstaller: string);
var
  Found: TFindRec;
  Dir, Path: string;
  Expected, Bytes: AnsiString;
begin
  Dir := ExtractFileDir(Uninstaller);
  if not FindFirst(Dir + '\is-*.tmp', Found) then Exit;
  try
    // A terminated Setup can leave the complete replacement uninstaller at its temporary name.
    if not LoadStringFromFile(Uninstaller, Expected) then begin
      Log('Could not read the installed uninstaller for temporary file cleanup: ' + Uninstaller);
      Exit;
    end;
    repeat
      if ((Found.Attributes and $410) <> 0) or (Found.SizeHigh <> 0) or (Found.SizeLow <> Length(Expected)) then Continue;
      Path := Dir + '\' + Found.Name;
      if not LoadStringFromFile(Path, Bytes) then begin
        Log('Could not read the temporary uninstaller candidate: ' + Path);
        Continue;
      end;
      if Bytes = Expected then
        try
          RemoveFile(Path);
        except
          Log(GetExceptionMessage);
        end;
    until not FindNext(Found);
  finally
    FindClose(Found);
  end;
end;

procedure RemoveOldUninstallers(Dir, CurrentLog: string);
var
  Found: TFindRec;
  Path: string;
  AppId, Data, Signature: AnsiString;
begin
  if not FindFirst(Dir + '\unins???.dat', Found) then Exit;
  try
    // The 64-byte Inno log ID is followed by the full, ASCII AppId.
    Signature := 'Inno Setup Uninstall Log (b) 64-bit' + #0;
    AppId := 'FaderSyncPlugin-' + InstallKey('') + #0;
    repeat
      if (Length(Found.Name) <> 12) or (Pos(Found.Name[6], '0123456789') = 0) or
        (Pos(Found.Name[7], '0123456789') = 0) or (Pos(Found.Name[8], '0123456789') = 0) or
        ((Found.Attributes and $410) <> 0) then Continue;
      Path := Dir + '\' + Found.Name;
      if PathSame(Path, CurrentLog) then Continue;
      if not LoadStringFromFile(Path, Data) then RaiseException('Could not read the previous uninstall log: ' + Path);
      if (Copy(Data, 1, Length(Signature)) = Signature) and (Copy(Data, 65, Length(AppId)) = AppId) then begin
        RemoveFile(ChangeFileExt(Path, '.exe'));
        RemoveFile(ChangeFileExt(Path, '.msg'));
        // Keep the ownership record until the rest of this uninstaller has been removed.
        RemoveFile(Path);
      end;
    until not FindNext(Found);
  finally
    FindClose(Found);
  end;
end;

procedure CleanPluginDirectory(Dir, CurrentLog: string);
var
  License: string;
begin
  if not DirExists(Dir) then Exit;
  CheckPath(Dir, True);
  RemoveOldUninstallers(Dir, CurrentLog);
  RemoveEmptyDir(Dir + '\data');
  if not PathSame(Dir, PluginRoot(Target)) then begin
    License := Dir + '\LICENSE';
    if FileExists(License) and ((GetAttributes(License) and $400) = 0) and IsPluginLicense(License) then RemoveFile(License);
    RemoveEmptyDir(Dir);
  end;
end;

procedure RemoveObsoleteFiles;
var
  Paths: TArrayOfString;
  I: Integer;
  ActiveModule, LegacyBin, Uninstaller, CurrentLog: string;
begin
  ActiveModule := ModuleDir(Target) + '\' + ModuleFile;
  LegacyBin := Target.Root + '\obs-plugins\64bit';
  if IsPluginDll(LegacyBin + '\' + ModuleFile) then RemoveOriginalSymbols(LegacyBin);
  if Target.Mode = StandardMode then RemoveOriginalSymbols(SharedPluginRoot + '\bin\64bit');
  Paths := ModulePaths(Target);
  for I := 0 to GetArrayLength(Paths) - 1 do
    if not PathSame(Paths[I], ActiveModule) then begin
      CheckPluginFile(Paths[I]);
      RemoveFile(Paths[I]);
    end;
  Uninstaller := ExpandConstant('{uninstallexe}');
  RemoveInterruptedUninstallerCopies(Uninstaller);
  CurrentLog := ChangeFileExt(Uninstaller, '.dat');
  CleanPluginDirectory(ModernPluginRoot(Target), CurrentLog);
  CleanPluginDirectory(Target.Root + '\data\obs-plugins\' + ModuleName, CurrentLog);
  if (Target.Mode = StandardMode) and (Target.Major >= 33) then begin
    RemoveEmptyDir(SharedPluginRoot + '\bin\64bit');
    RemoveEmptyDir(SharedPluginRoot + '\bin');
  end;
end;

procedure CurStepChanged(Step: TSetupStep);
var
  Key: string;
begin
  if Step = ssInstall then CheckInstall;
  if Step <> ssPostInstall then Exit;
  try
    // Inno can finish a copy after Skip. Check both destinations before retiring the old copy.
    VerifyInstalledFile(ModuleDir(Target) + '\' + ModuleFile, ModuleHash);
    VerifyInstalledFile(PluginRoot(Target) + '\LICENSE', LicenseHash);
    Key := InstallRegistryKey('');
    if not RegWriteStringValue(HKLM64, Key, 'Root', Target.Root) or
      not RegWriteDWordValue(HKLM64, Key, 'Mode', Target.Mode) or
      not RegWriteDWordValue(HKLM64, Key, 'Major', Target.Major) then
      RaiseException('Could not register the selected OBS installation.');
    RemoveObsoleteFiles;
  except
    InstallationError := GetExceptionMessage;
    Log(InstallationError);
    if WizardSilent then SuppressibleMsgBox(InstallationError, mbError, MB_OK, IDOK);
  end;
end;

procedure CurPageChanged(PageID: Integer);
begin
  if PageID = TargetPage.ID then UpdateTarget(TargetPage.Edits[0])
  else if PageID = wpLicense then
    WizardForm.NextButton.Caption := SetupMessage(msgButtonInstall)
  else if (PageID = wpFinished) and (InstallationError <> '') then begin
    WizardForm.FinishedHeadingLabel.Caption := 'Installation incomplete';
    WizardForm.FinishedLabel.Caption := InstallationError + #13#10#13#10 + 'Resolve the problem and run Setup again.';
  end;
end;

function GetCustomSetupExitCode: Integer;
begin
  if InstallationError = '' then Result := 0 else Result := 10;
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
