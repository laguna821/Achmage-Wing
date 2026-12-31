# Only this test's HKCU sandbox and fixture files are touched.
$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
$null=. "$project\installer\wing.ps1" features
$token=[guid]::NewGuid().ToString('N')
$testKey="HKCU:\Software\AchmageWingTest-$token"
$HomeDir=Join-Path $project "out\folder-test-$token"
$Root=$HomeDir
$Bar=Join-Path $Root 'bar\smooth.exe'
$enabled=@{associations='1';files='1'}
function Get-FolderBase {$testKey}
function Notify-WingShell {}
function Assert-State($ok,[string]$name){if(!$ok){throw $name};"ok $name"}
try{
  Write-WingText $Bar 'fixture'
  Write-WingText "$Root\launchers\Wing Files.exe" 'fixture'
  Write-WingText "$Root\files\rustyfiles.exe" 'fixture'
  $shell="$testKey\Directory\shell"
  New-WingKey "$shell\other"
  $drive="$testKey\Drive\shell"
  New-WingKey $drive
  Set-Item -LiteralPath $drive -Value 'none'
  Set-WingFolders $enabled
  Set-WingFolders $enabled
  Assert-State ((Get-Item $shell).GetValue('') -ceq 'open') 'folder open verb active'
  Assert-State ((Get-Item "$shell\open\command").GetValue('') -ceq (Get-FolderCommand)) 'path quoted for GUI launcher'
  Remove-WingDefault "$shell\open\command"
  Set-WingFolders $enabled
  Assert-State ((Get-Item "$shell\open\command").GetValue('') -ceq (Get-FolderCommand)) 'missing owned open command repaired'
  Undo-WingFolders
  Assert-State ($null -eq (Get-Item $shell).GetValue('')) 'absent original value restored'
  Assert-State ((Get-Item $drive).GetValue('') -ceq 'none') 'drive value restored'
  Assert-State ((Test-Path "$shell\other") -and !(Test-Path "$shell\open")) 'other actions preserved'
  Set-WingFolders $enabled
  Set-Item -LiteralPath "$shell\open\command" -Value 'OtherApp'
  Set-Item -LiteralPath $drive -Value 'SomeoneElse'
  Set-WingFolders @{files='0'}
  Assert-State ((Get-Item "$shell\open\command").GetValue('') -ceq 'OtherApp') 'newer user command wins'
  Assert-State ((Get-Item $drive).GetValue('') -ceq 'SomeoneElse') 'newer user verb wins'
  Set-WingFolders $enabled
  Assert-State (!(Test-Path "$HomeDir\folder-owner.json")) 'unowned handlers left in place'
  Undo-WingFolders
  # A new Windows account has none of these keys. Windows PowerShell writes the missing value as {}
  # unless it is a real null, and 1.4.0 and 1.5.0 then refused their own record: no way back.
  Remove-Item -LiteralPath $testKey -Recurse -Confirm:$false
  Set-WingFolders $enabled
  Assert-State ((Get-Item $drive).GetValue('') -ceq 'open') 'folder route added to a new account'
  $record=[IO.File]::ReadAllText("$HomeDir\folder-owner.json")
  Assert-State ($record -notmatch '\{\}') "missing value kept as null: $record"
  Undo-WingFolders
  Assert-State (!(Test-Path $drive) -and !(Test-Path "$testKey\Directory")) 'new account left as it was'
  Set-WingFolders $enabled
  [IO.File]::Delete("$HomeDir\folder-owner.json")
  Set-Item -LiteralPath $drive -Value 'custom'
  Set-WingFolders $enabled
  Assert-State ((Get-Item $drive).GetValue('') -ceq 'custom') 'lost receipt does not override the newer drive verb'
  Undo-WingFolders
  Assert-State ((Get-Item $drive).GetValue('') -ceq 'custom') 'removal preserves the newer drive verb'
  Remove-Item -LiteralPath "$testKey\Drive" -Recurse -Confirm:$false
  Set-WingFolders $enabled
  $record=[IO.File]::ReadAllText("$HomeDir\folder-owner.json")
  Write-WingText "$HomeDir\folder-owner.json" ($record -replace '"before":null','"before":{}')
  Undo-WingFolders
  Assert-State (!(Test-Path $drive) -and !(Test-Path "$testKey\Directory") -and !(Test-Path "$HomeDir\folder-owner.json")) 'record from 1.4.0 or 1.5.0 undone'
  # A power cut can leave zeros or half a record. Wing knows its own commands without it.
  $records="$HomeDir\folder-owner.json","$HomeDir\wing-shell-11.json"
  $computer="$testKey\CLSID\{20D04FE0-3AEA-1069-A2D8-08002B30309D}"
  foreach($damage in (([string][char]0)*40),'{"command":"C:',$null){
    function Set-Damage {foreach($file in $records){if($damage){Write-WingText $file $damage}else{[IO.File]::Delete($file)}}}
    Set-WingFolders $enabled
    Sync-WingShellRoutes $true
    Set-Damage
    Set-WingFolders $enabled
    Sync-WingShellRoutes $true
    Assert-State (!@($records|Where-Object {!([IO.File]::ReadAllText($_)|ConvertFrom-Json)}).Count) 'damaged records written anew'
    Set-Damage
    Set-Item -LiteralPath "$computer\shell\open\command" -Value 'SomeoneElse'
    Undo-WingFolders
    Sync-WingShellRoutes $false
    Assert-State (!(Test-Path $drive) -and !(Test-Path "$testKey\Directory") -and !(Test-Path "$testKey\Folder")) 'folders undone without a record'
    Assert-State ((Get-Item "$computer\shell\open\command").GetValue('') -ceq 'SomeoneElse') 'the command of someone else stays'
    Assert-State (!@($records|Where-Object {Test-Path $_}).Count) 'no record left'
    Remove-Item -LiteralPath "$testKey\CLSID" -Recurse -Confirm:$false
  }
  # Other programs delete keys next to ours while setup runs.
  foreach($i in 1..200){New-WingKey "$testKey\app$i"}
  $other=[PowerShell]::Create()
  [void]$other.AddScript({
    param($name,$end)
    $user=[Microsoft.Win32.Registry]::CurrentUser
    while([DateTime]::UtcNow -lt $end){
      foreach($i in 1..40){$user.CreateSubKey("$name\new$i").Dispose()}
      foreach($i in 1..40){$user.DeleteSubKey("$name\new$i",$false)}
    }
  }).AddArgument($testKey.Substring(6)).AddArgument([DateTime]::UtcNow.AddSeconds(60))
  $null=$other.BeginInvoke()
  try{
    foreach($i in 1..8){
      Set-WingFolders $enabled
      if((Get-Item $drive).GetValue('') -cne 'open'){throw 'no folder route'}
      Undo-WingFolders
    }
  }finally{$other.Stop();$other.Dispose()}
  Assert-State (!(Test-Path $drive)) 'folder route added while other keys go away'
}finally{
  if($testKey -cmatch '^HKCU:\\Software\\AchmageWingTest-[0-9a-f]{32}$' -and (Test-Path -LiteralPath $testKey)){Remove-Item -LiteralPath $testKey -Recurse -Confirm:$false}
  foreach($f in $Bar,"$Root\launchers\Wing Files.exe","$Root\files\rustyfiles.exe","$HomeDir\folder-owner.json","$HomeDir\wing-shell-11.json","$HomeDir\setup.log"){if(Test-Path -LiteralPath $f){[IO.File]::Delete($f)}}
  foreach($dir in "$HomeDir\launchers","$HomeDir\bar","$HomeDir\files",$HomeDir){if(Test-Path -LiteralPath $dir){[IO.Directory]::Delete($dir)}}
}
