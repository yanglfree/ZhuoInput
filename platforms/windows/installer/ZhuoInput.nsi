Unicode True

!ifndef DIST_DIR
  !define DIST_DIR "../../../build/windows/dist"
!endif
!ifndef OUT_FILE
  !define OUT_FILE "../../../build/windows/dist/ZhuoInputSetup-x64.exe"
!endif

Name "卓输入法 (ZhuoInput)"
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

  File "${DIST_DIR}/ZhuoBroker.exe"
  File "${DIST_DIR}/zhuo_tip64.dll"
  File "${DIST_DIR}/zhuo_tip32.dll"
  File "${DIST_DIR}/zhuo-cli.exe"
  File "${DIST_DIR}/system.zdict"

  ; Register 64-bit COM TSF TIP
  nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /s "$INSTDIR\zhuo_tip64.dll"'

  ; Register 32-bit WoW64 COM TSF TIP on x64 Windows
  ${If} ${RunningX64}
    nsExec::ExecToLog '"$WINDIR\SysWOW64\regsvr32.exe" /s "$INSTDIR\zhuo_tip32.dll"'
  ${EndIf}

  WriteRegStr HKLM "Software\YouDroid\ZhuoInput" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ZhuoInputBroker" '"$INSTDIR\ZhuoBroker.exe" --daemon'

  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayName" "卓输入法 (ZhuoInput)"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayIcon" "$INSTDIR\ZhuoBroker.exe"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "Publisher" "YouDroid"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput" "DisplayVersion" "0.1.0"

  CreateDirectory "$SMPROGRAMS\卓输入法"
  CreateShortcut "$SMPROGRAMS\卓输入法\卓输入法偏好设置.lnk" "$INSTDIR\ZhuoBroker.exe" "--preferences" "$INSTDIR\ZhuoBroker.exe" 0
  CreateShortcut "$SMPROGRAMS\卓输入法\卸载卓输入法.lnk" "$INSTDIR\Uninstall.exe" "" "$INSTDIR\Uninstall.exe" 0
SectionEnd

Section "Uninstall"
  IfFileExists "$INSTDIR\ZhuoBroker.exe" 0 +2
    nsExec::ExecToLog '"$INSTDIR\ZhuoBroker.exe" --shutdown'

  ${If} ${RunningX64}
    nsExec::ExecToLog '"$WINDIR\SysWOW64\regsvr32.exe" /u /s "$INSTDIR\zhuo_tip32.dll"'
  ${EndIf}
  nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /u /s "$INSTDIR\zhuo_tip64.dll"'

  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ZhuoInputBroker"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\ZhuoInput"
  DeleteRegKey HKLM "Software\YouDroid\ZhuoInput"

  RMDir /r "$SMPROGRAMS\卓输入法"
  Delete "$INSTDIR\ZhuoBroker.exe"
  Delete "$INSTDIR\zhuo_tip64.dll"
  Delete "$INSTDIR\zhuo_tip32.dll"
  Delete "$INSTDIR\zhuo-cli.exe"
  Delete "$INSTDIR\system.zdict"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
