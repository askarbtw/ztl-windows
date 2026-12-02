; ZTL-Windows-<version>.exe: installs the Törk Latin (ZTL) keyboard layout.
; Built by package.ps1, which passes Dist (the build's output folder), AppVersion,
; Product, Company and Copyright (all read from the .klc).

#ifndef Dist
  #define Dist "..\out"
#endif
#ifndef AppVersion
  #define AppVersion "2.0"
#endif
#ifndef Product
  #define Product "Törk Latin"
#endif
#ifndef Copyright
  #define Copyright "(c) 2025 zeinkakim.kz"
#endif
#ifndef Company
  #define Company "zeinkakim.kz"
#endif

[Setup]
AppId={{9534D843-F525-4DB4-BC8E-A694218DCEAD}
AppName=Törk Latin (ZTL) keyboard layout
AppVersion={#AppVersion}
AppVerName=Törk Latin (ZTL) keyboard layout {#AppVersion}
AppPublisher={#Company}
AppCopyright={#Copyright}
VersionInfoVersion={#AppVersion}
VersionInfoCompany={#Company}
VersionInfoDescription=Törk Latin (ZTL) keyboard layout setup
; Code signing: the same product name and version as every file the installer ships.
VersionInfoProductName={#Product}
VersionInfoProductTextVersion={#AppVersion}
UninstallDisplayName=Törk Latin (ZTL) keyboard layout
DefaultDirName={autopf}\ZTL Keyboard Layout
; The welcome page says what Setup changes (the language list) before it changes it.
DisableWelcomePage=no
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=admin
; x86compatible covers 32-bit Windows 10, x64 and Arm64. 64-bit mode on x64 and on every Arm64 Windows.
ArchitecturesAllowed=x86compatible
ArchitecturesInstallIn64BitMode=x64compatible or arm64
MinVersion=10.0
OutputBaseFilename=ZTL-Windows-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ShowLanguageDialog=no
LanguageDetectionMethod=uilanguage
SetupLogging=yes
CloseApplications=no
RestartIfNeededByRun=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"

[Messages]
en.WelcomeLabel2=This will install [name/ver] on your computer.%n%nThe layout goes under Kazakh in your keyboards. If Kazakh is not among your languages, Setup adds it, with Törk Latin as its keyboard. Uninstalling removes the layout, and removes Kazakh again if nothing else was added under it.%n%nSetup sends nothing over the network.
ru.WelcomeLabel2=Будет установлена программа [name/ver].%n%nРаскладка добавляется в казахский язык. Если казахского языка нет в вашем списке, установщик добавит его с раскладкой Törk Latin. При удалении раскладка удаляется, а казахский язык убирается, если в нём не появилось других раскладок.%n%nУстановщик ничего не передаёт по сети.

[CustomMessages]
en.Done=The Törk Latin layout is installed under Kazakh.%n%nSign out of Windows and sign in again. Then switch keyboards with Win+Space.
ru.Done=Раскладка Törk Latin установлена в казахский язык.%n%nВыйдите из Windows и войдите снова. Затем переключайте раскладки клавишами Win+Пробел.
en.DoneManual=The layout is installed, but it could not be added to your keyboards automatically.%n%nOpen Settings, then Time and language, then Language and region. Add Kazakh if it is not in the list. Next to Kazakh choose Language options, then Add a keyboard, and pick Törk Latin. Then sign out and sign in again.
ru.DoneManual=Раскладка установлена, но её не удалось добавить в ваши раскладки автоматически.%n%nОткройте Параметры, Время и язык, Язык и регион. Добавьте казахский язык, если его нет в списке. Рядом с казахским языком выберите Параметры языка, затем Добавить клавиатуру и выберите Törk Latin. Затем выйдите из Windows и войдите снова.
en.OldFound=An older Törk Latin layout (tlatin.dll) is installed on this PC. Its letters are the older ones. The new layout is installed beside it and does not change it. You can remove the older one in Settings, Apps.
ru.OldFound=На этом компьютере установлена старая раскладка Törk Latin (tlatin.dll) со старыми буквами. Новая раскладка устанавливается рядом и её не меняет. Старую можно удалить в Параметры, Приложения.

en.OtherUser=The layout was installed for another Windows account. It has been removed from this PC, but that account may still list it among its keyboards: remove it there in Settings, Time and language.
ru.OtherUser=Раскладка была установлена для другой учётной записи Windows. Она удалена с компьютера, но в той учётной записи она может остаться в списке раскладок: удалите её там в Параметры, Время и язык.

[Files]
; The layout file for the machine's own processor, checked ARM first.
Source: "{#Dist}\dll\arm64\kbdztl.dll"; DestDir: "{sys}"; Check: UseArm64; Flags: ignoreversion restartreplace uninsrestartdelete
Source: "{#Dist}\dll\amd64\kbdztl.dll"; DestDir: "{sys}"; Check: UseAmd64; Flags: ignoreversion restartreplace uninsrestartdelete
Source: "{#Dist}\dll\x86\kbdztl.dll"; DestDir: "{sys}"; Check: UseX86; Flags: ignoreversion restartreplace uninsrestartdelete
; The 32-bit companion that 64-bit Windows keeps in SysWOW64.
Source: "{#Dist}\dll\wow64\kbdztl.dll"; DestDir: "{syswow64}"; Check: IsWin64; Flags: ignoreversion restartreplace uninsrestartdelete
; The per-user step (32-bit, runs everywhere).
Source: "{#Dist}\tools\x86\ztlsetup.exe"; DestDir: "{app}"; Flags: ignoreversion

[Code]
const
  KL_ROOT = 'SYSTEM\CurrentControlSet\Control\Keyboard Layouts';
  OUR_FILE = 'kbdztl.dll';
  OLD_FILE = 'tlatin.dll';
  LANG_HEX = '043f';
  ZTL_KEY = 'SOFTWARE\ZTL\Keyboard';
  PRODUCT_CODE = '{6247A9B0-FD98-4863-AB38-DB222C6B611F}';

var
  Klid: String;
  OldKlids: String;
  PerUserOk: Boolean;

function UseArm64: Boolean;
begin
  Result := IsArm64;
end;

function UseAmd64: Boolean;
begin
  Result := (not IsArm64) and IsX64OS;
end;

function UseX86: Boolean;
begin
  Result := not IsWin64;
end;

function HKLMView: Integer;
begin
  if IsWin64 then Result := HKLM64 else Result := HKLM;
end;

function LayoutText: String;
begin
  Result := 'T' + #$00F6 + 'rk Latin';
end;

{ Every KLID under Keyboard Layouts whose Layout File is FileName, space-separated. }
function FindByFile(FileName: String): String;
var
  Names: TArrayOfString;
  I: Integer;
  V: String;
begin
  Result := '';
  if RegGetSubkeyNames(HKLMView, KL_ROOT, Names) then
    for I := 0 to GetArrayLength(Names) - 1 do
      if RegQueryStringValue(HKLMView, KL_ROOT + '\' + Names[I], 'Layout File', V) then
        if CompareText(Trim(V), FileName) = 0 then
          Result := Trim(Result + ' ' + Names[I]);
end;

function FirstWord(S: String): String;
var
  P: Integer;
begin
  P := Pos(' ', S);
  if P > 0 then Result := Copy(S, 1, P - 1) else Result := S;
end;

{ The first A0nn043F that no layout uses. }
function FreeKlid: String;
var
  N: Integer;
  K: String;
begin
  Result := '';
  for N := 1 to 255 do
  begin
    K := 'a0' + Lowercase(Format('%.2x', [N])) + LANG_HEX;
    if not RegKeyExists(HKLMView, KL_ROOT + '\' + K) then
    begin
      Result := K;
      Exit;
    end;
  end;
end;

{ One more than the highest Layout Id any layout uses, as four hex digits. }
function NextLayoutId: String;
var
  Names: TArrayOfString;
  I, V, Max: Integer;
  S: String;
begin
  Max := 0;
  if RegGetSubkeyNames(HKLMView, KL_ROOT, Names) then
    for I := 0 to GetArrayLength(Names) - 1 do
      if RegQueryStringValue(HKLMView, KL_ROOT + '\' + Names[I], 'Layout Id', S) then
      begin
        V := StrToIntDef('$' + Trim(S), 0);
        if V > Max then Max := V;
      end;
  if Max + 1 > $0FFF then
    RaiseException('No free keyboard Layout Id');
  Result := Lowercase(Format('%.4x', [Max + 1]));
end;

procedure RegisterLayout;
var
  Existing, Others, Key, LayoutId: String;
begin
  Existing := FindByFile(OUR_FILE);
  if Existing <> '' then
  begin
    Klid := FirstWord(Existing);
    { A repair: keep the first entry, drop any duplicate so one registration remains. }
    Others := Trim(Copy(Existing, Length(Klid) + 1, Length(Existing)));
    while Others <> '' do
    begin
      Log('ZTL: removing duplicate registration ' + FirstWord(Others));
      RegDeleteKeyIncludingSubkeys(HKLMView, KL_ROOT + '\' + FirstWord(Others));
      Others := Trim(Copy(Others, Length(FirstWord(Others)) + 1, Length(Others)));
    end;
  end
  else
    Klid := FreeKlid;
  if Klid = '' then
    RaiseException('No free keyboard layout number');
  Key := KL_ROOT + '\' + Klid;
  if not RegQueryStringValue(HKLMView, Key, 'Layout Id', LayoutId) or (Trim(LayoutId) = '') then
    LayoutId := NextLayoutId;
  if not (RegWriteStringValue(HKLMView, Key, 'Layout File', OUR_FILE) and
          RegWriteStringValue(HKLMView, Key, 'Layout Text', LayoutText) and
          RegWriteExpandStringValue(HKLMView, Key, 'Layout Display Name', '@%SystemRoot%\system32\' + OUR_FILE + ',-1000') and
          RegWriteStringValue(HKLMView, Key, 'Layout Id', LayoutId) and
          RegWriteStringValue(HKLMView, Key, 'Layout Product Code', PRODUCT_CODE) and
          RegWriteStringValue(HKLMView, ZTL_KEY, 'KLID', Klid) and
          RegWriteStringValue(HKLMView, ZTL_KEY, 'LayoutId', LayoutId)) then
    RaiseException('Could not write the keyboard layout registration');
  Log('ZTL: registered ' + Klid + ' with Layout Id ' + LayoutId);
end;

{ Copies the helper's own log into the setup log; returns the SID it reported. }
function LogHelper(Path: String): String;
var
  Lines: TArrayOfString;
  I: Integer;
begin
  Result := '';
  if LoadStringsFromFile(Path, Lines) then
    for I := 0 to GetArrayLength(Lines) - 1 do
    begin
      Log('ZTL: ' + Lines[I]);
      if Pos('ztlsetup: user ', Lines[I]) = 1 then
        Result := Trim(Copy(Lines[I], Length('ztlsetup: user ') + 1, Length(Lines[I])));
    end;
  DeleteFile(Path);
end;

procedure AddForOriginalUser;
var
  Code: Integer;
  LogPath, Sid: String;
begin
  { A shared folder, so the helper can write it when it runs as another account. }
  LogPath := ExpandConstant('{commonappdata}\ztlsetup-install.log');
  DeleteFile(LogPath);
  PerUserOk := ExecAsOriginalUser(ExpandConstant('{app}\ztlsetup.exe'),
                                  'install ' + Klid + ' "' + LogPath + '"', '',
                                  SW_HIDE, ewWaitUntilTerminated, Code) and (Code = 0);
  Sid := LogHelper(LogPath);
  if Sid <> '' then
    RegWriteStringValue(HKLMView, ZTL_KEY, 'InstalledForSid', Sid);
  Log('ZTL: per-user step for the original user: ' + IntToStr(Code) + ', ok=' + IntToStr(Ord(PerUserOk)));
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
  begin
    OldKlids := FindByFile(OLD_FILE);
    if OldKlids <> '' then
    begin
      Log('ZTL: older layout ' + OLD_FILE + ' found: ' + OldKlids + ' (reported, left as it is)');
      SuppressibleMsgBox(CustomMessage('OldFound'), mbInformation, MB_OK, IDOK);
    end;
  end
  else if CurStep = ssPostInstall then
  begin
    RegisterLayout;
    AddForOriginalUser;
  end;
end;

procedure CurPageChanged(CurPageID: Integer);
var
  S: String;
  Delta: Integer;
begin
  if CurPageID = wpFinished then
  begin
    if PerUserOk then S := CustomMessage('Done') else S := CustomMessage('DoneManual');
    { Keep Inno's own "must restart" sentence when a file was in use. }
    if WizardForm.YesRadio.Visible then
      S := S + #13#10#13#10 + FmtMessage(SetupMessage(msgFinishedRestartLabel), ['T' + #$00F6 + 'rk Latin']);
    WizardForm.FinishedLabel.Caption := S;
    Delta := WizardForm.AdjustLabelHeight(WizardForm.FinishedLabel);
    WizardForm.YesRadio.Top := WizardForm.YesRadio.Top + Delta;
    WizardForm.NoRadio.Top := WizardForm.NoRadio.Top + Delta;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  K, Rest, Sid, LogPath: String;
  Code: Integer;
begin
  if CurUninstallStep <> usUninstall then Exit;
  if RegQueryStringValue(HKLMView, ZTL_KEY, 'KLID', K) and (K <> '') then
  begin
    { The uninstaller runs as whoever elevated it. The helper leaves the keyboards
      alone unless that is the person the layout was installed for. }
    if not RegQueryStringValue(HKLMView, ZTL_KEY, 'InstalledForSid', Sid) then Sid := '';
    LogPath := ExpandConstant('{commonappdata}\ztlsetup-uninstall.log');
    DeleteFile(LogPath);
    Exec(ExpandConstant('{app}\ztlsetup.exe'), 'uninstall ' + K + ' "' + LogPath + '" "' + Sid + '"', '',
         SW_HIDE, ewWaitUntilTerminated, Code);
    LogHelper(LogPath);
    Log('ZTL: per-user removal: ' + IntToStr(Code));
    if Code = 3 then
      SuppressibleMsgBox(CustomMessage('OtherUser'), mbInformation, MB_OK, IDOK);
  end;
  { Delete every registration of our file, and nothing else. }
  Rest := FindByFile(OUR_FILE);
  while Rest <> '' do
  begin
    Log('ZTL: deleting registration ' + FirstWord(Rest));
    RegDeleteKeyIncludingSubkeys(HKLMView, KL_ROOT + '\' + FirstWord(Rest));
    Rest := Trim(Copy(Rest, Length(FirstWord(Rest)) + 1, Length(Rest)));
  end;
  RegDeleteKeyIncludingSubkeys(HKLMView, ZTL_KEY);
  RegDeleteKeyIfEmpty(HKLMView, 'SOFTWARE\ZTL');
end;
