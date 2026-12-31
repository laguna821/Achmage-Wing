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
  [void](New-Item -Path $shell -Force)
  [void](New-Item -Path "$shell\other" -Force)
  $drive="$testKey\Drive\shell"
  [void](New-Item -Path $drive -Force)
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
}finally{
  if($testKey -cmatch '^HKCU:\\Software\\AchmageWingTest-[0-9a-f]{32}$' -and (Test-Path -LiteralPath $testKey)){Remove-Item -LiteralPath $testKey -Recurse -Confirm:$false}
  foreach($f in $Bar,"$Root\launchers\Wing Files.exe","$Root\files\rustyfiles.exe","$HomeDir\folder-owner.json"){if(Test-Path -LiteralPath $f){[IO.File]::Delete($f)}}
  foreach($dir in "$HomeDir\launchers","$HomeDir\bar","$HomeDir\files",$HomeDir){if(Test-Path -LiteralPath $dir){[IO.Directory]::Delete($dir)}}
}
