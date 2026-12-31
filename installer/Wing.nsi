Unicode True
!include MUI2.nsh
!include x64.nsh
!include LogicLib.nsh
!ifndef VERSION
!define VERSION "1.5.0"
!endif
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\AchmageWing"
Name "Achmage Wing"
VIProductVersion "1.5.0.0"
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
LangString WrongArch ${LANG_KOREAN} "이 설치 파일은 x64 PC용입니다. 설정에서 시스템 종류를 확인하세요."
LangString WrongArch ${LANG_ENGLISH} "This installer requires an x64 PC. Check System type in Windows Settings."
LangString OldWindows ${LANG_KOREAN} "Windows 10 1809(빌드 17763) 이상 또는 Windows 11이 필요합니다. 감지한 빌드 번호는 $0입니다."
LangString OldWindows ${LANG_ENGLISH} "Windows 10 1809 (build 17763) or later, or Windows 11, is required. Detected build $0."
LangString UnknownWindows ${LANG_KOREAN} "Windows 빌드 번호를 확인할 수 없습니다. winver에서 버전을 확인하세요."
LangString UnknownWindows ${LANG_ENGLISH} "Unable to read the Windows build. Check the version with winver."
LangString CloseApps ${LANG_KOREAN} "복원을 마치지 못했습니다. 작업을 저장하고 Wing 앱과 녹화를 닫은 후 다시 시도하세요. 복구에 필요한 파일을 보존했습니다."
LangString CloseApps ${LANG_ENGLISH} "Restore was not completed. Save your work and close Wing apps or recordings before retrying. Recovery files were retained."
LangString SetupFailed ${LANG_KOREAN} "연결하지 못했습니다. 기존 설정으로 복원을 시도했습니다. 설정 또는 앱 제거에서 다시 확인하세요."
LangString SetupFailed ${LANG_ENGLISH} "Could not apply integrations. Restoration was attempted. Review Wing settings or Installed apps."
!include FileFunc.nsh
Var WasUpgrade
Var OldVersion
Var Mode
; Abort in .onInit alone exits before the first page, with no visible reason.
!macro StopBeforeInstall text code
  MessageBox MB_OK|MB_ICONSTOP '${text}' /SD IDOK
  SetErrorLevel ${code}
  Abort
!macroend
Function .onInit
  ${IfNot} ${IsNativeAMD64}
    !insertmacro StopBeforeInstall "$(WrongArch)" 1633
  ${EndIf}
  SetRegView 64
  ClearErrors
  ReadRegStr $0 HKLM "SOFTWARE\Microsoft\Windows NT\CurrentVersion" "CurrentBuildNumber"
  ${If} ${Errors}
  ${OrIf} $0 == ""
    !insertmacro StopBeforeInstall "$(UnknownWindows)" 1603
  ${EndIf}
  ${If} $0 < 17763
    !insertmacro StopBeforeInstall "$(OldWindows)" 1150
  ${EndIf}
  ; Same preflight as an actual install. Never copy files or change settings.
  ${GetParameters} $1
  ClearErrors
  ${GetOptions} $1 "/CHECKCOMPAT" $2
  ${IfNot} ${Errors}
    SetErrorLevel 0
    Quit
  ${EndIf}
  StrCpy $INSTDIR "$LOCALAPPDATA\Programs\Achmage Wing"
  StrCpy $WasUpgrade "0"
  StrCpy $Mode "configure"
  ReadRegStr $0 HKCU "${UNKEY}" "InstallLocation"
  IfFileExists "$INSTDIR.wing-next\*.*" 0 +2
    Call StagedInstall
  IfFileExists "$INSTDIR.wing-backup\*.*" 0 +2
    Call PreviousInstall
  ${If} $0 != ""
    ReadRegStr $OldVersion HKCU "${UNKEY}" "DisplayVersion"
    ${If} $0 != $INSTDIR
      !insertmacro StopBeforeInstall "Unexpected installation path. Check Installed apps." 1603
    ${EndIf}
    ${If} $OldVersion != "1.0.0-dev.1"
    ${AndIf} $OldVersion != "1.0.0"
    ${AndIf} $OldVersion != "1.1.0"
    ${AndIf} $OldVersion != "1.1.1"
    ${AndIf} $OldVersion != "1.1.2"
    ${AndIf} $OldVersion != "1.1.3"
    ${AndIf} $OldVersion != "1.2.0"
    ${AndIf} $OldVersion != "1.3.0"
    ${AndIf} $OldVersion != "1.4.0"
    ${AndIf} $OldVersion != "1.5.0"
      !insertmacro StopBeforeInstall "Unsupported Wing version $OldVersion. Install a matching or newer release." 1638
    ${EndIf}
    StrCpy $WasUpgrade "1"
    StrCpy $Mode "upgrade"
  ${Else}
    IfFileExists "$SMPROGRAMS\Achmage Wing\*.*" 0 +2
      Call ExistingMenu
    IfFileExists "$INSTDIR\*.*" 0 +2
      Call ExistingFolder
  ${EndIf}
FunctionEnd
Function StagedInstall
  !insertmacro StopBeforeInstall "An unfinished Wing upgrade needs recovery. Check $INSTDIR.wing-next" 1603
FunctionEnd
Function PreviousInstall
  !insertmacro StopBeforeInstall "A previous installation was retained. Check $INSTDIR.wing-backup" 1603
FunctionEnd
Function ExistingMenu
  !insertmacro StopBeforeInstall "An existing Start menu folder was found. Check $SMPROGRAMS\Achmage Wing" 1603
FunctionEnd
Function ExistingFolder
  !insertmacro StopBeforeInstall "The installation folder is not empty. Check $INSTDIR" 1603
FunctionEnd
!macro ClearRegistration
  Delete "$SMPROGRAMS\Achmage Wing\Wing Settings.lnk"
  Delete "$SMPROGRAMS\Achmage Wing\Restore Windows.lnk"
  Delete "$SMPROGRAMS\Achmage Wing\Start Wing.lnk"
  Delete "$SMPROGRAMS\Achmage Wing\Wing Check.lnk"
  Delete "$SMPROGRAMS\Achmage Wing\Repair Wing.lnk"
  Delete "$SMPROGRAMS\Achmage Wing\Wing Default Apps.lnk"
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
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Wing Settings.lnk" "$INSTDIR\wing-session.exe" "settings"
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Restore Windows.lnk" "$INSTDIR\wing-session.exe" "rescue"
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Start Wing.lnk" "$INSTDIR\wing-session.exe" "start"
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Wing Check.lnk" "$INSTDIR\WingCheck.exe"
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Repair Wing.lnk" "$INSTDIR\wing-session.exe" "repair"
  CreateShortcut "$SMPROGRAMS\Achmage Wing\Wing Default Apps.lnk" "$INSTDIR\wing-session.exe" "defaults"
  SendMessage 0xffff 0x001A 0 "STR:Environment" /TIMEOUT=2000
  ${GetParameters} $1
  ClearErrors
  ${GetOptions} $1 "/DEFERMAINTENANCE" $2
  IfErrors +2
    Goto installed
  !insertmacro WingRun "$INSTDIR" "finish"
  StrCmp $0 "0" installed
  MessageBox MB_OK|MB_ICONEXCLAMATION "Wing 통합 확인 필요 / Some features need attention. Open Wing Check or Repair Wing from Start." /SD IDOK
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
