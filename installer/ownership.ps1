# The Windows account chooses default apps. Only registrations owned by this install are reversible here.
$PathReceipt=Join-Path $HomeDir 'path-owner.json'
function Get-UserPath {
  $key=Get-Item -LiteralPath 'HKCU:\Environment' -ErrorAction SilentlyContinue
  if($key){return $key.GetValue('Path',$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)}
}
function Set-UserPath($value){
  if($null -eq $value){
    Remove-ItemProperty -LiteralPath 'HKCU:\Environment' -Name Path -ErrorAction Stop
  }else{
    if(!(Test-Path -LiteralPath 'HKCU:\Environment')){[void](New-Item -Path 'HKCU:\Environment')}
    $key=Get-Item -LiteralPath 'HKCU:\Environment'
    $kind=if($key.GetValueNames() -contains 'Path'){$key.GetValueKind('Path').ToString()}else{'ExpandString'}
    [void](New-ItemProperty -LiteralPath 'HKCU:\Environment' -Name Path -Value $value -PropertyType $kind -Force)
  }
}
function Add-WingPath {
  $old=Get-UserPath
  if(($old -split ';') -contains $Root){return}
  $next=if($old){$old+';'+$Root}else{$Root}
  Write-WingText $PathReceipt (@{root=$Root;original=$old;installed=$next}|ConvertTo-Json -Compress)
  Set-UserPath $next
}
function Remove-WingPath {
  if(!(Test-Path -LiteralPath $PathReceipt)){return}
  $record=[IO.File]::ReadAllText($PathReceipt)|ConvertFrom-Json
  if($record.root -ne $Root){return}
  $value=Get-UserPath
  if($value -ceq $record.installed){$next=$record.original}
  elseif(($value -split ';') -contains $Root){$next=(($value -split ';')|Where-Object {$_ -ne $Root}) -join ';'}
  else{$next=$value}
  if($value -cne $next){Set-UserPath $next}
  [IO.File]::Delete($PathReceipt)
}
function Assert-AppsClosed {
  $open=@(Get-Inventory|Where-Object Name -NotIn 'smooth','leopardwm','leopardwm-watchdog','lwm','leopardwm-cli','pwsh')
  if($open.Count){throw ('Save your work and close Wing apps before removal: '+(($open.Name|Select-Object -Unique) -join ', '))}
}
function Convert-WingSelection([string]$bits,[string]$layout){
  if($layout -notin 'single','side','stacked' -or $bits.Length -ne $Features.Count -or $bits -cnotmatch '^[01]+$'){throw 'Invalid feature selection'}
  $c=@{layout=$layout}
  for($i=0;$i -lt $Features.Count;$i++){$c[$Features[$i].key]=[string]$bits[$i]}
  foreach($f in $Features){
    if(($f.needs -and $c[$f.needs] -ne '1') -or ($f.stacked -and $layout -ne 'stacked')){$c[$f.key]='0'}
  }
  return $c
}
function Apply-Choices($c) {
  Assert-RegistrationFree $c
  Confirm-DefaultSwitch $c
  $previous=Read-Options
  $saved=if(Test-Path -LiteralPath $SettingsFile){[IO.File]::ReadAllText($SettingsFile)}
  if($c.associations -eq '1'){Save-Choices}
  if(Test-Path -LiteralPath $OriginalFile){Stop-Session $false $true}
  $pathBefore=Test-Path -LiteralPath $PathReceipt
  try{
    Write-Options $c
    Add-WingPath
    Start-Session $c
    Unregister-Apps $c
    if($c.associations -eq '1'){
      Register-Apps $c
      if($previous.associations -ne '1' -or @('note','photo','media').Where({$c[$_] -eq '1' -and $previous[$_] -ne '1'}).Count){
        Start-Process 'ms-settings:defaultapps'
      }
    }
  }catch{
    $cause=$_
    if(Test-Path -LiteralPath $OriginalFile){Stop-Session $false $true}
    Unregister-Apps $previous
    if($saved){
      Write-WingText $SettingsFile $saved
      if($previous.associations -eq '1'){Register-Apps $previous}
    }elseif(Test-Path -LiteralPath $SettingsFile){[IO.File]::Delete($SettingsFile)}
    if(!$pathBefore){Remove-WingPath}
    if(!$saved -and (Test-Path -LiteralPath $TypeReceipt)){[IO.File]::Delete($TypeReceipt)}
    throw $cause
  }
}
