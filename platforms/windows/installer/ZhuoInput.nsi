Unicode True

!ifndef APP_VERSION
  !define APP_VERSION "0.2.1"
!endif
!ifndef WIN_ARCH
  !define WIN_ARCH "x64"
!endif
!ifndef DIST_DIR
  !define DIST_DIR "../../../build/windows/dist"
!endif
!ifndef OUT_FILE
  !define OUT_FILE "../../../build/windows/dist/ZhuoInputSetup-${WIN_ARCH}.exe"
!endif

!ifdef NSIS_WIN32_MAKENSIS
  !define HOST_SEP "\"
!else
  !define HOST_SEP "/"
!endif

Name "卓输入法 (ZhuoInput ${APP_VERSION} ${WIN_ARCH})"
OutFile "${OUT_FILE}"
InstallDir "$PROGRAMFILES64\ZhuoInput"
InstallDirRegKey HKLM "Software\YouDroid\ZhuoInput" "InstallDir"
RequestExecutionLevel user

!include "MUI2.nsh"
!include "x64.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"

!define MUI_ABORTWARNING
!define MUI_ICON "../resources/zhuo.ico"
!define MUI_UNICON "../resources/zhuo.ico"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\ZhuoBroker.exe"
!define MUI_FINISHPAGE_RUN_PARAMETERS "--launch-unelevated --activate-ime"
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "SimpChinese"
!insertmacro MUI_LANGUAGE "English"

Var IsSilentUpdate
Var AccountRole

Function .onInit
  SetRegView 64
  StrCpy $IsSilentUpdate "0"

  ${GetParameters} $R0
  ClearErrors
  ${GetOptions} $R0 "/UPDATE" $R1
  ${IfNot} ${Errors}
    StrCpy $IsSilentUpdate "1"
  ${EndIf}

  ClearErrors
  ${GetOptions} $R0 "/ELEVATED" $R2
  StrCpy $R3 "0"
  ${IfNot} ${Errors}
    StrCpy $R3 "1"
  ${EndIf}

  UserInfo::GetAccountType
  Pop $AccountRole

  ; Initial interactive installation elevates once to register TSF + grant AppContainer & user-update ACLs.
  ; Future seamless upgrades pass /UPDATE and run without UAC if the install dir is already user-writable.
  ${If} $IsSilentUpdate == "0"
  ${AndIf} $AccountRole != "Admin"
  ${AndIf} $R3 == "0"
    StrCpy $1 "/ELEVATED"
    ${If} ${Silent}
      StrCpy $1 "$1 /S"
    ${EndIf}
    ExecShell "runas" "$EXEPATH" "$1 /D=$INSTDIR"
    Quit
  ${EndIf}
FunctionEnd

Function un.onInit
  SetRegView 64
  ${GetParameters} $R0
  ClearErrors
  ${GetOptions} $R0 "/ELEVATED" $R2
  StrCpy $R3 "0"
  ${IfNot} ${Errors}
    StrCpy $R3 "1"
  ${EndIf}

  UserInfo::GetAccountType
  Pop $AccountRole
  ${If} $AccountRole != "Admin"
  ${AndIf} $R3 == "0"
    ExecShell "runas" "$EXEPATH" "/ELEVATED"
    Quit
  ${EndIf}
FunctionEnd

!macro SafeMoveAsideIfLocked TargetPath
  ${If} ${FileExists} "${TargetPath}"
    Delete "${TargetPath}"
    ${If} ${FileExists} "${TargetPath}"
      System::Call 'kernel32::GetTickCount()i.r9'
      Rename "${TargetPath}" "${TargetPath}.$9.old"
      Delete /REBOOTOK "${TargetPath}.$9.old"
    ${EndIf}
  ${EndIf}
!macroend

Section "ZhuoInput Core" SecCore
  SetOutPath "$INSTDIR"

  ; Gracefully stop any running broker before replacing binaries
  ${If} ${FileExists} "$INSTDIR\ZhuoBroker.exe"
    nsExec::ExecToLog '"$INSTDIR\ZhuoBroker.exe" --shutdown'
    Sleep 800
  ${EndIf}

  ; Sweep stale side-by-side .old DLL/EXE copies left behind by prior locked upgrades
  Delete "$INSTDIR\*.old"

  !insertmacro SafeMoveAsideIfLocked "$INSTDIR\ZhuoBroker.exe"
  !insertmacro SafeMoveAsideIfLocked "$INSTDIR\zhuo_tip64.dll"
  !insertmacro SafeMoveAsideIfLocked "$INSTDIR\zhuo_tip_arm64.dll"
  !insertmacro SafeMoveAsideIfLocked "$INSTDIR\zhuo_tip32.dll"
  !insertmacro SafeMoveAsideIfLocked "$INSTDIR\zhuo-cli.exe"
  !insertmacro SafeMoveAsideIfLocked "$INSTDIR\system.zdict"

!if "${WIN_ARCH}" == "arm64"
  File /oname=ZhuoBroker.exe "${DIST_DIR}${HOST_SEP}ZhuoBroker-arm64.exe"
  File "${DIST_DIR}${HOST_SEP}zhuo_tip_arm64.dll"
  File "${DIST_DIR}${HOST_SEP}zhuo_tip32.dll"
  File /oname=zhuo-cli.exe "${DIST_DIR}${HOST_SEP}zhuo-cli-arm64.exe"
  File "${DIST_DIR}${HOST_SEP}system.zdict"
!else
  File "${DIST_DIR}${HOST_SEP}ZhuoBroker.exe"
  File "${DIST_DIR}${HOST_SEP}zhuo_tip64.dll"
  File "${DIST_DIR}${HOST_SEP}zhuo_tip32.dll"
  File "${DIST_DIR}${HOST_SEP}zhuo-cli.exe"
  File "${DIST_DIR}${HOST_SEP}system.zdict"
!endif

  UserInfo::GetAccountType
  Pop $AccountRole
  ${If} $AccountRole == "Admin"
    ; Grant AppContainer & LPAC read/execute access for Edge/UWP/Win10 Search
    nsExec::ExecToLog '"$SYSDIR\icacls.exe" "$INSTDIR" /grant "*S-1-15-2-1:(OI)(CI)(RX)" /grant "*S-1-15-2-2:(OI)(CI)(RX)"'
    ; Grant interactive desktop user Modify access so future updates swap binaries silently without UAC
    nsExec::ExecToLog '"$INSTDIR\ZhuoBroker.exe" --grant-update-acl "$INSTDIR"'

!if "${WIN_ARCH}" == "arm64"
    nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /s "$INSTDIR\zhuo_tip_arm64.dll"'
!else
    nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /s "$INSTDIR\zhuo_tip64.dll"'
!endif

    ${If} ${FileExists} "$WINDIR\SysWOW64\regsvr32.exe"
      nsExec::ExecToLog '"$WINDIR\SysWOW64\regsvr32.exe" /s "$INSTDIR\zhuo_tip32.dll"'
    ${EndIf}

    WriteRegStr HKLM "Software\YouDroid\ZhuoInput" "InstallDir" "$INSTDIR"
    WriteRegStr HKLM "Software\YouDroid\ZhuoInput" "Arch" "${WIN_ARCH}"
    WriteRegStr HKLM "Software\YouDroid\ZhuoInput" "Version" "${APP_VERSION}"

    WriteUninstaller "$INSTDIR\Uninstall.exe"
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayName" "卓输入法 (ZhuoInput)"
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayIcon" "$INSTDIR\ZhuoBroker.exe"
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "Publisher" "YouDroid"
    WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayVersion" "${APP_VERSION}"

    CreateDirectory "$SMPROGRAMS\卓输入法"
    CreateShortcut "$SMPROGRAMS\卓输入法\卓输入法偏好设置.lnk" "$INSTDIR\ZhuoBroker.exe" "--preferences" "$INSTDIR\ZhuoBroker.exe" 0
    CreateShortcut "$SMPROGRAMS\卓输入法\卸载卓输入法.lnk" "$INSTDIR\Uninstall.exe" "" "$INSTDIR\Uninstall.exe" 0
  ${EndIf}

  WriteRegStr HKCU "Software\YouDroid\ZhuoInput" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\YouDroid\ZhuoInput" "Arch" "${WIN_ARCH}"
  WriteRegStr HKCU "Software\YouDroid\ZhuoInput" "Version" "${APP_VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ZhuoInputBroker" '"$INSTDIR\ZhuoBroker.exe" --daemon'

  ${If} $IsSilentUpdate == "1"
    Exec '"$INSTDIR\ZhuoBroker.exe" --launch-unelevated --upgraded "${APP_VERSION}"'
  ${ElseIf} ${Silent}
    Exec '"$INSTDIR\ZhuoBroker.exe" --launch-unelevated --activate-ime'
  ${EndIf}
SectionEnd

Section "Uninstall"
  ${If} ${FileExists} "$INSTDIR\ZhuoBroker.exe"
    nsExec::ExecToLog '"$INSTDIR\ZhuoBroker.exe" --shutdown'
    Sleep 300
  ${EndIf}

  ${If} ${FileExists} "$WINDIR\SysWOW64\regsvr32.exe"
    nsExec::ExecToLog '"$WINDIR\SysWOW64\regsvr32.exe" /u /s "$INSTDIR\zhuo_tip32.dll"'
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\zhuo_tip64.dll"
    nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /u /s "$INSTDIR\zhuo_tip64.dll"'
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\zhuo_tip_arm64.dll"
    nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /u /s "$INSTDIR\zhuo_tip_arm64.dll"'
  ${EndIf}

  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ZhuoInputBroker"
  DeleteRegKey HKCU "Software\YouDroid\ZhuoInput"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput"
  DeleteRegKey HKLM "Software\YouDroid\ZhuoInput"

  RMDir /r "$SMPROGRAMS\卓输入法"
  Delete "$INSTDIR\*.old"
  Delete "$INSTDIR\ZhuoBroker.exe"
  Delete "$INSTDIR\zhuo_tip64.dll"
  Delete "$INSTDIR\zhuo_tip_arm64.dll"
  Delete "$INSTDIR\zhuo_tip32.dll"
  Delete "$INSTDIR\zhuo-cli.exe"
  Delete "$INSTDIR\system.zdict"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
