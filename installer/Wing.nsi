Unicode True
!include MUI2.nsh
!include x64.nsh
!include LogicLib.nsh
!include FileFunc.nsh
!include WordFunc.nsh
!ifndef VERSION
!define VERSION "1.5.1"
!endif
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\AchmageWing"
!define DATA "$LOCALAPPDATA\Achmage\Wing"
Name "Achmage Wing"
VIProductVersion "1.5.1.0"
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
Var WasUpgrade
Var OldVersion
Var Mode
Var Intro
Var Reason
Var Result
Var Moved
Var Left
Var Last
Var MoveTarget
Var SavedCopies
Var Box
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TEXT "$Intro$(WelcomeText)"
!define MUI_PAGE_CUSTOMFUNCTION_SHOW WelcomeShow
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE WelcomeLeave
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "..\LICENSE"
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_TEXT "$Result"
!insertmacro MUI_PAGE_FINISH
UninstPage custom un.Confirm un.ConfirmLeave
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
LangString NotAsAdmin ${LANG_KOREAN} "설치 파일이 관리자 권한으로 실행됐습니다. 이대로 설치하면 작업 표시줄과 앱이 모두 관리자 권한으로 켜집니다.$\r$\n$\r$\n설치 파일을 두 번 눌러 다시 실행하세요. 관리자 승인은 설치 중에 한 번 묻습니다."
LangString NotAsAdmin ${LANG_ENGLISH} "Setup was started with administrator rights. The taskbar and every app would run with them too.$\r$\n$\r$\nStart setup again with a double-click. It asks for one approval when it needs it."
LangString OtherFolder ${LANG_KOREAN} "Wing이 다른 폴더에 설치돼 있습니다. 먼저 Windows 설정의 앱에서 제거하세요.$\r$\n$\r$\n$0"
LangString OtherFolder ${LANG_ENGLISH} "Wing is installed in another folder. Remove it in Installed apps first.$\r$\n$\r$\n$0"
LangString NewerVersion ${LANG_KOREAN} "더 새로운 버전($OldVersion)이 설치돼 있습니다. ${VERSION}을(를) 설치하려면 먼저 Windows 설정의 앱에서 Wing을 제거하세요."
LangString NewerVersion ${LANG_ENGLISH} "A newer version ($OldVersion) is installed. To install ${VERSION}, remove Wing in Installed apps first."
LangString UpgradeIntro ${LANG_KOREAN} "설치된 $OldVersion 버전을 ${VERSION} 버전으로 바꿉니다. 지금 설정은 그대로 둡니다.$\r$\n$\r$\n"
LangString UpgradeIntro ${LANG_ENGLISH} "Setup replaces version $OldVersion with ${VERSION} and keeps your settings.$\r$\n$\r$\n"
LangString WelcomeText ${LANG_KOREAN} "라이선스에 동의하면 끝까지 자동으로 설치합니다.$\r$\n$\r$\n• 관리자 승인을 한 번 묻습니다. '예'를 눌러 주세요.$\r$\n$\r$\n• 문서, 사진, 음악 파일을 Wing 앱으로 열게 바꿉니다. 앱 선택 창이 잠깐씩 열리니 그동안 마우스와 키보드를 쓰지 마세요.$\r$\n$\r$\n• 작업 관리자는 Argus가 대신합니다. 파일 검색도 Wing이 맡고 Windows 검색 서비스는 멈춥니다.$\r$\n$\r$\nWindows 설정의 앱에서 Wing을 제거하면 이전 상태로 돌아갑니다."
LangString WelcomeText ${LANG_ENGLISH} "After you accept the license, setup runs to the end by itself.$\r$\n$\r$\n• It asks for one administrator approval. Choose Yes.$\r$\n$\r$\n• Documents, pictures and music open in Wing apps. App windows of Windows open for a moment each. Please leave the mouse and keyboard alone until then.$\r$\n$\r$\n• Argus replaces Task Manager. Wing also takes over file search and stops the Windows Search service.$\r$\n$\r$\nRemove Wing in Installed apps to return to the earlier state."
LangString ChooseFeatures ${LANG_KOREAN} "기능을 직접 고르기"
LangString ChooseFeatures ${LANG_ENGLISH} "Let me choose the features"
LangString StepFiles ${LANG_KOREAN} "파일을 복사합니다."
LangString StepFiles ${LANG_ENGLISH} "Copying files."
LangString StepStage ${LANG_KOREAN} "설치할 자리를 준비합니다."
LangString StepStage ${LANG_ENGLISH} "Preparing the installation folder."
LangString StepUndo ${LANG_KOREAN} "설치 전 상태로 되돌립니다."
LangString StepUndo ${LANG_ENGLISH} "Returning to the earlier state."
LangString FolderInUse ${LANG_KOREAN} "설치 폴더를 다른 프로그램이 사용하고 있습니다. $LOCALAPPDATA\Programs\Achmage Wing"
LangString FolderInUse ${LANG_ENGLISH} "Another program is using the installation folder. $LOCALAPPDATA\Programs\Achmage Wing"
LangString NoReason ${LANG_KOREAN} "자세한 기록: ${DATA}\setup.log"
LangString NoReason ${LANG_ENGLISH} "Details: ${DATA}\setup.log"
LangString Cancelled ${LANG_KOREAN} "설치를 취소했습니다. 바뀐 것은 없습니다."
LangString Cancelled ${LANG_ENGLISH} "Setup was cancelled. Nothing was changed."
LangString RestartFailed ${LANG_KOREAN} "이전 버전을 다시 시작하지 못했습니다."
LangString RestartFailed ${LANG_ENGLISH} "The previous version could not be restarted."
LangString SetupFailed ${LANG_KOREAN} "설치하지 못해 이전 상태로 되돌렸습니다.$\r$\n$\r$\n$Reason"
LangString SetupFailed ${LANG_ENGLISH} "Setup could not finish and returned to the earlier state.$\r$\n$\r$\n$Reason"
LangString SetupPending ${LANG_KOREAN} "설치하지 못했고 되돌리지 못한 항목이 있습니다. 설치 파일을 다시 실행하면 이어서 정리합니다.$\r$\n$\r$\n$Reason"
LangString SetupPending ${LANG_ENGLISH} "Setup could not finish or return to the earlier state completely. Run it again to continue.$\r$\n$\r$\n$Reason"
LangString FinishFailed ${LANG_KOREAN} "Wing을 설치했지만 마지막 단계가 남았습니다.$\r$\n$\r$\n$Reason$\r$\n$\r$\n다시 시도할까요? 취소해도 작업 표시줄, 단축키와 앱은 그대로 쓸 수 있습니다."
LangString FinishFailed ${LANG_ENGLISH} "Wing is installed, but the last step is still open.$\r$\n$\r$\n$Reason$\r$\n$\r$\nTry again? If you cancel, the taskbar, shortcuts and apps keep working."
LangString Installed ${LANG_KOREAN} "설치가 끝났습니다. 바로 눌러 보세요.$\r$\n$\r$\nWin+E   파일 관리자$\r$\nWin+Shift+S   화면 캡처$\r$\nWin+Shift+R   화면 녹화$\r$\nCtrl+Shift+Esc   작업 관리자(Argus)$\r$\n$\r$\n화면이 이상하면 Win+Ctrl+Esc를 누르세요. 원래 Windows 바탕 화면으로 돌아갑니다."
LangString Installed ${LANG_ENGLISH} "Setup is complete. Try these right away.$\r$\n$\r$\nWin+E   file manager$\r$\nWin+Shift+S   screen capture$\r$\nWin+Shift+R   screen recording$\r$\nCtrl+Shift+Esc   task manager (Argus)$\r$\n$\r$\nIf the screen looks wrong, press Win+Ctrl+Esc to return to the Windows desktop."
LangString Unfinished ${LANG_KOREAN} "Wing을 설치했습니다. 작업 관리자 교체와 검색 전환은 남아 있습니다.$\r$\n$\r$\n$Reason$\r$\n$\r$\n시작 메뉴에서 Repair Wing을 열고 승인 창에서 $\"예$\"를 누르면 이어서 마칩니다."
LangString Unfinished ${LANG_ENGLISH} "Wing is installed. Task Manager and search are not switched yet.$\r$\n$\r$\n$Reason$\r$\n$\r$\nOpen Repair Wing in the Start menu and approve the prompt to complete this."
LangString RemoveTitle ${LANG_KOREAN} "Achmage Wing 제거"
LangString RemoveTitle ${LANG_ENGLISH} "Remove Achmage Wing"
LangString RemoveSubtitle ${LANG_KOREAN} "설치 전 상태로 되돌립니다."
LangString RemoveSubtitle ${LANG_ENGLISH} "Return to the state before Wing."
LangString RemoveText ${LANG_KOREAN} "작업 표시줄, 단축키, 작업 관리자, Windows 검색과 기본 앱을 설치 전으로 되돌리고 Wing을 지웁니다.$\r$\n$\r$\n• 열려 있는 Wing 앱을 닫습니다. 저장하지 않은 작업을 먼저 저장하세요.$\r$\n$\r$\n• 관리자 승인을 한 번 묻습니다. '예'를 눌러 주세요.$\r$\n$\r$\n• 기본 앱을 되돌리는 동안 앱 선택 창이 잠깐씩 열릴 수 있습니다."
LangString RemoveText ${LANG_ENGLISH} "This returns the taskbar, shortcuts, Task Manager, Windows Search and default apps to the state before Wing, and then removes Wing.$\r$\n$\r$\n• Open Wing apps are closed. Save your work first.$\r$\n$\r$\n• Windows asks for one administrator approval. Choose Yes.$\r$\n$\r$\n• App windows of Windows may open for a moment while the default apps return."
LangString RemoveAll ${LANG_KOREAN} "작업 표시줄, 파일 관리자, Argus의 설정까지 삭제"
LangString RemoveAll ${LANG_ENGLISH} "Also delete the settings of the taskbar, file manager and Argus"
LangString RemoveFailed ${LANG_KOREAN} "아직 제거하지 않았습니다. 복구에 필요한 파일을 그대로 두었습니다.$\r$\n$\r$\n$Reason$\r$\n$\r$\n다시 시도할까요?"
LangString RemoveFailed ${LANG_ENGLISH} "Wing is not removed yet. The files needed for recovery were kept.$\r$\n$\r$\n$Reason$\r$\n$\r$\nTry again?"
LangString NotOwned ${LANG_KOREAN} "이 폴더의 Wing은 설치 정보와 맞지 않아 제거하지 않았습니다. $INSTDIR"
LangString NotOwned ${LANG_ENGLISH} "This folder does not match the installed Wing and was left alone. $INSTDIR"
; Abort in .onInit alone exits before the first page, with no visible reason.
!macro StopBeforeInstall text code
  MessageBox MB_OK|MB_ICONSTOP '${text}' /SD IDOK
  SetErrorLevel ${code}
  Abort
!macroend
Function WelcomeShow
  ${NSD_CreateCheckbox} 120u 178u 195u 12u "$(ChooseFeatures)"
  Pop $Box
  SetCtlColors $Box "" "${MUI_BGCOLOR}"
  ${If} $Mode == "configure"
    ${NSD_Check} $Box
  ${EndIf}
FunctionEnd
Function WelcomeLeave
  StrCpy $Mode "install"
  ${NSD_GetState} $Box $0
  ${If} $0 == ${BST_CHECKED}
    StrCpy $Mode "configure"
  ${EndIf}
FunctionEnd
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
  ; No questions unless asked for: /CUSTOM or the box on the first page.
  StrCpy $Mode "install"
  ClearErrors
  ${GetOptions} $1 "/CUSTOM" $2
  ${IfNot} ${Errors}
    StrCpy $Mode "configure"
  ${EndIf}
  ${If} ${Silent}
    System::Call 'kernel32::SetEnvironmentVariable(t "WING_SILENT", t "1")'
  ${EndIf}
  ; 2 is TokenElevationTypeFull: this user normally works without administrator rights.
  System::Call 'kernel32::GetCurrentProcess() p .r2'
  System::Call 'advapi32::OpenProcessToken(p r2, i 8, *p .r3)'
  System::Call 'advapi32::GetTokenInformation(p r3, i 18, *i 0 .r4, i 4, *i .r5)'
  System::Call 'kernel32::CloseHandle(p r3)'
  ${If} $4 = 2
    !insertmacro StopBeforeInstall "$(NotAsAdmin)" 1603
  ${EndIf}
  ReadRegStr $0 HKCU "${UNKEY}" "InstallLocation"
  ${If} $0 != ""
  ${AndIf} $0 != $INSTDIR
  ${AndIf} ${FileExists} "$0\aw.exe"
    !insertmacro StopBeforeInstall "$(OtherFolder)" 1603
  ${EndIf}
  ; An upgrade that stopped halfway has left the earlier version in the backup.
  ${If} ${FileExists} "$INSTDIR\aw.exe"
  ${OrIf} ${FileExists} "$INSTDIR.wing-backup\aw.exe"
    ReadRegStr $OldVersion HKCU "${UNKEY}" "DisplayVersion"
    ; Every older version can be replaced. 1.0.0-dev.1 counts as 1.0.0.
    ${WordFind} "$OldVersion" "-" "+1" $1
    ${VersionCompare} "$1" "${VERSION}" $2
    ${If} $2 == "1"
      !insertmacro StopBeforeInstall "$(NewerVersion)" 1638
    ${EndIf}
    ${If} $OldVersion != ""
      StrCpy $Intro "$(UpgradeIntro)"
    ${EndIf}
  ${EndIf}
FunctionEnd
; wing.ps1 leaves one line here when a step fails.
!macro ReadReason un
Function ${un}ReadReason
  StrCpy $Reason ""
  ClearErrors
  FileOpen $9 "${DATA}\setup-error.txt" r
  ${IfNot} ${Errors}
    FileReadUTF16LE $9 $Reason
    FileClose $9
  ${EndIf}
  ${If} $Reason == ""
    StrCpy $Reason "$(NoReason)"
  ${EndIf}
FunctionEnd
!macroend
!insertmacro ReadReason ""
!insertmacro ReadReason "un."
!macro WriteRegistration version
  WriteRegStr HKCU "${UNKEY}" "DisplayName" "Achmage Wing"
  WriteRegStr HKCU "${UNKEY}" "DisplayVersion" "${version}"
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
!macroend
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
  Delete "${DATA}\setup-error.txt"
  nsExec::ExecToLog '"${path}\aw.exe" ${action}'
  Pop $0
!macroend
; A partial restore can find a newer file at the same name. Keep it outside both versions.
Function SaveCollision
  Push $R4
  Push $R5
  Push $R6
  StrLen $R5 $MoveTarget
  StrCpy $R6 $R1 "" $R5
  ${If} $SavedCopies == ""
  ${OrIf} ${FileExists} "$SavedCopies$R6"
    StrCpy $R4 1
    ${DoWhile} ${FileExists} "$INSTDIR.wing-left-$R4"
      IntOp $R4 $R4 + 1
    ${Loop}
    StrCpy $SavedCopies "$INSTDIR.wing-left-$R4"
  ${EndIf}
  StrCpy $R6 "$SavedCopies$R6"
  ${GetParent} "$R6" $R5
  CreateDirectory "$R5"
  System::Call 'kernel32::MoveFileW(w R1, w R6) i .r8'
  ${If} $8 <> 0
    System::Call 'kernel32::MoveFileW(w R0, w R1) i .r8'
  ${EndIf}
  Pop $R6
  Pop $R5
  Pop $R4
FunctionEnd
; Moves $R0 to $R1, file by file where a folder does not move. $Left counts the files that stay.
Function MoveTree
  Exch $R1
  Exch
  Exch $R0
  Push $R2
  Push $R3
  ${If} $R0 != $Last
    System::Call 'kernel32::MoveFileW(w R0, w R1) i .r8'
    ${If} $8 <> 0
    ${ElseIf} ${FileExists} "$R0\*.*"
      CreateDirectory "$R1"
      FindFirst $R2 $R3 "$R0\*.*"
      ${DoUntil} $R3 == ""
        ${If} $R3 != "."
        ${AndIf} $R3 != ".."
          Push "$R0\$R3"
          Push "$R1\$R3"
          Call MoveTree
        ${EndIf}
        FindNext $R2 $R3
      ${Loop}
      FindClose $R2
      RMDir "$R0"
    ${ElseIf} ${FileExists} "$R0"
      ${If} ${FileExists} "$R1"
      ${AndIfNot} ${FileExists} "$R1\*.*"
        Call SaveCollision
      ${EndIf}
      ${If} $8 = 0
        IntOp $Left $Left + 1
      ${EndIf}
    ${EndIf}
  ${EndIf}
  Pop $R3
  Pop $R2
  Pop $R0
  Pop $R1
FunctionEnd
; inventory.json stands for a whole version. It leaves the installation folder first and gets there
; last: after a power cut halfway, the next setup finds the earlier version by it.
Function MovePieces
  Push $R0
  Push $R1
  StrCpy $MoveTarget $R1
  StrCpy $Left 0
  StrCpy $Last "$R0\inventory.json"
  ${If} $R0 == $INSTDIR
    CreateDirectory "$R1"
    Push $Last
    Push "$R1\inventory.json"
    StrCpy $Last ""
    Call MoveTree
    ; Keep every other file in place until the version marker has really moved.
    ${If} $Left <> 0
      Goto piecesDone
    ${EndIf}
  ${EndIf}
  Push $R0
  Push $R1
  Call MoveTree
  ${If} $Left = 0
  ${AndIf} $Last != ""
    Push $Last
    Push "$R1\inventory.json"
    StrCpy $Last ""
    Call MoveTree
    RMDir "$R0"
  ${EndIf}
  piecesDone:
  Pop $R1
  Pop $R0
FunctionEnd
; Windows does not rename the working folder of a running program, and every app that was opened from
; the taskbar up to 1.5.0 has the one of Wing. Its files move all the same. A file that is in use for
; a moment, as by a virus scanner, gets ten seconds.
Function MoveFolder
  Exch $R1
  Exch
  Exch $R0
  Push $R2
  StrCpy $Moved "0"
  ${ForEach} $9 1 40 + 1
    System::Call 'kernel32::MoveFileW(w R0, w R1) i .r8 ?e'
    Pop $R2
    ${If} $8 <> 0
      StrCpy $Moved "1"
      ${ExitFor}
    ${EndIf}
    ; 5 is a file inside. Everything else is about the folders themselves.
    ${If} $R2 <> 5
      Call MovePieces
      ${If} $Left = 0
        StrCpy $Moved "1"
        ${ExitFor}
      ${EndIf}
    ${EndIf}
    Sleep 250
  ${Next}
  ${If} $Moved == "0"
    Call MovePieces
    ${If} $Left = 0
      StrCpy $Moved "1"
    ${Else}
      StrCpy $R2 $R0
      StrCpy $R0 $R1
      StrCpy $R1 $R2
      Call MovePieces
    ${EndIf}
  ${EndIf}
  Pop $R2
  Pop $R0
  Pop $R1
FunctionEnd
!macro MoveFolder from to
  Push "${from}"
  Push "${to}"
  Call MoveFolder
!macroend
Section "Achmage Wing"
  SetRegView 64
  SetShellVarContext current
  ; An upgrade that stopped halfway. Go on from the version before it.
  ${IfNot} ${FileExists} "$INSTDIR\inventory.json"
  ${AndIf} ${FileExists} "$INSTDIR.wing-backup\inventory.json"
    !insertmacro MoveFolder "$INSTDIR.wing-backup" "$INSTDIR"
    ${If} $Moved == "0"
      StrCpy $Reason "$(FolderInUse)"
      Goto pending
    ${EndIf}
  ${EndIf}
  DetailPrint "$(StepFiles)"
  SetDetailsPrint textonly
  SetOutPath "$INSTDIR.wing-next"
  SetOverwrite on
  File /r "..\out\payload\*.*"
  WriteUninstaller "$INSTDIR.wing-next\Uninstall.exe"
  SetOutPath "$TEMP"
  SetDetailsPrint both
  DetailPrint "$(StepStage)"
  !insertmacro WingRun "$INSTDIR.wing-next" "stage"
  ${If} $0 != "0"
    Call ReadReason
    ; The step may have stopped the installed version already. That one starts with its own scripts.
    StrCpy $1 "1"
    IfFileExists "$INSTDIR\aw.exe" restart discard
  ${EndIf}
  ; stage leaves a complete installation in place and moves anything else out of the way.
  StrCpy $WasUpgrade "0"
  ${If} ${FileExists} "$INSTDIR\inventory.json"
    StrCpy $WasUpgrade "1"
    !insertmacro MoveFolder "$INSTDIR" "$INSTDIR.wing-backup"
    ${If} $Moved == "0"
      StrCpy $Reason "$(FolderInUse)"
      Goto restart
    ${EndIf}
  ${EndIf}
  !insertmacro MoveFolder "$INSTDIR.wing-next" "$INSTDIR"
  ${If} $Moved == "0"
    StrCpy $Reason "$(FolderInUse)"
    Goto previous
  ${EndIf}
  ; From here on, Installed apps can remove whatever setup got to do.
  !insertmacro WriteRegistration "${VERSION}"
  !insertmacro WingRun "$INSTDIR" "$Mode"
  StrCmp $0 "0" connected
  ; 2 means that the user closed the window with the features.
  StrCpy $1 $0
  Call ReadReason
  DetailPrint "$(StepUndo)"
  StrCpy $0 "0"
  ${If} $WasUpgrade == "1"
    !insertmacro WingRun "$INSTDIR" "recover"
  ${ElseIf} $1 != "2"
    !insertmacro WingRun "$INSTDIR" "unregister"
  ${EndIf}
  StrCmp $0 "0" 0 pending
  !insertmacro MoveFolder "$INSTDIR" "$INSTDIR.wing-next"
  StrCmp $Moved "1" 0 pending
  !insertmacro ClearRegistration
  previous:
  ${If} $WasUpgrade == "1"
    !insertmacro MoveFolder "$INSTDIR.wing-backup" "$INSTDIR"
    StrCmp $Moved "1" 0 pending
    !insertmacro WriteRegistration "$OldVersion"
    restart:
    !insertmacro WingRun "$INSTDIR" "start"
    ${If} $0 != "0"
      StrCpy $Reason "$(RestartFailed) $\r$\n$Reason"
      Goto pending
    ${EndIf}
  ${EndIf}
  discard:
    StrCpy $INSTDIR "$INSTDIR.wing-next"
    !include "..\out\remove.nsh"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
    ${If} $1 == "2"
      MessageBox MB_OK|MB_ICONINFORMATION "$(Cancelled)" /SD IDOK
    ${Else}
      MessageBox MB_OK|MB_ICONEXCLAMATION "$(SetupFailed)" /SD IDOK
    ${EndIf}
    SetErrorLevel 1
    Abort
  pending:
    MessageBox MB_OK|MB_ICONEXCLAMATION "$(SetupPending)" /SD IDOK
    SetErrorLevel 1
    Abort
  connected:
  SendMessage 0xffff 0x001A 0 "STR:Environment" /TIMEOUT=2000
  StrCpy $Result "$(Installed)"
  ${GetParameters} $1
  ClearErrors
  ${GetOptions} $1 "/DEFERMAINTENANCE" $2
  ${If} ${Errors}
    finish:
    ; Windows shows the approval in front only for the program that the user is working in.
    BringToFront
    System::Call 'kernel32::SetEnvironmentVariable(t "WING_SETUP_WINDOW", t "$HWNDPARENT")'
    !insertmacro WingRun "$INSTDIR" "finish"
    System::Call 'kernel32::SetEnvironmentVariable(t "WING_SETUP_WINDOW", p 0)'
    ${If} $0 != "0"
      Call ReadReason
      MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "$(FinishFailed)" /SD IDCANCEL IDRETRY finish
      StrCpy $Result "$(Unfinished)"
      SetErrorLevel 3
    ${EndIf}
  ${EndIf}
  ${If} $WasUpgrade == "1"
    !insertmacro WingRun "$INSTDIR" "retire"
  ${EndIf}
SectionEnd
Function un.onInit
  SetRegView 64
  StrCpy $Mode "unregister"
  ${GetParameters} $1
  ClearErrors
  ${GetOptions} $1 "/PURGE" $2
  ${IfNot} ${Errors}
    StrCpy $Mode "unregister --all"
  ${EndIf}
  ${If} ${Silent}
    System::Call 'kernel32::SetEnvironmentVariable(t "WING_SILENT", t "1")'
  ${EndIf}
FunctionEnd
Function un.Confirm
  !insertmacro MUI_HEADER_TEXT "$(RemoveTitle)" "$(RemoveSubtitle)"
  nsDialogs::Create 1018
  Pop $0
  ${NSD_CreateLabel} 0 0 100% 100u "$(RemoveText)"
  Pop $0
  ${NSD_CreateCheckbox} 0 112u 100% 12u "$(RemoveAll)"
  Pop $Box
  ${If} $Mode != "unregister"
    ${NSD_Check} $Box
  ${EndIf}
  nsDialogs::Show
FunctionEnd
Function un.ConfirmLeave
  ; Only the interactive removal page may offer to resume interrupted file type restoration.
  System::Call 'kernel32::SetEnvironmentVariable(t "WING_INTERACTIVE_REMOVE", t "1")'
  StrCpy $Mode "unregister"
  ${NSD_GetState} $Box $0
  ${If} $0 == ${BST_CHECKED}
    StrCpy $Mode "unregister --all"
  ${EndIf}
FunctionEnd
Section "Uninstall"
  SetRegView 64
  SetShellVarContext current
  ; A setup that stopped early may have left no entry. The folder is always the same.
  ReadRegStr $1 HKCU "${UNKEY}" "InstallLocation"
  ${If} $1 == ""
    StrCpy $1 "$LOCALAPPDATA\Programs\Achmage Wing"
  ${EndIf}
  ${If} $1 != $INSTDIR
    MessageBox MB_OK|MB_ICONSTOP "$(NotOwned)" /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
  ; Files go last. Without either of these, only the rest of an earlier removal is left.
  ${If} ${FileExists} "$INSTDIR\aw.exe"
  ${OrIf} ${FileExists} "${DATA}\wing.ini"
    again:
    BringToFront
    !insertmacro WingRun "$INSTDIR" "$Mode"
    ${If} $0 != "0"
      Call un.ReadReason
      MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "$(RemoveFailed)" /SD IDCANCEL IDRETRY again
      SetErrorLevel 1
      Abort
    ${EndIf}
  ${EndIf}
  SendMessage 0xffff 0x001A 0 "STR:Environment" /TIMEOUT=2000
  !insertmacro ClearRegistration
  !include "..\out\remove.nsh"
  Delete "$INSTDIR\Uninstall.exe"
  SetOutPath "$TEMP"
  RMDir "$INSTDIR"
  ; The log goes last. Settings of the apps keep their folder.
  Delete "${DATA}\setup.log"
  RMDir "${DATA}"
  RMDir "$LOCALAPPDATA\Achmage"
SectionEnd
