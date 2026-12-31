# No machine writes or launches. Test against a private directory and a volatile registry fixture.
$ErrorActionPreference='Stop'
$original=$env:LOCALAPPDATA
$base=Join-Path ([IO.Path]::GetTempPath()) ('wing-power-'+[Guid]::NewGuid().ToString('N'))
$env:LOCALAPPDATA=$base
$fixture='Software\Achmage\WingTest'+[guid]::NewGuid().ToString('N')
function Start-Process {throw 'No launches in the profile test'}
try{
  $scriptPath=Join-Path (Split-Path $PSScriptRoot -Parent) 'installer\power.ps1'
  $body=[IO.File]::ReadAllText($scriptPath)
  . ([scriptblock]::Create($body)) -Action initialize | Out-Null
  if((Read-Mode) -ne 'saver'){throw 'Default profile'}
  $Shadow=$fixture
  $Machine='HKCU:\'+$fixture
  $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($fixture)
  $key.SetValue($Names[0],[byte[]](1,0,0,0))
  $key.SetValue($Names[1],[byte[]](1,2,3))
  $key.SetValue($Names[2],[byte[]](1,0,0,0))
  $key.SetValue($Names[3],1)
  Set-Overlay $true
  Set-Overlay $true
  if(($key.GetValue($Names[0]) -join ',') -ne '0,0,0,0'){throw 'Overlay not changed'}
  $key.SetValue($Names[2],[byte[]](2,0,0,0))
  Set-Overlay $false
  if(($key.GetValue($Names[0]) -join ',') -ne '1,0,0,0' -or ($key.GetValue($Names[1]) -join ',') -ne '1,2,3' -or
    ($key.GetValue($Names[2]) -join ',') -ne '2,0,0,0' -or $key.GetValueKind($Names[3]) -ne 'DWord'){throw 'Overlay restore'}
  foreach($damage in (([string][char]0)*40),'{"schema":1,'){
    Set-Overlay $true
    [IO.File]::WriteAllText($Journal,$damage)
    Set-Overlay $false
    if([IO.File]::Exists($Journal)){throw 'Damaged overlay receipt'}
    $key.SetValue($Names[0],[byte[]](1,0,0,0))
  }
  $script:calls=@()
  function Invoke-PowerSetup($vendor,$edge){$script:calls+=("$vendor $edge")}
  Update-Power 'extreme' $true
  Update-Power 'normal' $false
  if(($script:calls -join ',') -ne 'vendors-on extreme,vendors-off keep' -or (Read-Mode) -ne 'normal'){throw 'Profile dispatch'}
  # Exercise the same resolver used by opt-in and uninstall without opening a service.
  $src=[IO.File]::ReadAllText((Join-Path (Split-Path $PSScriptRoot -Parent) 'integrations\WingSetup.cs'))
  $begin=$src.IndexOf('static string HpImage(')
  $end=$src.IndexOf('static void SetHp(')
  if($begin -lt 0 -or $end -le $begin){throw 'HP path resolver unavailable'}
  Add-Type -TypeDefinition ('using System; using System.IO; public static class WingHpTest {public '+$src.Substring($begin,$end-$begin)+'}')
  $tail='\System32\DriverStore\FileRepository\hpanalyticscomp.inf_amd64_deadbeef\x64\TouchpointAnalyticsClientService.exe'
  $expected=[Environment]::GetFolderPath('Windows')+$tail
  foreach($x in @($expected,('%SystemRoot%'+$tail),('"%systemroot%'+$tail+'"'))){
    if([WingHpTest]::HpImage($x) -ine $expected){throw 'HP service path missing'}
  }
  foreach($x in @(('%TEMP%'+$tail),($expected+' /other'),$expected.Replace('deadbeef','..\other'),$expected.Replace('\x64\','\other\'))){
    if([WingHpTest]::HpImage($x)){throw 'Unexpected service path allowed'}
  }
  # A work or school account (Microsoft Entra ID) has another kind of identifier.
  $begin=$src.IndexOf('static bool Person(')
  $end=$src.IndexOf('static void SetDvr(')
  if($begin -lt 0 -or $end -le $begin){throw 'Account check unavailable'}
  Add-Type -TypeDefinition ('using System; using System.Security.Principal; public static class WingPersonTest {public '+$src.Substring($begin,$end-$begin)+'}')
  foreach($row in @('S-1-5-21-1111111111-2222222222-3333333333-1001',$true),@('S-1-12-1-1111111111-1222222222-3333333333-444444444',$true),@('S-1-5-18',$false),@('S-1-5-32-544',$false),@('S-1-1-0',$false)){
    if([WingPersonTest]::Person([Security.Principal.SecurityIdentifier]::new($row[0])) -ne $row[1]){throw "Account check: $($row[0])"}
  }
  $other=[WingPersonTest].GetMethod('OtherAccount',[Reflection.BindingFlags]'NonPublic,Static')
  $sid='S-1-5-21-1111111111-2222222222-3333333333-1001'
  foreach($row in @('S-1-12-1-1111111111-1222222222-3333333333-444444444',$true),@($sid,$false),@('broken',$false),@('S-1-5-18',$false)){
    if($other.Invoke($null,@($row[0],$sid)) -ne $row[1]){throw "External owner check: $($row[0])"}
  }
  'Power profile, rollback, external edits, batched request, HP path and account checks OK'
}finally{
  $env:LOCALAPPDATA=$original
  if($key){$key.Dispose()}
  [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($fixture,$false)
  $dir=Join-Path $base 'Achmage\Wing'
  if([IO.Directory]::Exists($dir)){
    foreach($f in [IO.Directory]::GetFiles($dir)){[IO.File]::Delete($f)}
    [IO.Directory]::Delete($dir)
    [IO.Directory]::Delete((Join-Path $base 'Achmage'))
    [IO.Directory]::Delete($base)
  }
}
