type
  TObsInstall = record
    Root: string;
    Version: string;
    Major: Integer;
    Mode: Integer;
  end;

var
  Installs: array of TObsInstall;
  Target: TObsInstall;
  TargetPage: TInputDirWizardPage;
  Instances: TNewComboBox;
  StatusLabel, LocationLabel: TNewStaticText;
  Modes: TNewComboBox;
  ObsArgument, PreviewRoot: string;
  ModeArgument: Integer;
  Refreshing: Boolean;

function GetLongPathName(Path, Buffer: string; Size: DWORD): DWORD;
  external 'GetLongPathNameW@kernel32.dll stdcall setuponly';

function NormalizeRoot(Path: string): string;
var
  Expanded: string;
  Size: DWORD;
begin
  StringChangeEx(Path, '/', '\', True);
  Result := RemoveBackslashUnlessRoot(ExpandFileName(Trim(Path)));
  if Copy(Result, 2, 2) <> ':\' then Exit;
  // The same OBS folder must keep its AppId when Windows supplies an 8.3 path.
  Size := GetLongPathName(Result, '', 0);
  if Size = 0 then Exit;
  Expanded := StringOfChar(#0, Size);
  Size := GetLongPathName(Result, Expanded, Size);
  if (Size > 0) and (Size < Length(Expanded)) then Result := Copy(Expanded, 1, Size);
end;

function HasPortableMarker(Root: string): Boolean;
begin
  Result := FileExists(Root + '\portable_mode') or FileExists(Root + '\portable_mode.txt') or
    FileExists(Root + '\obs_portable_mode') or FileExists(Root + '\obs_portable_mode.txt');
end;

function ReadX64Image(Path: string; var Image: AnsiString): Boolean;
var
  PE: Int64;
begin
  Result := False;
  if not LoadStringFromFile(Path, Image) or (Length(Image) < 64) then Exit;
  if (Image[1] <> 'M') or (Image[2] <> 'Z') then Exit;
  PE := 1 + Ord(Image[61]) + 256 * Ord(Image[62]) + 65536 * Ord(Image[63]) +
    Int64(16777216) * Ord(Image[64]);
  if (PE + 5 > Length(Image)) or (Copy(Image, PE, 4) <> 'PE' + #0 + #0) then Exit;
  Result := (Ord(Image[PE + 4]) = $64) and (Ord(Image[PE + 5]) = $86);
end;

function ReadObsInstall(Path: string; Mode: Integer; var Install: TObsInstall): Boolean;
var
  Major, Minor, Revision, Build: Word;
  Image: AnsiString;
begin
  Result := False;
  Install.Root := '';
  if Trim(Path) = '' then Exit;
  Path := NormalizeRoot(Path);
  if (Length(Path) < 3) or (Copy(Path, 2, 2) <> ':\') then Exit;
  if not GetVersionComponents(Path + ObsExe, Major, Minor, Revision, Build) or
    not ReadX64Image(Path + ObsExe, Image) then Exit;

  if HasPortableMarker(Path) then Mode := PortableMode;
  Install.Root := Path;
  Install.Major := Major;
  Install.Version := Format('%d.%d.%d', [Major, Minor, Revision]);
  Install.Mode := Mode;
  Result := True;
end;

function FindInstall(Root: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to GetArrayLength(Installs) - 1 do
    if PathSame(Installs[I].Root, Root) then begin
      Result := I;
      Exit;
    end;
end;

procedure AddInstall(Path: string; Mode: Integer);
var
  Install: TObsInstall;
  I: Integer;
begin
  if not ReadObsInstall(Path, Mode, Install) then Exit;
  I := FindInstall(Install.Root);
  if I >= 0 then Exit;
  I := GetArrayLength(Installs);
  SetArrayLength(Installs, I + 1);
  Installs[I] := Install;
  Log('Detected OBS ' + Install.Version + ' at ' + Install.Root);
end;

procedure AddRegistryPath(RootKey: Integer; Key, Value: string);
var
  Root: string;
begin
  if RegQueryStringValue(RootKey, Key, Value, Root) then AddInstall(Root, StandardMode);
end;

function VdfValue(Line, Key: string): string;
var
  CloseQuote: Integer;
begin
  Result := '';
  Line := Trim(Line);
  if CompareText(Copy(Line, 1, Length(Key) + 2), '"' + Key + '"') <> 0 then Exit;
  Line := Trim(Copy(Line, Length(Key) + 3, Length(Line)));
  if Copy(Line, 1, 1) <> '"' then Exit;
  Delete(Line, 1, 1);
  CloseQuote := Pos('"', Line);
  if CloseQuote <= 1 then Exit;
  Result := Copy(Line, 1, CloseQuote - 1);
  StringChangeEx(Result, '\\', '\', True);
end;

procedure AddSteamLibrary(Root: string);
var
  Lines: TArrayOfString;
  I: Integer;
  Folder: string;
begin
  Root := NormalizeRoot(Root) + '\steamapps';
  if not LoadStringsFromFile(Root + '\appmanifest_1905180.acf', Lines) then Exit;
  for I := 0 to GetArrayLength(Lines) - 1 do begin
    Folder := VdfValue(Lines[I], 'installdir');
    if (Folder <> '') and (ExtractFileName(Folder) = Folder) and
      (Folder <> '.') and (Folder <> '..') then begin
      AddInstall(Root + '\common\' + Folder, StandardMode);
      Exit;
    end;
  end;
end;

procedure AddSteam(Root: string);
var
  Lines: TArrayOfString;
  I: Integer;
  LibraryPath: string;
begin
  if Root = '' then Exit;
  Root := NormalizeRoot(Root);
  AddSteamLibrary(Root);
  if not LoadStringsFromFile(Root + '\steamapps\libraryfolders.vdf', Lines) then Exit;
  for I := 0 to GetArrayLength(Lines) - 1 do begin
    LibraryPath := VdfValue(Lines[I], 'path');
    if LibraryPath <> '' then AddSteamLibrary(LibraryPath);
  end;
end;

function ReadPluginRegistration(Key: string; var Install: TObsInstall): Boolean;
var
  Mode, Major: Cardinal;
begin
  Result := RegQueryStringValue(HKLM64, Key, 'Root', Install.Root) and
    RegQueryDWordValue(HKLM64, Key, 'Mode', Mode) and RegQueryDWordValue(HKLM64, Key, 'Major', Major);
  if Result then begin
    Install.Mode := Mode;
    Install.Major := Major;
  end;
end;

procedure DetectInstallations;
var
  Keys: TArrayOfString;
  I: Integer;
  Registered: TObsInstall;
  Root: string;
begin
  if RegGetSubkeyNames(HKLM64, InstallsKey, Keys) then
    for I := 0 to GetArrayLength(Keys) - 1 do
      if ReadPluginRegistration(InstallsKey + '\' + Keys[I], Registered) then
        AddInstall(Registered.Root, Registered.Mode);

  AddRegistryPath(HKLM64, 'SOFTWARE\OBS Studio', '');
  AddRegistryPath(HKLM32, 'SOFTWARE\OBS Studio', '');
  AddRegistryPath(HKCU, 'SOFTWARE\OBS Studio', '');
  AddRegistryPath(HKLM64, UninstallKey + 'OBS Studio', 'InstallLocation');
  AddRegistryPath(HKLM32, UninstallKey + 'OBS Studio', 'InstallLocation');
  AddRegistryPath(HKLM32, UninstallKey + 'Steam App 1905180', 'InstallLocation');
  AddRegistryPath(HKLM64, UninstallKey + 'Steam App 1905180', 'InstallLocation');
  if RegQueryStringValue(HKCU, 'SOFTWARE\Valve\Steam', 'SteamPath', Root) then AddSteam(Root);
  if RegQueryStringValue(HKLM32, 'SOFTWARE\Valve\Steam', 'InstallPath', Root) then AddSteam(Root);
  AddInstall(ExpandConstant('{pf64}\obs-studio'), StandardMode);
  AddInstall(ExpandConstant('{localappdata}\Programs\obs-studio'), StandardMode);
end;

function SharedPluginRoot: string;
begin
  Result := ExpandConstant('{commonappdata}\obs-studio\plugins\') + ModuleName;
end;

function ModernPluginRoot(const Install: TObsInstall): string;
begin
  if Install.Mode = StandardMode then Result := SharedPluginRoot
  else Result := Install.Root + '\plugins\' + ModuleName;
end;

function PluginRoot(const Install: TObsInstall): string;
begin
  if (Install.Mode = PortableMode) and (Install.Major < 33) then
    Result := Install.Root + '\data\obs-plugins\' + ModuleName
  else Result := ModernPluginRoot(Install);
end;

function ModuleDir(const Install: TObsInstall): string;
begin
  if (Install.Mode = PortableMode) and (Install.Major < 33) then
    Result := Install.Root + '\obs-plugins\64bit'
  else begin
    Result := PluginRoot(Install);
    if Install.Major < 33 then Result := Result + '\bin\64bit';
  end;
end;

function RecommendedTarget: TObsInstall;
var
  I: Integer;
begin
  if not ReadObsInstall(TargetPage.Values[0], UnknownMode, Result) or (Result.Mode <> UnknownMode) then Exit;
  I := FindInstall(Result.Root);
  if I >= 0 then Result.Mode := Installs[I].Mode;
end;

function InstallationKey(const Install: TObsInstall): string;
begin
  if Install.Mode = PortableMode then
    Result := 'portable-' + GetSHA256OfUnicodeString(Lowercase(Install.Root))
  else Result := 'standard';
end;

function InstallationType(Mode: Integer): string;
begin
  if Mode = PortableMode then Result := 'Portable'
  else Result := 'Standard';
end;

function TargetError(const Install: TObsInstall; var Action: string): string;
var
  Existing: TObsInstall;
  Keys: TArrayOfString;
  Directory, Key: string;
  I: Integer;
begin
  Action := '';
  Result := '';
  if Install.Root = '' then Result := 'Select an x64 OBS Studio folder containing bin\64bit\obs64.exe.'
  else if Install.Major < MinimumObsMajor then
    Result := Format('{#PluginName} needs OBS Studio %d or later.', [MinimumObsMajor])
  else if Install.Mode = UnknownMode then begin
    Result := 'Choose an installation type.';
    if WizardSilent then Result := Result + ' Use /MODE=standard or /MODE=portable.';
  end
  else if (Install.Mode = StandardMode) and HasPortableMarker(Install.Root) then begin
    Result := 'This OBS folder is configured for Portable mode.';
    Action := 'Choose a different OBS folder.';
  end;
  if Result <> '' then Exit;

  Directory := PluginRoot(Install);
  Key := InstallationKey(Install);
  if RegGetSubkeyNames(HKLM64, InstallsKey, Keys) then
    for I := 0 to GetArrayLength(Keys) - 1 do begin
      if CompareText(Key, Keys[I]) = 0 then Continue;
      if not ReadPluginRegistration(InstallsKey + '\' + Keys[I], Existing) then Continue;
      if PathSame(Existing.Root, Install.Root) then
        Result := 'This OBS folder already uses a ' + InstallationType(Existing.Mode) + ' installation.'
      else if PathSame(PluginRoot(Existing), Directory) then
        Result := 'Another GoXLR Fader Sync installation uses this plugin location.';
      if Result <> '' then begin
        Action := 'Choose a different OBS folder or remove the conflicting Fader Sync copy in Installed apps.';
        Exit;
      end;
    end;

  if Install.Mode <> StandardMode then Exit;
  for I := 0 to GetArrayLength(Installs) - 1 do begin
    if (Installs[I].Mode <> StandardMode) or PathSame(Installs[I].Root, Install.Root) then Continue;
    if not ReadObsInstall(Installs[I].Root, StandardMode, Existing) then Continue;
    if (Existing.Mode <> StandardMode) or (Existing.Major < MinimumObsMajor) then Continue;
    if (Existing.Major < 33) <> (Install.Major < 33) then begin
      Result := 'OBS ' + Existing.Version + ' uses a different layout in the shared Standard plugin directory.';
      Action := 'Use a separate Portable OBS folder or resolve the conflicting Standard installations.';
      Exit;
    end;
    if (Install.Major < 33) and FileExists(Existing.Root + '\obs-plugins\64bit\' + ModuleFile) then begin
      Result := 'Another Standard OBS folder contains its own ' + ModuleFile + '.';
      Action := 'Choose that OBS folder or resolve the duplicate before continuing.';
      Exit;
    end;
  end;
end;

function SelectionError(const Install: TObsInstall): string;
var
  Alternative: TObsInstall;
  Action, Unused: string;
begin
  Result := TargetError(Install, Action);
  if Action = '' then Exit;
  Alternative := Install;
  if Install.Mode = StandardMode then Alternative.Mode := PortableMode
  else Alternative.Mode := StandardMode;
  if TargetError(Alternative, Unused) = '' then
    Action := 'Select ' + InstallationType(Alternative.Mode) + ' to continue.';
  Result := Result + ' ' + Action;
end;

function HasInstalledPlugin(const Install: TObsInstall): Boolean; forward;

procedure UpdateTarget(Sender: TObject);
var
  Preview: TObsInstall;
  Index: Integer;
  Error, Location: string;
begin
  if Refreshing then Exit;
  Refreshing := True;
  try
    if Sender = Instances then begin
      Index := Instances.ItemIndex;
      if (Index >= 0) and (Index < GetArrayLength(Installs)) then
        TargetPage.Values[0] := Installs[Index].Root
      else TargetPage.Values[0] := '';
    end;
    Preview := RecommendedTarget;
    if Instances.Visible then begin
      Index := FindInstall(Preview.Root);
      if Index < 0 then Index := GetArrayLength(Installs);
      Instances.ItemIndex := Index;
    end;
    Modes.Enabled := Preview.Root <> '';
    if (Sender = nil) and (Preview.Root <> '') and (ModeArgument <> UnknownMode) then
      Modes.ItemIndex := ModeArgument - 1
    else if (Sender = nil) or ((Sender <> Modes) and not PathSame(Preview.Root, PreviewRoot)) then
      Modes.ItemIndex := Preview.Mode - 1;
    PreviewRoot := Preview.Root;
    if WizardSilent then Exit;
    Preview.Mode := Modes.ItemIndex + 1;
    Error := SelectionError(Preview);
    if WizardForm.CurPageID = TargetPage.ID then WizardForm.NextButton.Enabled := Error = '';
    if Preview.Root = '' then StatusLabel.Caption := Error
    else begin
      StatusLabel.Caption := 'Detected OBS Studio version: ' + Preview.Version + ' (x64)';
      if Error <> '' then
        StatusLabel.Caption := StatusLabel.Caption + #13#10#13#10 + Error
      else if HasInstalledPlugin(Preview) then
        StatusLabel.Caption := StatusLabel.Caption + #13#10#13#10 + 'Setup will update the existing plugin installation.';
    end;
    StatusLabel.AdjustHeight;
    LocationLabel.Visible := Error = '';
    if LocationLabel.Visible then begin
      LocationLabel.Top := StatusLabel.Top + StatusLabel.Height + ScaleY(8);
      if (Preview.Mode = PortableMode) and (Preview.Major < 33) then Location := ModuleDir(Preview)
      else Location := PluginRoot(Preview);
      LocationLabel.Caption := 'Plugin location: ' + Location;
      LocationLabel.AdjustHeight;
    end;
  finally
    Refreshing := False;
  end;
end;

procedure InitializeWizard;
var
  I, Top: Integer;
  Multi: Boolean;
  Arg: string;
  ModeLabel: TNewStaticText;
begin
  DetectInstallations;
  ObsArgument := ExpandConstant('{param:OBS|}');
  if WizardSilent and (ObsArgument = '') and (GetArrayLength(Installs) <> 1) then begin
    Log('Specify the OBS Studio folder with /OBS="path".');
    SuppressibleMsgBox('Specify the OBS Studio folder with /OBS="path".', mbError, MB_OK, IDOK);
    Abort;
  end;
  Arg := ExpandConstant('{param:MODE|}');
  if CompareText(Arg, 'standard') = 0 then ModeArgument := StandardMode
  else if CompareText(Arg, 'portable') = 0 then ModeArgument := PortableMode
  else if Arg <> '' then begin
    if WizardSilent then RaiseException('Use /MODE=standard or /MODE=portable.')
    else RaiseException('Choose a valid installation type.');
  end;

  Multi := GetArrayLength(Installs) > 1;
  TargetPage := CreateInputDirPage(wpWelcome, 'OBS Studio', 'Choose the OBS Studio installation',
    'Setup installs the plugin for the OBS Studio folder shown below.', False, '');
  TargetPage.Add('OBS Studio folder:');
  Instances := TNewComboBox.Create(WizardForm);
  Instances.Parent := TargetPage.Surface;
  Instances.Style := csDropDownList;
  Instances.Width := TargetPage.SurfaceWidth;
  Instances.Top := TargetPage.Edits[0].Top;
  Instances.Visible := Multi;
  for I := 0 to GetArrayLength(Installs) - 1 do
    Instances.Items.Add('OBS ' + Installs[I].Version + ' - ' + Installs[I].Root);
  Instances.Items.Add('Choose another folder');
  if Multi then begin
    TargetPage.Edits[0].Top := Instances.Top + Instances.Height + ScaleY(8);
    TargetPage.Buttons[0].Top := TargetPage.Edits[0].Top;
  end;
  Top := TargetPage.Edits[0].Top + TargetPage.Edits[0].Height + ScaleY(12);
  ModeLabel := TNewStaticText.Create(WizardForm);
  ModeLabel.Parent := TargetPage.Surface;
  ModeLabel.Caption := 'Installation type:';
  Modes := TNewComboBox.Create(WizardForm);
  Modes.Parent := TargetPage.Surface;
  Modes.Style := csDropDownList;
  Modes.Items.Add(InstallationType(StandardMode));
  Modes.Items.Add(InstallationType(PortableMode));
  Modes.Top := Top;
  Modes.Left := ModeLabel.Width + ScaleX(8);
  Modes.Width := ScaleX(100);
  ModeLabel.Top := Modes.Top + (Modes.Height - ModeLabel.Height) div 2;
  ModeLabel.FocusControl := Modes;
  StatusLabel := TNewStaticText.Create(WizardForm);
  StatusLabel.Parent := TargetPage.Surface;
  StatusLabel.AutoSize := False;
  StatusLabel.WordWrap := True;
  StatusLabel.Top := Modes.Top + Modes.Height + ScaleY(14);
  StatusLabel.Width := TargetPage.SurfaceWidth;
  LocationLabel := TNewStaticText.Create(WizardForm);
  LocationLabel.Parent := TargetPage.Surface;
  LocationLabel.AutoSize := False;
  LocationLabel.ShowAccelChar := False;
  LocationLabel.WordWrap := True;
  LocationLabel.Width := TargetPage.SurfaceWidth;

  if ObsArgument <> '' then TargetPage.Values[0] := ObsArgument
  else if GetArrayLength(Installs) = 1 then TargetPage.Values[0] := Installs[0].Root;
  TargetPage.Edits[0].OnChange := @UpdateTarget;
  Modes.OnChange := @UpdateTarget;
  Instances.OnChange := @UpdateTarget;
  UpdateTarget(nil);
end;

function InstallKey(Param: string): string;
begin
  Result := InstallationKey(Target);
end;

function InstallRegistryKey(Param: string): string;
begin
  Result := InstallsKey + '\' + InstallKey('');
end;

function DisplayName(Param: string): string;
begin
  Result := '{#PluginName}';
  if Target.Mode = PortableMode then Result := Result + ' (Portable: ' + ExtractFileName(Target.Root) + ')';
end;

function NextButtonClick(PageID: Integer): Boolean;
var
  Error: string;
begin
  Result := True;
  if PageID <> TargetPage.ID then Exit;
  Target := RecommendedTarget;
  Target.Mode := Modes.ItemIndex + 1;
  Error := SelectionError(Target);
  if Error <> '' then begin
    if WizardSilent then begin
      Log(Error);
      SuppressibleMsgBox(Error, mbError, MB_OK, IDOK);
    end
    else UpdateTarget(TargetPage.Edits[0]);
    Result := False;
  end
  else WizardForm.DirEdit.Text := PluginRoot(Target);
end;
