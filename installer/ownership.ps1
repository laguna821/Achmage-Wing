# The Windows account chooses default apps. Only registrations owned by this install are reversible here.
$PathReceipt=Join-Path $HomeDir 'path-owner.json'
# New-Item goes through every neighbour of a missing key, and fails when another program deletes one
# of them at that moment.
function New-WingKey([string]$path){[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($path.Substring(6)).Dispose()}
function Get-UserPath {
  $key=Get-Item -LiteralPath 'HKCU:\Environment' -ErrorAction SilentlyContinue
  if($key){return $key.GetValue('Path',$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)}
}
function Set-UserPath($value){
  if($null -eq $value){
    Remove-ItemProperty -LiteralPath 'HKCU:\Environment' -Name Path -ErrorAction Stop
  }else{
    New-WingKey 'HKCU:\Environment'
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
  if((Test-Path -LiteralPath "$Root\wing-keeper.exe") -and (Own-Process "$Root\files\rustyfiles.exe")){
    # The RustyFiles UI thread checks for windows and running file operations.
    # A visible or busy instance always blocks replacement.
    $null=& $Aw search '::wing-retire-idle'
    for($i=0;$i -lt 24 -and (Own-Process "$Root\files\rustyfiles.exe");$i++){Start-Sleep -Milliseconds 125}
  }
  $open=@(Get-Inventory|Where-Object Name -NotIn 'wing-session','smooth','leopardwm','leopardwm-watchdog','lwm','leopardwm-cli','pwsh')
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
function Apply-Choices($c,[switch]$AutoDefaults) {
  $install=$Action -in 'configure','upgrade'
  if(!$install){Assert-RegistrationFree $c}
  Confirm-DefaultSwitch $c
  $previous=Read-Options
  $saved=if(Test-Path -LiteralPath $SettingsFile){[IO.File]::ReadAllText($SettingsFile)}
  if(!$install -and $c.associations -eq '1'){Save-Choices}
  # Keep the original receipt across an in-place settings change. Starting
  # the standalone downloaded Smooth here can trigger a Windows warning.
  $restart=(Test-Path -LiteralPath $OriginalFile) -and $previous.bar -eq '1' -and $c.bar -eq '1'
  if($Action -ne 'upgrade' -and (Test-Path -LiteralPath $OriginalFile)){Stop-Session $false (!$restart)}
  $pathBefore=Test-Path -LiteralPath $PathReceipt
  try{
    Write-Options $c
    if(!$install){Add-WingPath}
    Start-Session $c
    if($Action -in 'configure','upgrade'){
      Invoke-WingPart $script:SessionResult path {Add-WingPath}
      Invoke-WingPart $script:SessionResult apps {
        Assert-RegistrationFree $c
        if($c.associations -eq '1'){Save-Choices}
        Unregister-Apps $c
        if($c.associations -eq '1'){Register-Apps $c}
      }
      Save-WingReport $script:SessionResult
      $pending=Join-Path $HomeDir 'defaults-once'
      if($AutoDefaults -and $c.associations -eq '1'){Write-WingText $pending (Get-Scope)}
      else{[IO.File]::Delete($pending)}
    }else{
      Unregister-Apps $c
      if($c.associations -eq '1'){Register-Apps $c}
    }
  }catch{
    $cause=$_
    if(Test-Path -LiteralPath $OriginalFile){Stop-Session $false $true}
    Unregister-Apps $previous
    if($cause.Exception -is [OperationCanceledException]){$restart=$false}
    if($saved){
      Write-WingText $SettingsFile $saved
      if($previous.associations -eq '1'){Register-Apps $previous}
      if($restart){Start-Session $previous}
    }elseif(Test-Path -LiteralPath $SettingsFile){[IO.File]::Delete($SettingsFile)}
    if(!$pathBefore){Remove-WingPath}
    if(!$saved -and (Test-Path -LiteralPath $TypeReceipt)){[IO.File]::Delete($TypeReceipt)}
    throw $cause
  }
  if($Action -in 'configure','upgrade'){return}
  # A declined or unavailable Settings page must not undo a successful install.
  if($c.associations -eq '1' -and ($Action -eq 'configure' -or $previous.associations -ne '1' -or
      @('note','photo','media').Where({$c[$_] -eq '1' -and $previous[$_] -ne '1'}).Count)){
    try{Show-WingDefaultReview $c -FirstRun -AutoDefaults:$AutoDefaults}
    catch{
      Add-Type -AssemblyName System.Windows.Forms
      [void][Windows.Forms.MessageBox]::Show((Local-Label 'Wing is installed. Run aw defaults to review file types.|Wing이 설치됐습니다. aw defaults로 기본 앱을 다시 확인하세요.'),'Achmage Wing')
    }
  }
}
