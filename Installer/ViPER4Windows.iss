#define MyAppName "ViPER4Windows"
#define MyAppVersion "2.24.0"
#define MyAppPublisher "ViPER4Windows"
#define MyAppExeName "ViPER4Windows.exe"
; The APO DLL gets a new file name for every build, so an update never has to
; overwrite the copy Windows Audio still has loaded (which needs a reboot).
; RegisterAPODriver points the COM registration at the new file and Windows
; Audio is restarted to load it.
#define ApoDllName "ViPER4WindowsAPO-" + MyAppVersion + "-" + GetDateTimeString('yyyymmddhhnnss', '', '') + ".dll"

[Setup]
AppId={{D7E3A1B2-5F4C-4D8E-9A6B-3C2D1E0F4A5B}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion} - Projecthuman1 Edition
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\build\installer
OutputBaseFilename=ViPER4Windows_Setup
SetupIconFile=..\ViPER4Windows\assets\app_icon.ico
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}
MinVersion=10.0.17763
; No AppMutex: PrepareToInstall closes a running app itself (graceful
; "v4w-cli quit", then taskkill), so updates never stop on a "close it" box.
; Only .exe files go through Restart Manager; the APO DLL is freed by stopping
; Windows Audio instead, so no reboot is needed.
CloseApplications=force
CloseApplicationsFilter=*.exe
RestartApplications=no
ChangesEnvironment=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "addtopath"; Description: "Add v4w-cli to PATH (control ViPER4Windows from the command line)"; GroupDescription: "Command line"

[InstallDelete]
; Built-in kicks are replaced as a set (old ones may have other names)
Type: files; Name: "{app}\kicks\*.wav"

[Files]
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\v4w-cli.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\v4w-tts.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\flutter_windows.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\screen_retriever_windows_plugin.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\system_tray_plugin.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\window_manager_plugin.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\ViPER4WindowsAPO\build\Release\ViPER4WindowsAPO.dll"; DestDir: "{app}"; DestName: "{#ApoDllName}"; Flags: ignoreversion onlyifdoesntexist uninsrestartdelete
; Offline file remaster (v4w-render + bundled ffmpeg, LGPL build)
Source: "..\ViPER4WindowsAPO\build\Release\v4w-render.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\third_party\ffmpeg\bin\ffmpeg.exe"; DestDir: "{app}\ffmpeg"; Flags: ignoreversion
Source: "..\third_party\ffmpeg\bin\ffprobe.exe"; DestDir: "{app}\ffmpeg"; Flags: ignoreversion
Source: "..\third_party\ffmpeg\LICENSE.txt"; DestDir: "{app}\ffmpeg"; Flags: ignoreversion skipifsourcedoesntexist
; Cleanify Studio: the stem model runner and ONNX Runtime (MIT; the model
; itself is downloaded by the app on first use, see Demucs-NOTICE.txt)
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\v4w-stems.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\build\windows\x64\runner\Release\onnxruntime.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\ViPER4Windows\windows\onnxruntime\LICENSE.txt"; DestDir: "{app}\licenses"; DestName: "ONNXRuntime-LICENSE.txt"; Flags: ignoreversion
Source: "..\ViPER4Windows\windows\onnxruntime\ThirdPartyNotices.txt"; DestDir: "{app}\licenses"; DestName: "ONNXRuntime-ThirdPartyNotices.txt"; Flags: ignoreversion
Source: "..\ViPER4Windows\windows\onnxruntime\Demucs-NOTICE.txt"; DestDir: "{app}\licenses"; DestName: "Demucs-NOTICE.txt"; Flags: ignoreversion
; Zaagify built-in kicks (plain names, metadata stripped)
Source: "..\kicks\*.wav"; DestDir: "{app}\kicks"; Flags: ignoreversion
; RNNoise (BSD) is built into the audio driver (mic noise suppression)
Source: "..\ViPER4WindowsAPO\third_party\rnnoise\COPYING"; DestDir: "{app}\licenses"; DestName: "RNNoise-COPYING.txt"; Flags: ignoreversion
; Win11 repair script (also available as a button on the Devices page)
Source: "..\tools\Repair-ViPER4Windows.ps1"; DestDir: "{app}"; Flags: ignoreversion

[UninstallDelete]
; Versioned APO DLLs from earlier updates.
Type: files; Name: "{app}\ViPER4WindowsAPO*.dll"

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
Root: HKLM; Subkey: "SYSTEM\CurrentControlSet\Control\Session Manager\Environment"; \
  ValueType: expandsz; ValueName: "Path"; ValueData: "{olddata};{app}"; \
  Tasks: addtopath; Check: NeedsAddPath('{app}')

[Run]
; Also runs in /SILENT mode, so the in-app updater brings the app back.
Filename: "{app}\{#MyAppExeName}"; Description: "Launch ViPER4Windows"; Flags: postinstall nowait runasoriginaluser shellexec

[Messages]
FinishedLabel=Setup has finished installing [name] on your computer.%n%nWindows Audio was restarted, so the new audio driver is already active. If the sound doesn't change, open the app and use Devices → Repair all outputs.

[Code]
const
  ViperClsid = '{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}';

function NeedsAddPath(Param: String): Boolean;
var
  OrigPath: String;
begin
  if not RegQueryStringValue(HKLM,
    'SYSTEM\CurrentControlSet\Control\Session Manager\Environment',
    'Path', OrigPath) then
  begin
    Result := True;
    exit;
  end;
  Result := Pos(';' + Uppercase(Param) + ';', ';' + Uppercase(OrigPath) + ';') = 0;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ResultCode, I: Integer;
  Cli: String;
begin
  // Ask a running app to save its settings and quit (2.5.3+), then make sure.
  Cli := ExpandConstant('{app}\v4w-cli.exe');
  if FileExists(Cli) then
  begin
    Exec(Cli, 'quit', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
    for I := 1 to 20 do
    begin
      Exec(ExpandConstant('{sys}\cmd.exe'),
        '/c tasklist /fi "imagename eq ViPER4Windows.exe" | find /i "ViPER4Windows.exe"',
        '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
      if ResultCode <> 0 then Break;
      Sleep(250);
    end;
  end;
  Exec('taskkill', '/f /im ViPER4Windows.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := '';
end;

// Starts Windows Audio (a no-op if it is already running).
procedure StartAudio();
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\net.exe'), 'start AudioEndpointBuilder', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec(ExpandConstant('{sys}\net.exe'), 'start Audiosrv', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

// Restarts Windows Audio so the engine loads the newly registered APO DLL.
procedure RestartAudio();
var
  ResultCode: Integer;
begin
  // Plain service control (no PowerShell, no killing audiodg: it exits
  // together with Audiosrv). net.exe waits until the service has stopped.
  Exec(ExpandConstant('{sys}\net.exe'), 'stop Audiosrv /y', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(500);
  StartAudio();
end;

// Deletes APO DLLs from earlier installs that Windows Audio no longer uses
// (files still loaded fail to delete and are retried on the next update).
procedure DeleteOldApoDlls();
var
  FR: TFindRec;
  Dir: String;
begin
  Dir := ExpandConstant('{app}\');
  if FindFirst(Dir + 'ViPER4WindowsAPO*.dll', FR) then
  try
    repeat
      if CompareText(FR.Name, '{#ApoDllName}') <> 0 then
        DeleteFile(Dir + FR.Name);
    until not FindNext(FR);
  finally
    FindClose(FR);
  end;
  // Leftovers from older installers that queued the DLL for replace-on-reboot.
  DelTree(Dir + 'is-*.tmp', False, True, False);
end;


procedure RegisterAPODriver();
var
  DllPath, ApoRegPath, AudioPath: String;
begin
  DllPath := ExpandConstant('{app}\{#ApoDllName}');

  // Mic Mix (2.4.0+) uses the same DLL; keep its registration in step.
  if RegKeyExists(HKLM, 'SOFTWARE\Classes\CLSID\{6F1E4B2A-9C3D-4E5F-8A7B-0C1D2E3F4A5B}\InprocServer32') then
    RegWriteStringValue(HKLM, 'SOFTWARE\Classes\CLSID\{6F1E4B2A-9C3D-4E5F-8A7B-0C1D2E3F4A5B}\InprocServer32', '', DllPath);

  // COM class registration (InprocServer32)
  ApoRegPath := 'SOFTWARE\Classes\CLSID\' + ViperClsid + '\InprocServer32';
  RegWriteStringValue(HKLM, 'SOFTWARE\Classes\CLSID\' + ViperClsid, '', 'ViPER4Windows MFX');
  RegWriteStringValue(HKLM, ApoRegPath, '', DllPath);
  RegWriteStringValue(HKLM, ApoRegPath, 'ThreadingModel', 'Both');

  // APO metadata registration (AudioEngine)
  ApoRegPath := 'SOFTWARE\Classes\AudioEngine\AudioProcessingObjects\' + ViperClsid;
  RegWriteStringValue(HKLM, ApoRegPath, 'FriendlyName', 'ViPER4Windows Audio Effect');
  RegWriteStringValue(HKLM, ApoRegPath, 'Copyright', 'ViPER4Windows');
  RegWriteDWordValue(HKLM, ApoRegPath, 'MajorVersion', 1);
  RegWriteDWordValue(HKLM, ApoRegPath, 'MinorVersion', 0);
  RegWriteDWordValue(HKLM, ApoRegPath, 'Flags', 15);
  RegWriteDWordValue(HKLM, ApoRegPath, 'MinInputConnections', 1);
  RegWriteDWordValue(HKLM, ApoRegPath, 'MaxInputConnections', 1);
  RegWriteDWordValue(HKLM, ApoRegPath, 'MinOutputConnections', 1);
  RegWriteDWordValue(HKLM, ApoRegPath, 'MaxOutputConnections', 1);
  RegWriteDWordValue(HKLM, ApoRegPath, 'MaxInstances', $FFFFFFFF);
  RegWriteDWordValue(HKLM, ApoRegPath, 'NumAPOInterfaces', 1);
  RegWriteStringValue(HKLM, ApoRegPath, 'APOInterface0', '{FD7F2B29-24D0-4B5C-B177-592C39F9CA10}');

  // APO registration (Windows Audio subsystem)
  ApoRegPath := 'SOFTWARE\Microsoft\Windows\CurrentVersion\Audio\AudioProcessingObjects\' + ViperClsid;
  RegWriteDWordValue(HKLM, ApoRegPath, 'Flags', 15);

  // Disable protected audio for unsigned APO
  AudioPath := 'SOFTWARE\Microsoft\Windows\CurrentVersion\Audio';
  RegWriteDWordValue(HKLM, AudioPath, 'DisableProtectedAudioDG', 1);
end;

procedure UnregisterAPODriver();
var
  ApoRegPath, ScriptPath: String;
  ResultCode: Integer;
begin
  // Kill app if running
  Exec('taskkill', '/f /im ViPER4Windows.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);

  // Unregister ViPER from ALL audio endpoints via PowerShell
  ScriptPath := ExpandConstant('{tmp}\viper_unreg.ps1');
  SaveStringToFile(ScriptPath,
    '$viperClsid = "{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}"' + #13#10 +
    '$viperRegPath = "HKLM:\SOFTWARE\ViPER4Windows"' + #13#10 +
    '$renderPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render"' + #13#10 +
    'foreach ($ep in Get-ChildItem $renderPath -ErrorAction SilentlyContinue) {' + #13#10 +
    '    $fxPath = "$($ep.PSPath)\FxProperties"' + #13#10 +
    '    if (-not (Test-Path $fxPath)) { continue }' + #13#10 +
    '    $epId = $ep.PSChildName' + #13#10 +
    '    try {' + #13#10 +
    '        $fxRegPath = "SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render\$epId\FxProperties"' + #13#10 +
    '        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($fxRegPath, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::TakeOwnership)' + #13#10 +
    '        if ($key) {' + #13#10 +
    '            $acl = $key.GetAccessControl()' + #13#10 +
    '            $adminSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")' + #13#10 +
    '            $acl.SetOwner($adminSid)' + #13#10 +
    '            $key.SetAccessControl($acl)' + #13#10 +
    '            $key.Close()' + #13#10 +
    '        }' + #13#10 +
    '        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($fxRegPath, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::ChangePermissions)' + #13#10 +
    '        if ($key) {' + #13#10 +
    '            $acl = $key.GetAccessControl()' + #13#10 +
    '            $systemSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-18")' + #13#10 +
    '            $adminSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")' + #13#10 +
    '            $rule1 = New-Object System.Security.AccessControl.RegistryAccessRule($systemSid, "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow")' + #13#10 +
    '            $rule2 = New-Object System.Security.AccessControl.RegistryAccessRule($adminSid, "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow")' + #13#10 +
    '            $acl.AddAccessRule($rule1)' + #13#10 +
    '            $acl.AddAccessRule($rule2)' + #13#10 +
    '            $key.SetAccessControl($acl)' + #13#10 +
    '            $key.Close()' + #13#10 +
    '        }' + #13#10 +
    '    } catch {}' + #13#10 +
    '    $origSFX = $null; $origComp = $null; $origSfxNew = $null; $origMfxNew = $null' + #13#10 +
    '    if (Test-Path $viperRegPath) {' + #13#10 +
    '        $vprops = Get-ItemProperty -Path $viperRegPath -ErrorAction SilentlyContinue' + #13#10 +
    '        $origSFX = $vprops."OrigSFX_$epId"' + #13#10 +
    '        $origComp = $vprops."OrigCompMFX_$epId"' + #13#10 +
    '        $origSfxNew = $vprops."OrigSFXNew_$epId"' + #13#10 +
    '        $origMfxNew = $vprops."OrigMFXNew_$epId"' + #13#10 +
    '    }' + #13#10 +
    '    $curSFX = (Get-ItemProperty -Path $fxPath -ErrorAction SilentlyContinue)."{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5"' + #13#10 +
    '    if ($curSFX -eq $viperClsid) {' + #13#10 +
    '        if ($origSFX) { Set-ItemProperty -Path $fxPath -Name "{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5" -Value $origSFX -Type String -Force }' + #13#10 +
    '        else { Remove-ItemProperty -Path $fxPath -Name "{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5" -Force -ErrorAction SilentlyContinue }' + #13#10 +
    '    }' + #13#10 +
    '    $curComp13 = (Get-ItemProperty -Path $fxPath -ErrorAction SilentlyContinue)."{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},13"' + #13#10 +
    '    if ($curComp13 -eq $viperClsid) { Remove-ItemProperty -Path $fxPath -Name "{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},13" -Force -ErrorAction SilentlyContinue }' + #13#10 +
    '    $curComp14 = (Get-ItemProperty -Path $fxPath -ErrorAction SilentlyContinue)."{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},14"' + #13#10 +
    '    if ($curComp14 -eq $viperClsid) {' + #13#10 +
    '        if ($origComp) { Set-ItemProperty -Path $fxPath -Name "{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},14" -Value $origComp -Type String -Force }' + #13#10 +
    '        else { Remove-ItemProperty -Path $fxPath -Name "{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},14" -Force -ErrorAction SilentlyContinue }' + #13#10 +
    '    }' + #13#10 +
    '    $fxProps = Get-ItemProperty -Path $fxPath -ErrorAction SilentlyContinue' + #13#10 +
    '    $curSfxNew = $fxProps."{d3993a3f-99c2-4402-b5ec-a92a0367664b},6"' + #13#10 +
    '    $sfxHasViper = ($curSfxNew -is [array] -and $curSfxNew -contains $viperClsid) -or ($curSfxNew -eq $viperClsid)' + #13#10 +
    '    if ($sfxHasViper) {' + #13#10 +
    '        if ($origSfxNew) { $restored = $origSfxNew -split "\|"; Set-ItemProperty -Path $fxPath -Name "{d3993a3f-99c2-4402-b5ec-a92a0367664b},6" -Value $restored -Type MultiString -Force }' + #13#10 +
    '        else { Remove-ItemProperty -Path $fxPath -Name "{d3993a3f-99c2-4402-b5ec-a92a0367664b},6" -Force -ErrorAction SilentlyContinue }' + #13#10 +
    '    }' + #13#10 +
    '    $curMfxNew = $fxProps."{d3993a3f-99c2-4402-b5ec-a92a0367664b},7"' + #13#10 +
    '    $mfxHasViper = ($curMfxNew -is [array] -and $curMfxNew -contains $viperClsid) -or ($curMfxNew -eq $viperClsid)' + #13#10 +
    '    if ($mfxHasViper) {' + #13#10 +
    '        if ($origMfxNew) { $restored = $origMfxNew -split "\|"; Set-ItemProperty -Path $fxPath -Name "{d3993a3f-99c2-4402-b5ec-a92a0367664b},7" -Value $restored -Type MultiString -Force }' + #13#10 +
    '        else { Remove-ItemProperty -Path $fxPath -Name "{d3993a3f-99c2-4402-b5ec-a92a0367664b},7" -Force -ErrorAction SilentlyContinue }' + #13#10 +
    '    }' + #13#10 +
    '    if (Test-Path $viperRegPath) {' + #13#10 +
    '        Remove-ItemProperty -Path $viperRegPath -Name "OrigSFX_$epId" -Force -ErrorAction SilentlyContinue' + #13#10 +
    '        Remove-ItemProperty -Path $viperRegPath -Name "OrigCompMFX_$epId" -Force -ErrorAction SilentlyContinue' + #13#10 +
    '        Remove-ItemProperty -Path $viperRegPath -Name "OrigSFXNew_$epId" -Force -ErrorAction SilentlyContinue' + #13#10 +
    '        Remove-ItemProperty -Path $viperRegPath -Name "OrigMFXNew_$epId" -Force -ErrorAction SilentlyContinue' + #13#10 +
    '    }' + #13#10 +
    '}' + #13#10 +
    '# Mic Mix: restore every microphone it was set up on' + #13#10 +
    '$micBk = "HKLM:\SOFTWARE\ViPER4Windows\MicMixBackup"' + #13#10 +
    '$micNames = @("{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5", "{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},13", "{d3993a3f-99c2-4402-b5ec-a92a0367664b},5", "{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5", "{9e6136e0-57ab-4949-b57a-3627be142855},100")' + #13#10 +
    'if (Test-Path $micBk) {' + #13#10 +
    '    foreach ($b in Get-ChildItem $micBk) {' + #13#10 +
    '        $fxPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture\$($b.PSChildName)\FxProperties"' + #13#10 +
    '        if (-not (Test-Path $fxPath)) { continue }' + #13#10 +
    '        $absent = $b.GetValue("__absent")' + #13#10 +
    '        foreach ($n in $micNames) {' + #13#10 +
    '            if ($b.GetValueNames() -contains $n) { Set-ItemProperty -Path $fxPath -Name $n -Value $b.GetValue($n) -Type $b.GetValueKind($n).ToString() -Force }' + #13#10 +
    '            elseif ($absent -contains $n) { Remove-ItemProperty -Path $fxPath -Name $n -Force -ErrorAction SilentlyContinue }' + #13#10 +
    '        }' + #13#10 +
    '    }' + #13#10 +
    '}' + #13#10 +
    'Remove-Item "HKLM:\SOFTWARE\Classes\CLSID\{6F1E4B2A-9C3D-4E5F-8A7B-0C1D2E3F4A5B}" -Recurse -Force -ErrorAction SilentlyContinue' + #13#10 +
    'Remove-Item "HKLM:\SOFTWARE\Classes\AudioEngine\AudioProcessingObjects\{6F1E4B2A-9C3D-4E5F-8A7B-0C1D2E3F4A5B}" -Recurse -Force -ErrorAction SilentlyContinue' + #13#10 +
    'if (Test-Path $viperRegPath) { Remove-Item $viperRegPath -Recurse -Force -ErrorAction SilentlyContinue }' + #13#10,
    False);
  Exec('powershell', '-NoProfile -ExecutionPolicy Bypass -File "' + ScriptPath + '"',
       '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  DeleteFile(ScriptPath);

  // Remove COM CLSID registration
  ApoRegPath := 'SOFTWARE\Classes\CLSID\' + ViperClsid;
  if RegKeyExists(HKLM, ApoRegPath) then
    RegDeleteKeyIncludingSubkeys(HKLM, ApoRegPath);

  // Remove AudioEngine APO metadata
  ApoRegPath := 'SOFTWARE\Classes\AudioEngine\AudioProcessingObjects\' + ViperClsid;
  if RegKeyExists(HKLM, ApoRegPath) then
    RegDeleteKeyIncludingSubkeys(HKLM, ApoRegPath);

  // Remove Audio subsystem APO registration
  ApoRegPath := 'SOFTWARE\Microsoft\Windows\CurrentVersion\Audio\AudioProcessingObjects\' + ViperClsid;
  if RegKeyExists(HKLM, ApoRegPath) then
    RegDeleteKeyIncludingSubkeys(HKLM, ApoRegPath);

  // Remove DisableProtectedAudioDG
  RegDeleteValue(HKLM, 'SOFTWARE\Microsoft\Windows\CurrentVersion\Audio', 'DisableProtectedAudioDG');

  // sc.exe is non-interactive; net.exe prompts for confirmation when stopping
  // services with running dependents, which deadlocks under SW_HIDE.
  Exec('sc', 'stop Audiosrv', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(2000);
  Exec('sc', 'start Audiosrv', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    RegisterAPODriver();
    RestartAudio();
    DeleteOldApoDlls();
  end;
end;

// Safety net: Windows Audio must never stay stopped, even if Setup fails or
// is cancelled after PrepareToInstall (starting a running service is a no-op).
procedure DeinitializeSetup();
begin
  StartAudio();
end;

procedure RemoveAutostartShortcut();
var
  StartupVbs: String;
  ResultCode: Integer;
begin
  StartupVbs := ExpandConstant('{userappdata}\Microsoft\Windows\Start Menu\Programs\Startup\ViPER4Windows.vbs');
  if FileExists(StartupVbs) then
    DeleteFile(StartupVbs);
  // "Start with Windows" logon task (2.5.5+).
  Exec(ExpandConstant('{sys}\schtasks.exe'), '/Delete /TN "ViPER4Windows" /F', '',
    SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure RemoveUserData();
var
  UserDir, ProgramDataDir: String;
begin
  UserDir := ExpandConstant('{userappdata}\ViPER4Windows');
  ProgramDataDir := ExpandConstant('{commonappdata}\ViPER4Windows');
  if DirExists(UserDir) then
    DelTree(UserDir, True, True, True);
  if DirExists(ProgramDataDir) then
    DelTree(ProgramDataDir, True, True, True);
end;

var
  RemoveUserDataChosen: Boolean;

function InitializeUninstall(): Boolean;
var
  Response: Integer;
  Labels: TArrayOfString;
begin
  SetArrayLength(Labels, 3);
  Labels[0] := 'Remove ViPER4Windows' + #13#10 +
               'Keep my settings, presets, profiles, and logs.';
  Labels[1] := 'Remove ViPER4Windows and my data' + #13#10 +
               'Also delete settings, presets, profiles, and logs.';
  Labels[2] := 'Cancel';
  Response := TaskDialogMsgBox(
    'Uninstall ViPER4Windows',
    'The audio driver registration and the autostart shortcut will be ' +
    'cleaned up automatically. Choose whether to also remove your saved ' +
    'settings, presets, profiles, and logs.',
    mbConfirmation,
    MB_YESNOCANCEL,
    Labels,
    0);
  case Response of
    IDYES:
      begin
        RemoveUserDataChosen := False;
        Result := True;
      end;
    IDNO:
      begin
        RemoveUserDataChosen := True;
        Result := True;
      end;
  else
    Result := False;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then begin
    UnregisterAPODriver();
    RemoveAutostartShortcut();
    if RemoveUserDataChosen then
      RemoveUserData();
  end;
end;
