# Wing power profile. User writes are scoped to a short list of typed values.
[CmdletBinding()]
param([ValidateSet('status','panel','normal','saver','extreme','restore','vendors-on','vendors-off','initialize','record-vendors','restore-user')][string]$Action='status')
$ErrorActionPreference='Stop'
# PowerShell 7 callers may pass their module list to a hidden Windows PowerShell host.
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath=[IO.Path]::Combine($PSHOME,'Modules')}
$Root=$PSScriptRoot
$HomeDir=Join-Path $env:LOCALAPPDATA 'Achmage\Wing'
$ModeFile=Join-Path $HomeDir 'power-mode'
$Marker=Join-Path $HomeDir 'vendors.enabled'
$Journal=Join-Path $HomeDir 'power-user.json'
$SidValue=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$Machine='HKLM:\SOFTWARE\Achmage\WingIntegrations'
$Edge='SOFTWARE\Policies\Microsoft\Edge'
$Shadow='Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS'
$Names=@('IsShadowPlayEnabled','IsShadowPlayEnabledUser','RecEnabled','DwmDvrEnabledV1')
function Read-Mode {
  if([IO.File]::Exists($ModeFile)){
    $s=[IO.File]::ReadAllText($ModeFile).Trim()
    if($s -in 'normal','saver','extreme'){return $s}
  }
  'saver'
}
function Save-Power([string]$Path,[string]$Value){
  [void][IO.Directory]::CreateDirectory($HomeDir)
  $tmp=$Path+'.'+[guid]::NewGuid().ToString('N')
  $bytes=[Text.UTF8Encoding]::new($false).GetBytes($Value)
  try{
    # On the disk before it replaces the last one, in case the power goes.
    $stream=[IO.File]::Create($tmp)
    try{$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
    if([IO.File]::Exists($Path)){[IO.File]::Replace($tmp,$Path,$Path+'.previous',$true)}
    else{[IO.File]::Move($tmp,$Path)}
  }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function Get-PowerState {
  $reg=Get-ItemProperty -LiteralPath $Machine -ErrorAction SilentlyContinue
  $k=Get-ItemProperty -LiteralPath ("HKCU:\"+$Edge) -ErrorAction SilentlyContinue
  $owned=@('PowerAMD','PowerMuse','PowerHP'|Where-Object {$reg.$_ -eq $SidValue})
  [pscustomobject]@{mode=Read-Mode;edgeOwner=$reg."EdgeMode_$SidValue";edgeTimeout=$k.SleepingTabsTimeout
    vendorOptIn=([IO.File]::Exists($Marker) -or $owned.Count -gt 0);machineChanges=$owned
    nvidiaJournal=[IO.File]::Exists($Journal);dropboxAuto=[IO.File]::Exists((Join-Path $HomeDir 'care-dropbox.enabled'))
    nextFilesLaunch=$true}
}
function Set-Overlay([bool]$On){
  # No command, key, previous data or path is read from the user journal.
  $saved=@()
  if([IO.File]::Exists($Journal)){
    # After a power cut it can be unreadable. Then nothing is known, and nothing is put back.
    try{$receipt=[IO.File]::ReadAllText($Journal)|ConvertFrom-Json}catch{$receipt=$null}
    if($receipt.schema -eq 1){$saved=@($receipt.names|Where-Object {$_ -in $Names})}
  }
  $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Shadow,$true)
  try{
    if($key){
      foreach($n in $Names){
        $v=$key.GetValue($n)
        if($v -isnot [byte[]] -or $v.Length -ne 4){continue}
        $flag=[BitConverter]::ToUInt32($v,0)
        if($On -and $flag -eq 1 -and $n -notin $saved){
          $saved+=$n
          Save-Power $Journal (@{schema=1;names=$saved}|ConvertTo-Json -Compress)
          $key.SetValue($n,[byte[]](0,0,0,0),[Microsoft.Win32.RegistryValueKind]::Binary)
        }elseif(!$On -and $n -in $saved -and $flag -eq 0){
          $key.SetValue($n,[byte[]](1,0,0,0),[Microsoft.Win32.RegistryValueKind]::Binary)
        }
      }
    }
  }finally{if($key){$key.Dispose()}}
  if(!$On -and [IO.File]::Exists($Journal)){[IO.File]::Delete($Journal)}
}
function Invoke-PowerSetup([string]$Vendor,[string]$Mode){
  if($Vendor -eq 'keep' -and $Mode -eq 'keep'){return}
  $exe=Join-Path $Root 'wing-setup.exe'
  $hash=([IO.File]::ReadAllText((Join-Path $Root 'inventory.json'))|ConvertFrom-Json).'wing-setup.exe'
  $sha=[Security.Cryptography.SHA256]::Create()
  $stream=$null
  try{
    $stream=[IO.File]::OpenRead($exe)
    $actual=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')
  }finally{if($stream){$stream.Dispose()};$sha.Dispose()}
  if(!$hash -or $actual -ine $hash){throw 'Wing setup integrity check failed'}
  $caller=[Diagnostics.Process]::GetCurrentProcess()
  try{
    $argsList=@('skip','keep',$SidValue,$caller.Id,$caller.StartTime.ToFileTimeUtc(),$Vendor,$Mode)
    $proc=Start-Process -FilePath $exe -ArgumentList $argsList -WindowStyle Hidden -Verb RunAs -PassThru -Wait
    if($proc.ExitCode){throw "Wing setup incomplete ($($proc.ExitCode))"}
  }finally{$caller.Dispose();if($proc){$proc.Dispose()}}
}
function Update-Power([string]$Next,[bool]$Vendors){
  $current=Get-PowerState
  $machine=if($current.vendorOptIn -eq $Vendors){'keep'}elseif($Vendors){'vendors-on'}else{'vendors-off'}
  $edge=if($current.edgeOwner -eq $Next -or (!$current.edgeOwner -and $Next -eq 'normal')){'keep'}else{$Next}
  Invoke-PowerSetup $machine $edge
  Save-Power $ModeFile $Next
  if($Vendors){Save-Power $Marker '1'}
  Set-Overlay $Vendors
  if(!$Vendors -and [IO.File]::Exists($Marker)){[IO.File]::Delete($Marker)}
}
function Show-Power {
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  [Windows.Forms.Application]::EnableVisualStyles()
  $initial=Get-PowerState
  $f=New-Object Windows.Forms.Form
  $f.Text='Achmage Wing  ·  메모리 절약'
  $f.AutoScaleMode='Dpi';$f.ClientSize=New-Object Drawing.Size(580,355)
  $f.StartPosition='CenterScreen';$f.FormBorderStyle='FixedDialog';$f.MaximizeBox=$false
  $f.Font=New-Object Drawing.Font('Malgun Gothic',10)
  $modes=@('normal','saver','extreme')
  $labels=@('일반     앱 설정 유지  ·  검색 대기 10분','절약     검색할 때 색인 로드  ·  검색 대기 3분  ·  Edge 5분','최대     검색할 때 색인 로드  ·  검색 대기 1분  ·  Edge 30초')
  $radios=@()
  for($i=0;$i -lt 3;$i++){
    $r=New-Object Windows.Forms.RadioButton
    $r.SetBounds(22,(18+40*$i),540,34);$r.Text=$labels[$i];$r.Checked=$initial.mode -eq $modes[$i]
    $radios+=$r;$f.Controls.Add($r)
  }
  $v=New-Object Windows.Forms.CheckBox
  $v.SetBounds(22,151,540,55);$v.Checked=$initial.vendorOptIn
  $v.Text="선택 사항     NVIDIA 녹화와 AMD 녹화 자동 시작 끄기"+[Environment]::NewLine+"                   HP 분석 자동 시작과 MuseHub 로그인 실행 끄기"
  $f.Controls.Add($v)
  $info=New-Object Windows.Forms.Label;$info.SetBounds(22,217,540,65)
  $info.Text="열려 있는 파일과 Dropbox 동기화를 유지합니다. 탐색기는 다음 실행에 적용됩니다. Edge 정책은 지원되는 프로필에만 적용됩니다."
  $f.Controls.Add($info)
  foreach($item in @(@(22,'원래대로'),@(310,'취소'),@(435,'적용'))){
    $btn=New-Object Windows.Forms.Button;$btn.SetBounds($item[0],292,118,40);$btn.Text=$item[1]
    $btn.add_Click({
      try{
        if($this.Text -eq '원래대로'){Update-Power 'normal' $false}
        if($this.Text -eq '적용'){
          for($j=0;$j -lt 3;$j++){if($radios[$j].Checked){Update-Power $modes[$j] $v.Checked;break}}
        }
        $f.Close()
      }catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Wing')}
    });$f.Controls.Add($btn)
  }
  try{[void]$f.ShowDialog()}finally{$f.Dispose()}
}
if($Action -eq 'panel'){Show-Power;return}
if($Action -ne 'status'){
  [void][IO.Directory]::CreateDirectory($HomeDir)
  $lock=[IO.File]::Open((Join-Path $HomeDir 'power.lock'),'OpenOrCreate','ReadWrite','None')
  try{
    switch($Action){
      'initialize' {if(![IO.File]::Exists($ModeFile)){Save-Power $ModeFile 'saver'}}
      'record-vendors' {Save-Power $Marker '1';Set-Overlay $true}
      'restore-user' {Set-Overlay $false}
      'vendors-on' {Update-Power (Read-Mode) $true}
      'vendors-off' {Update-Power (Read-Mode) $false}
      'restore' {Update-Power 'normal' $false}
      default {Update-Power $Action (Get-PowerState).vendorOptIn}
    }
  }finally{$lock.Dispose()}
}
Get-PowerState|ConvertTo-Json -Depth 4 -Compress
