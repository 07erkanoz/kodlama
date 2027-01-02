; Atölye — Windows kurulum dosyası (Inno Setup 6). CI derler:
;   iscc /DSurum=1.0.0.123 /DKaynak=<Release klasörü> /DCikti=<klasör> atolye.iss
; Kullanıcı başına kurulur (yönetici izni istemez): %LOCALAPPDATA%\Programs\Atolye.
; Uygulamanın yanında gömülü Python (python\) gelir; köprü onunla, konsolsuz çalışır.

#ifndef Surum
  #define Surum "1.0.0.0"
#endif
#ifndef Kaynak
  #define Kaynak "..\..\build\windows\x64\runner\Release"
#endif
#ifndef Cikti
  #define Cikti "."
#endif

[Setup]
AppId={{6E0B7B52-3F4A-4C2B-9C61-A7A0B1E4D2F1}
AppName=LifeOS Atölye
AppVersion={#Surum}
AppPublisher=LifeOS
AppPublisherURL=https://lifeos.com.tr/atolye
DefaultDirName={localappdata}\Programs\Atolye
DefaultGroupName=LifeOS Atölye
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
OutputDir={#Cikti}
OutputBaseFilename=atolye-windows-x64-kurulum
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\atolye.exe
Compression=lzma2/max
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
ShowLanguageDialog=auto

[Languages]
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "masaustu"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#Kaynak}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

; 154 ve öncesinin "Atölye" adlı kısayolları
[InstallDelete]
Type: files; Name: "{autoprograms}\Atölye.lnk"
Type: files; Name: "{autodesktop}\Atölye.lnk"

[Icons]
Name: "{autoprograms}\LifeOS Atölye"; Filename: "{app}\atolye.exe"
Name: "{autodesktop}\LifeOS Atölye"; Filename: "{app}\atolye.exe"; Tasks: masaustu

[Run]
Filename: "{app}\atolye.exe"; Description: "{cm:LaunchProgram,LifeOS Atölye}"; Flags: nowait postinstall skipifsilent
; Uygulama içinden güncelleme: sessiz kurulum bitince Atölye yeniden açılır.
Filename: "{app}\atolye.exe"; Flags: nowait skipifnotsilent; Check: YenidenAc

[UninstallRun]
; Köprüyü (uygulamanın Python'uyla çalışan) kapat
Filename: "powershell.exe"; Parameters: "-NoProfile -Command ""Get-Process python,pythonw -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -like '{app}\*' }} | Stop-Process -Force"""; Flags: runhidden; RunOnceId: "KopruKapat"

[Registry]
; Uygulama köprünün oturum açılışında başlaması için bu değeri yazar; kaldırınca silinir.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "AtolyeKopru"; Flags: uninsdeletevalue dontcreatekey

[Code]
function YenidenAc: Boolean;
begin
  Result := ExpandConstant('{param:YENIDENAC|0}') = '1';
end;

// Güncellemede çalışan köprü python.exe dosyalarını kilitler: önce kapatılır (uygulama açılınca yeniden başlatır).
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Kod: Integer;
begin
  Exec('powershell.exe', '-NoProfile -Command "Get-Process python,pythonw -ErrorAction SilentlyContinue | ' +
       'Where-Object { $_.Path -like ''' + ExpandConstant('{app}') + '\*'' } | Stop-Process -Force"',
       '', SW_HIDE, ewWaitUntilTerminated, Kod);
  Result := '';
end;
