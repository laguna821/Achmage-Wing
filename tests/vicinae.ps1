$ErrorActionPreference='Stop'
$Root=Join-Path ([IO.Path]::GetTempPath()) ('WingVicinae-'+[guid]::NewGuid().ToString('N'))
$TestDir=$Root
$Root=Join-Path $TestDir '한글 경로 Ω 🪟'
$HomeDir=$Root
$Bar=Join-Path $Root 'smooth.exe'
. (Join-Path $PSScriptRoot '..\installer\vicinae.ps1')
function Get-VicinaeFiles {
  @{links=$Root;explorer="$Root\File Explorer.lnk";config="$Root\settings.json";voice="$Root\apps.json";installed=$true;receipt="$Root\receipt.json"}
}
function Write-WingText($Target,$Text){[IO.File]::WriteAllText($Target,$Text)}
function Write-WingStep($text){}
function Assert-Vicinae($ok,$msg){if(!$ok){throw $msg};"$msg OK"}
$p=Get-VicinaeFiles
[void][IO.Directory]::CreateDirectory($Root)
$c=@{associations='1'}
try{
  foreach($r in Get-WingRoutes){
    $c[$r.key]='1'
    [void][IO.Directory]::CreateDirectory("$Root\launchers")
    [IO.File]::WriteAllText((Get-WingEntry $r),'')
    $file=Join-Path $Root $r.ico
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
    [IO.File]::WriteAllText($file,'')
  }
  [IO.File]::WriteAllText($Bar,'')
  $raw="{\n // keep this comment\n `"providers`":{`"files`":{ `"preferences`":{} }}, `"favorites`":[]}".Replace('\n',"`n")
  Write-WingText $p.config $raw
  Write-WingText $p.voice (@{'파일탐색기'=$p.explorer;'계산기'='my calculator.lnk'}|ConvertTo-Json)
  Sync-WingVicinae $c
  foreach($r in Get-WingRoutes){
    $path=Join-Path $Root ($r.name+'.lnk')
    Assert-Vicinae (Test-WingLink $path $r) ('Unicode link '+$r.key)
    $savedLink=[AchmageWing.Shortcut]::Read($path)
    Assert-Vicinae ($savedLink.TargetPath -eq (Get-WingEntry $r) -and !$savedLink.Arguments -and
      $savedLink.WorkingDirectory -eq $Root -and $savedLink.IconPath -eq (Join-Path $Root $r.ico)) ('Unicode target and icon '+$r.key)
  }
  $first=[IO.File]::ReadAllText($p.config)
  Assert-Vicinae (($first|ConvertFrom-WingJson).providers.files.enabled -eq $false) 'Use Wing file index'
  $ep=($first|ConvertFrom-WingJson).providers.applications.entrypoints
  Assert-Vicinae ($ep.Count -eq 20 -and $ep['win32:aumid:microsoft.windows.explorer'].enabled -eq $false) 'Eight Wing and twelve builtin entries'
  foreach($path in '\system32\notepad.exe','\notepad.exe','\system32\snippingtool.exe'){
    $id='win32:'+$env:SystemRoot.ToLowerInvariant()+$path
    Assert-Vicinae ($ep.Contains($id) -and $ep[$id].enabled -eq $false) ('Win10 legacy route '+$path)
  }
  $map=[IO.File]::ReadAllText($p.voice)|ConvertFrom-WingJson
  Assert-Vicinae ($map['계산기'] -eq 'my calculator.lnk' -and (Test-Path -LiteralPath $map['파일탐색기'])) 'Voice links and custom choice'
  Sync-WingVicinae $c
  Assert-Vicinae ($first -ceq [IO.File]::ReadAllText($p.config)) 'Idempotent restart'
  $c.note='0';Sync-WingVicinae $c
  Assert-Vicinae (![IO.File]::ReadAllText($p.config).Contains('windowsnotepad')) 'Disable one tool'
  $map=[IO.File]::ReadAllText($p.voice)|ConvertFrom-WingJson
  $map['사진']='personal viewer.lnk'
  Write-WingText $p.voice ($map|ConvertTo-Json)
  Sync-WingVicinae @{}
  $map=[IO.File]::ReadAllText($p.voice)|ConvertFrom-WingJson
  Assert-Vicinae ($map['사진'] -eq 'personal viewer.lnk' -and $map['파일탐색기'] -eq $p.explorer) 'Preserve later choices and restore Explorer'
  Assert-Vicinae ($raw -ceq [IO.File]::ReadAllText($p.config)) 'Original JSONC restored'
  Assert-Vicinae (!(Test-Path $p.receipt) -and !(Get-ChildItem $Root -Filter '*.lnk')) 'Owned links and receipt removed'
  foreach($damage in (([string][char]0)*40),'{"root":"C:'){
    Sync-WingVicinae $c
    Write-WingText $p.receipt $damage
    Sync-WingVicinae $c
    Assert-Vicinae ([IO.File]::ReadAllText($p.receipt)|ConvertFrom-WingJson).root 'Damaged receipt written anew'
    Write-WingText $p.receipt $damage
    Sync-WingVicinae @{}
    Assert-Vicinae (!(Test-Path $p.receipt) -and !(Get-ChildItem $Root -Filter '*.lnk')) 'Owned links removed without a receipt'
    Write-WingText $p.config $raw
  }
  $raw='{"providers":{"applications":{"entrypoints":{"win32:aumid:microsoft.windows.explorer":{"enabled":true,"alias":"personal"}}}}}'
  Write-WingText $p.config $raw
  Sync-WingVicinae $c
  $new=[IO.File]::ReadAllText($p.config).Replace('"alias":"personal"','"alias":"new"')
  Write-WingText $p.config $new
  Sync-WingVicinae @{}
  Assert-Vicinae ([IO.File]::ReadAllText($p.config) -ceq $raw.Replace('personal','new')) 'Existing settings and subsequent edits'
}finally{
  $base=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
  $full=[IO.Path]::GetFullPath($TestDir)
  if([IO.Path]::GetDirectoryName($full) -eq $base -and [IO.Path]::GetFileName($full) -match '^WingVicinae-[a-f0-9]{32}$'){
    Remove-Item -LiteralPath $full -Recurse -Force
  }
}
