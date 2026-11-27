Unicode True

!ifndef APP_VERSION
  !define APP_VERSION "0.2.0"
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

Name "卓输入法 (ZhuoInput ${APP_VERSION} ${WIN_ARCH})"
OutFile "${OUT_FILE}"
InstallDir "$PROGRAMFILES64\ZhuoInput"
InstallDirRegKey HKLM "Software\YouDroid\ZhuoInput" "InstallDir"
RequestExecutionLevel admin

!include "MUI2.nsh"
!include "x64.nsh"

!define MUI_ABORTWARNING
!define MUI_ICON "../resources/zhuo.ico"
!define MUI_UNICON "../resources/zhuo.ico"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\ZhuoBroker.exe"
!define MUI_FINISHPAGE_RUN_PARAMETERS "--daemon"
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "SimpChinese"
!insertmacro MUI_LANGUAGE "English"

Section "ZhuoInput Core" SecCore
  SetOutPath "$INSTDIR"

  ; Gracefully stop any running broker before replacing binaries
  IfFileExists "$INSTDIR\ZhuoBroker.exe" 0 +2
    nsExec::ExecToLog '"$INSTDIR\ZhuoBroker.exe" --shutdown'

!if "${WIN_ARCH}" == "arm64"
  File /oname=ZhuoBroker.exe "${DIST_DIR}/ZhuoBroker-arm64.exe"
  File "${DIST_DIR}/zhuo_tip_arm64.dll"
  File "${DIST_DIR}/zhuo_tip32.dll"
  File /oname=zhuo-cli.exe "${DIST_DIR}/zhuo-cli-arm64.exe"
  File "${DIST_DIR}/system.zdict"

  ; Register native ARM64 COM TSF TIP
  nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /s "$INSTDIR\zhuo_tip_arm64.dll"'
!else
  File "${DIST_DIR}/ZhuoBroker.exe"
  File "${DIST_DIR}/zhuo_tip64.dll"
  File "${DIST_DIR}/zhuo_tip32.dll"
  File "${DIST_DIR}/zhuo-cli.exe"
  File "${DIST_DIR}/system.zdict"

  ; Register 64-bit COM TSF TIP
  nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /s "$INSTDIR\zhuo_tip64.dll"'
!endif

  ; Register 32-bit WoW64 COM TSF TIP when SysWOW64 exists
  IfFileExists "$WINDIR\SysWOW64\regsvr32.exe" 0 +2
    nsExec::ExecToLog '"$WINDIR\SysWOW64\regsvr32.exe" /s "$INSTDIR\zhuo_tip32.dll"'

  WriteRegStr HKLM "Software\YouDroid\ZhuoInput" "InstallDir" "$INSTDIR"
  WriteRegStr HKLM "Software\YouDroid\ZhuoInput" "Arch" "${WIN_ARCH}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ZhuoInputBroker" '"$INSTDIR\ZhuoBroker.exe" --daemon'

  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayName" "卓输入法 (ZhuoInput)"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayIcon" "$INSTDIR\ZhuoBroker.exe"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "Publisher" "YouDroid"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayVersion" "${APP_VERSION}"

  CreateDirectory "$SMPROGRAMS\卓输入法"
  CreateShortcut "$SMPROGRAMS\卓输入法\卓输入法偏好设置.lnk" "$INSTDIR\ZhuoBroker.exe" "--preferences" "$INSTDIR\ZhuoBroker.exe" 0
  CreateShortcut "$SMPROGRAMS\卓输入法\卸载卓输入法.lnk" "$INSTDIR\Uninstall.exe" "" "$INSTDIR\Uninstall.exe" 0
SectionEnd

Section "Uninstall"
  IfFileExists "$INSTDIR\ZhuoBroker.exe" 0 +2
    nsExec::ExecToLog '"$INSTDIR\ZhuoBroker.exe" --shutdown'

  IfFileExists "$WINDIR\SysWOW64\regsvr32.exe" 0 +2
    nsExec::ExecToLog '"$WINDIR\SysWOW64\regsvr32.exe" /u /s "$INSTDIR\zhuo_tip32.dll"'

  IfFileExists "$INSTDIR\zhuo_tip64.dll" 0 +2
    nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /u /s "$INSTDIR\zhuo_tip64.dll"'
  IfFileExists "$INSTDIR\zhuo_tip_arm64.dll" 0 +2
    nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /u /s "$INSTDIR\zhuo_tip_arm64.dll"'

  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ZhuoInputBroker"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput"
  DeleteRegKey HKLM "Software\YouDroid\ZhuoInput"

  RMDir /r "$SMPROGRAMS\卓输入法"
  Delete "$INSTDIR\ZhuoBroker.exe"
  Delete "$INSTDIR\zhuo_tip64.dll"
  Delete "$INSTDIR\zhuo_tip_arm64.dll"
  Delete "$INSTDIR\zhuo_tip32.dll"
  Delete "$INSTDIR\zhuo-cli.exe"
  Delete "$INSTDIR\system.zdict"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
