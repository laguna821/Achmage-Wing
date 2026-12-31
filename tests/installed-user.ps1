# Read-only verification for a full installation. Run in a standalone Windows
# session. Never accept a package-private view of the profile or HKCU as proof.
#Requires -Version 7.2
[CmdletBinding()]
param([switch]$RequireVicinae)
$ErrorActionPreference='Stop'
if(!$IsWindows){throw 'Run this check on Windows.'}
if(!('WingCheck.Host' -as [type])){
  Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace WingCheck {
  public static class Host {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)]
    static extern int GetCurrentPackageFullName(ref uint length, IntPtr buffer);
    public static bool Unpackaged() {
      uint length = 0;
      return GetCurrentPackageFullName(ref length, IntPtr.Zero) == 15700;
    }
  }
}
"@
}
if(![WingCheck.Host]::Unpackaged()){
  throw 'Run from a standalone Windows PowerShell 7 process outside the packaged installer or editor.'
}
$install=Join-Path $env:LOCALAPPDATA 'Programs\Achmage Wing'
$user=Join-Path $env:LOCALAPPDATA 'Achmage\Wing'
$uninstall=Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\AchmageWing'
if($uninstall.InstallLocation -ne $install -or $uninstall.UninstallString -ne ('"'+$install+'\Uninstall.exe"') -or
   ![IO.File]::Exists("$install\Uninstall.exe")){throw 'Missing or mismatched Installed apps entry'}
if(![IO.File]::Exists("$user\wing.ini")){throw 'The Windows account cannot see wing.ini'}
. "$install\wing.ps1" features | Out-Null
$cfg=Read-Options
if($cfg.scope -ne (Get-Scope) -or $cfg.associations -ne '1'){throw 'Use an active full-integration profile'}
if($cfg.login -eq '1' -and (Get-RunValue 'AchmageWing') -ne ('"'+$Bar+'" --wing start')){throw 'Startup entry missing'}
$v=Get-VicinaeFiles
$inventory=Get-Content -LiteralPath "$install\inventory.json" -Raw|ConvertFrom-Json -AsHashtable
$ids=@()
if($RequireVicinae){
  if(!$v.installed){throw 'Vicinae installation missing'}
  $encoding=[Console]::OutputEncoding
  try{
    # Vicinae prints UTF-8 paths even in a hidden shell with a Korean legacy code page.
    [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
    $ids=@(& "$env:LOCALAPPDATA\Programs\Vicinae\bin\vicinae.exe" cmd ls)
    if($LASTEXITCODE -ne 0){throw 'Could not read Vicinae command list'}
  }finally{[Console]::OutputEncoding=$encoding}
}
$ok=0
foreach($r in Get-WingRoutes){
  $entry=Get-WingEntry $r
  $lnk=Join-Path $v.links ($r.name+'.lnk')
  if($cfg[$r.key] -ne '1'){throw ('Disabled in full-install test: '+$r.key)}
  if(!(Test-WingLink $lnk $r)){throw ('Missing shortcut for '+$r.key)}
  $link=[AchmageWing.Shortcut]::Read($lnk)
  if($link.TargetPath -ne $entry -or $link.Arguments){throw ('Stale shortcut for '+$r.key)}
  if($RequireVicinae -and $ids -notcontains ('applications:win32:'+$entry.ToLowerInvariant())){throw ('Not indexed: '+$r.key)}
  foreach($rel in ('launchers/'+$r.app+'.exe'),($r.ico.Replace('\','/'))){
    if((Get-FileHash -LiteralPath (Join-Path $install $rel)).Hash -ne $inventory[$rel]){throw ('Invalid file: '+$rel)}
  }
  $ok++
}
if($ok -ne 8){throw 'Expected eight independent launchers'}
foreach($kind in 'Directory','Drive'){
  $shell=Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$kind\shell"
  $handler=Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$kind\shell\open\command"
  if($shell.GetValue('') -ne 'open' -or $handler.GetValue('') -cne (Get-FolderCommand)){throw "No active Wing handler for $kind"}
}
$beforeChoices=Get-Content -LiteralPath $TypeReceipt -Raw|ConvertFrom-Json -AsHashtable
$registered=@{}
$selected=@{}
foreach($tool in $FileTypes.Keys){
  if(!(Test-WingFileTool $cfg $tool)){continue}
  $prog='AchmageWing.'+$tool
  $cmd=Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$prog\shell\open\command"
  if($cmd.GetValue('') -cne (Get-WingOpenCommand $tool)){throw "Stale handler for $prog"}
  # An older IeumOffice opens only a part of the list.
  $offered=if($tool -eq 'ieum'){@(Get-WingOfficeTypes)}else{$FileTypes[$tool]}
  foreach($ext in $offered){
    $typeId=Get-WingTypeId $tool $ext
    $cap=Get-Item -LiteralPath "HKCU:\Software\Achmage\Wing\Capabilities\$tool\FileAssociations"
    if($cap.GetValue($ext) -ne $typeId){throw "Stale association for $ext"}
    $key=Get-Item -LiteralPath "HKCU:\Software\Classes\$ext\OpenWithProgids" -ErrorAction SilentlyContinue
    $owned=$key -and $key.GetValueNames() -contains $prog
    $choice=Get-Choice $ext
    $offeredNow=Test-WingOfferHandler $tool $ext $typeId
    if($owned -ne $offeredNow){
      # Registration preceded the Settings choice. An implicit handler such
      # as Word.Template.8 may have required suppressing a second fallback.
      $offeredBefore=& {
        function Get-Choice($extension){$beforeChoices[$extension]}
        Test-WingOfferHandler $tool $ext $typeId
      }
      if($owned -or !$offeredNow -or $offeredBefore -or !$beforeChoices.Contains($ext) -or
          $tool -ne 'ieum' -or $choice -ne $typeId -or $typeId -ne $prog -or
          (Get-WingEffectiveApp $ext) -ine $IeumExe){throw "Unexpected Open With registration for $ext"}
      "Verified preserved fallback and subsequent explicit selection for $ext"
    }
    $registered[$ext]=$true
    if($choice -eq $prog){$selected[$ext]=$true}
  }
}
"Verified Windows user profile, uninstall entry, $ok app links, folder and drive handlers"
$report=Get-WingDefaultReport $cfg
# Types that the user gave to another Achmage app stay with it.
$others=@($registered.Keys|Where-Object {Test-WingOtherAchmageApp $_}).Count
if($registered.Count-$others -ne $report.Total){throw 'Registration and preferred type counts disagree'}
$legacy=Get-Item -LiteralPath (Get-WingTextClassRoot) -ErrorAction SilentlyContinue
if($legacy -and $legacy.GetValue('AchmageWingOwner') -ceq (Get-WingOpenCommand 'note')){
  $open=Get-Item -LiteralPath ((Get-WingTextClassRoot)+'\shell\open\command')
  if($open.GetValue('') -cne (Get-WingOpenCommand 'note')){throw 'WinRustText registration changed'}
}
"Effective Windows defaults: $($report.Total-$report.Pending) of $($report.Total). Explicit AchmageWing IDs: $($selected.Count). App launches are a separate check."
