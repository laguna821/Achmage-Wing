Unicode True
!include MUI2.nsh
!include x64.nsh
!include LogicLib.nsh
!ifndef VERSION
!define VERSION "1.3.0"
!endif
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\AchmageWing"
Name "Achmage Wing"
VIProductVersion "1.3.0.0"
VIAddVersionKey /LANG=1033 "ProductName" "Achmage Wing"
VIAddVersionKey /LANG=1033 "FileDescription" "Achmage Wing Setup for Windows x64"
VIAddVersionKey /LANG=1033 "FileVersion" "${VERSION}"
VIAddVersionKey /LANG=1033 "ProductVersion" "${VERSION}"
VIAddVersionKey /LANG=1033 "LegalCopyright" "Achmage Wing contributors"
OutFile "..\out\Achmage-Wing-Setup-${VERSION}-x64.exe"
InstallDir "$LOCALAPPDATA\Programs\Achmage Wing"
RequestExecutionLevel user
SetCompressor /SOLID lzma
SetCompressorDictSize 16
ShowInstDetails show
ShowUninstDetails show
!define MUI_ABORTWARNING
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "..\LICENSE"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_UNPAGE_FINISH
!insertmacro MUI_LANGUAGE "Korean"
!insertmacro MUI_LANGUAGE "English"
LangString CloseApps ${LANG_KOREAN} "복원을 마치지 못했습니다. 작업을 저장하고 Wing 앱과 녹화를 닫은 후 다시 시도하세요. 복구에 필요한 파일을 보존했습니다."
LangString CloseApps ${LANG_ENGLISH} "Restore was not completed. Save your work and close Wing apps or recordings before retrying. Recovery files were retained."
LangString SetupFailed ${LANG_KOREAN} "연결하지 못했습니다. 기존 설정으로 복원을 시도했습니다. 설정 또는 앱 제거에서 다시 확인하세요."
LangString SetupFailed ${LANG_ENGLISH} "Could not apply integrations. Restoration was attempted. Review Wing settings or Installed apps."
!include FileFunc.nsh
Var WasUpgrade
Var OldVersion
Var Mode
Function .onInit
  ${IfNot} ${RunningX64}
    Abort "Windows 11 x64 required."
  ${EndIf}
  SetRegView 64
  ReadRegStr $0 HKLM "SOFTWARE\Microsoft\Windows NT\CurrentVersion" "CurrentBuildNumber"
  ${If} $0 < 22000
    Abort "Windows 11 x64 required."
  ${EndIf}
  StrCpy $INSTDIR "$LOCALAPPDATA\Programs\Achmage Wing"
  StrCpy $WasUpgrade "0"
  StrCpy $Mode "configure"
  ReadRegStr $0 HKCU "${UNKEY}" "InstallLocation"
  IfFileExists "$INSTDIR.wing-next\*.*" 0 +2
    Abort "A staged Wing upgrade needs recovery."
  IfFileExists "$INSTDIR.wing-backup\*.*" 0 +2
    Abort "Previous installation retained. Check Wing recovery."
  ${If} $0 != ""
    ReadRegStr $OldVersion HKCU "${UNKEY}" "DisplayVersion"
    ${If} $0 != $INSTDIR
      Abort "Unexpected installation path."
    ${EndIf}
    ${If} $OldVersion != "1.0.0-dev.1"
    ${AndIf} $OldVersion != "1.0.0"
    ${AndIf} $OldVersion != "1.1.0"
    ${AndIf} $OldVersion != "1.1.1"
    ${AndIf} $OldVersion != "1.1.2"
    ${AndIf} $OldVersion != "1.1.3"
    ${AndIf} $OldVersion != "1.2.0"
    ${AndIf} $OldVersion != "1.3.0"
      Abort "Unsupported Wing version."
    ${EndIf}
    StrCpy $WasUpgrade "1"
    StrCpy $Mode "upgrade"
  ${Else}
    IfFileExists "$SMPROGRAMS\Achmage Wing\*.*" 0 +2
      Abort "An existing Start menu folder was found."
    IfFileExists "$INSTDIR\*.*" 0 +2
      Abort "The destination is not empty."
  ${EndIf}
FunctionEnd
!macro ClearRegistration
  Delete "$SMPROGRAMS\Achmage Wing\Wing Settings.lnk"
  Delete "$SMPROGRAMS\Achmage Wing\Restore Windows.lnk"
  Delete "$SMPROGRAMS\Achmage Wing\Start Wing.lnk"
  RMDir "$SMPROGRAMS\Achmage Wing"
  DeleteRegKey HKCU "${UNKEY}"
!macroend
!macro WingRun path action
  nsExec::ExecToLog '"${path}\aw.exe" ${action}'
  Pop $0
!macroend
Section "Achmage Wing"
  SetRegView 64
  SetShellVarContext current
  SetOutPath "$INSTDIR.wing-next"
  SetOverwrite off
  File /r "..\out\payload\*.*"
  WriteUninstaller "$INSTDIR.wing-next\Uninstall.exe"
  SetOutPath "$TEMP"
  ${If} $WasUpgrade == "1"
    !insertmacro WingRun "$INSTDIR.wing-next" "stage"
    StrCmp $0 "0" +2
      Goto discard
    ClearErrors
    Rename "$INSTDIR" "$INSTDIR.wing-backup"
    IfErrors restart
  ${EndIf}
  ClearErrors
  Rename "$INSTDIR.wing-next" "$INSTDIR"
  IfErrors recover
  !insertmacro WingRun "$INSTDIR" "$Mode"
  StrCmp $0 0 register
  ${If} $WasUpgrade == "1"
    !insertmacro WingRun "$INSTDIR" "recover"
    StrCmp $0 0 +2
      Goto pending
  ${Else}
    StrCmp $0 2 undo
    !insertmacro WingRun "$INSTDIR" "unregister"
    StrCmp $0 0 +2
      Goto pending
  ${EndIf}
  undo:
    ClearErrors
    Rename "$INSTDIR" "$INSTDIR.wing-next"
    IfErrors pending
  recover:
    ${If} $WasUpgrade == "1"
      ClearErrors
      Rename "$INSTDIR.wing-backup" "$INSTDIR"
      IfErrors pending
      restart:
      !insertmacro WingRun "$INSTDIR" "start"
    ${EndIf}
  discard:
    StrCpy $INSTDIR "$INSTDIR.wing-next"
    !include "..\out\remove.nsh"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
  pending:
    MessageBox MB_OK|MB_ICONEXCLAMATION "$(SetupFailed)" /SD IDOK
    SetErrorLevel 1
    Abort
  register:
  WriteRegStr HKCU "${UNKEY}" "DisplayName" "Achmage Wing"
  WriteRegStr HKCU "${UNKEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNKEY}" "Publisher" "Achmage"
  WriteRegStr HKCU "${UNKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNKEY}" "DisplayIcon" "$INSTDIR\aw.exe"
  WriteRegDWORD HKCU "${UNKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNKEY}" "NoRepair" 1
  CreateDirectory "$SMPROGRAMS\Achmage Wing"
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Wing Settings.lnk" "$INSTDIR\bar\smooth.exe" "--wing settings"
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Restore Windows.lnk" "$INSTDIR\bar\smooth.exe" "--wing rescue"
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Start Wing.lnk" "$INSTDIR\bar\smooth.exe" "--wing start"
  SendMessage 0xffff 0x001A 0 "STR:Environment" /TIMEOUT=2000
  ${GetParameters} $1
  ClearErrors
  ${GetOptions} $1 "/DEFERMAINTENANCE" $2
  IfErrors +2
    Goto installed
  !insertmacro WingRun "$INSTDIR" "finish"
  StrCmp $0 "0" installed
  MessageBox MB_OK|MB_ICONEXCLAMATION "Wing installed. Check Task Manager and search with aw status. Run aw finish to complete pending integration." /SD IDOK
  SetErrorLevel 3
  installed:
  ${If} $WasUpgrade == "1"
    !insertmacro WingRun "$INSTDIR" "retire"
  ${EndIf}
SectionEnd
Section "Uninstall"
  SetRegView 64
  SetShellVarContext current
  ReadRegStr $1 HKCU "${UNKEY}" "InstallLocation"
  ${If} $1 != $INSTDIR
    Abort "Wing installation ownership could not be verified."
  ${EndIf}
  !insertmacro WingRun "$INSTDIR" "unregister"
  ${If} $0 != 0
    MessageBox MB_OK|MB_ICONEXCLAMATION "$(CloseApps)" /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
  SendMessage 0xffff 0x001A 0 "STR:Environment" /TIMEOUT=2000
  !insertmacro ClearRegistration
  !include "..\out\remove.nsh"
  Delete "$INSTDIR\Uninstall.exe"
  SetOutPath "$TEMP"
  RMDir "$INSTDIR"
SectionEnd
