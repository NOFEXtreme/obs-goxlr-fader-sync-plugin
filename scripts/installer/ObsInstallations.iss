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

function GetStringTypes(InfoType: DWORD; Text: string; Count: Integer; var Types: Word): LongBool;
  external 'GetStringTypeW@kernel32.dll stdcall setuponly';
function GetTextFit(DC: HDC; Text: string; Count, Width: Integer; var Fit: Integer;
  Advances: NativeUInt; var Extent: TPoint): Integer;
  external 'GetTextExtentExPointW@gdi32.dll stdcall setuponly';

function NormalizeRoot(Path: string): string;
begin
  StringChangeEx(Path, '/', '\', True);
  Result := RemoveBackslashUnlessRoot(ExpandFileName(Trim(Path)));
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

procedure DetectInstallations;
var
  Keys: TArrayOfString;
  I: Integer;
  Mode: Cardinal;
  Root, Key: string;
begin
  if RegGetSubkeyNames(HKLM64, InstallsKey, Keys) then
    for I := 0 to GetArrayLength(Keys) - 1 do begin
      Key := InstallsKey + '\' + Keys[I];
      if RegQueryStringValue(HKLM64, Key, 'Root', Root) and
        RegQueryDWordValue(HKLM64, Key, 'Mode', Mode) then AddInstall(Root, Mode);
    end;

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

function ModuleDir(const Install: TObsInstall): string;
begin
  if Install.Mode = PortableMode then begin
    if Install.Major < 33 then Result := Install.Root + '\obs-plugins\64bit'
    else Result := Install.Root + '\plugins\' + ModuleName;
  end
  else begin
    Result := SharedPluginRoot;
    if Install.Major < 33 then Result := Result + '\bin\64bit';
  end;
end;

function RecommendedTarget: TObsInstall;
var
  I, Mode: Integer;
  Root: string;
begin
  Root := TargetPage.Values[0];
  I := FindInstall(NormalizeRoot(Root));
  Mode := UnknownMode;
  if I >= 0 then Mode := Installs[I].Mode;
  ReadObsInstall(Root, Mode, Result);
end;

function TargetError(const Install: TObsInstall): string;
begin
  Result := '';
  if Install.Root = '' then Result := 'Select an x64 OBS Studio folder containing bin\64bit\obs64.exe.'
  else if Install.Major < MinimumObsMajor then
    Result := Format('{#PluginName} needs OBS Studio %d or later.', [MinimumObsMajor])
  else if Install.Mode = UnknownMode then Result := 'Choose an installation type. For silent setup use /MODE.'
  else if (Install.Mode = StandardMode) and HasPortableMarker(Install.Root) then
    Result := 'This folder has an OBS portable-mode marker. Select Portable to install for that instance.';
end;

function DisplayPath(LabelControl: TNewStaticText; Path: string): string;
var
  Measure: TBitmap;
  Types: array of Word;
  Width, Offset, Fit: Integer;
  Tail: string;
  Extent: TPoint;
begin
  Result := Path;
  Width := LabelControl.Width - 2;
  Measure := TBitmap.Create;
  try
    Measure.Canvas.Font.Assign(LabelControl.Font);
    if Measure.Canvas.TextWidth(Path) <= Width then Exit;

    SetArrayLength(Types, Length(Path));
    if not GetStringTypes(4, Path, Length(Path), Types[0]) then Exit;
    Result := '';
    Offset := 0;
    // WordWrap cannot split a long path component. Ask GDI how many characters fit in each line.
    while Offset < Length(Path) do begin
      Tail := Copy(Path, Offset + 1, Length(Path));
      if (GetTextFit(Measure.Canvas.Handle, Tail, Length(Tail), Width, Fit, 0, Extent) = 0) or
        (Fit <= 0) or (Fit >= Length(Tail)) then begin
        Result := Result + Tail;
        Break;
      end;
      // Keep low surrogates and combining marks with their preceding character.
      while (Fit > 1) and ((Types[Offset + Fit] and $1007) <> 0) do Fit := Fit - 1;
      Result := Result + Copy(Tail, 1, Fit) + #13#10;
      Offset := Offset + Fit;
    end;
  finally
    Measure.Free;
  end;
end;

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
    Preview.Mode := Modes.ItemIndex + 1;
    Error := TargetError(Preview);
    if Preview.Root = '' then StatusLabel.Caption := Error
    else begin
      StatusLabel.Caption := 'Detected OBS Studio: ' + Preview.Version;
      if Error <> '' then StatusLabel.Caption := StatusLabel.Caption + #13#10 + Error;
    end;
    StatusLabel.AdjustHeight;
    LocationLabel.Visible := Error = '';
    if LocationLabel.Visible then begin
      LocationLabel.Top := StatusLabel.Top + StatusLabel.Height + ScaleY(8);
      if Preview.Mode = StandardMode then Location := SharedPluginRoot
      else Location := ModuleDir(Preview);
      LocationLabel.Caption := 'Plugin location:' + #13#10 + DisplayPath(LocationLabel, Location);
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
  else if Arg <> '' then RaiseException('Use /MODE=standard or /MODE=portable.');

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
  Modes.Items.Add('Standard');
  Modes.Items.Add('Portable');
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
  if Target.Mode = PortableMode then
    Result := 'portable-' + GetSHA256OfUnicodeString(Lowercase(Target.Root))
  else Result := 'standard';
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
  Error := TargetError(Target);
  if Error <> '' then begin
    SuppressibleMsgBox(Error, mbError, MB_OK, IDOK);
    Result := False;
  end
  else WizardForm.DirEdit.Text := ExpandConstant('{#UninstallRoot}') + '\' + InstallKey('');
end;
