# One Wing task at a time, and a reason for every setup that stops. The names here belong to the test.
$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
$null=. "$project\installer\wing.ps1" features
$KO=$false
$script:tests=0
$script:steps=@()
$box=Join-Path $project ('out\turn-'+[guid]::NewGuid().ToString('N'))
$name='Local\AchmageWingTest.'+[guid]::NewGuid().ToString('N')
function Assert-Turn($ok,$label){if(!$ok){throw "FAILED $label"};$script:tests++;Write-Output "ok $label"}
function Write-WingStep($text){$script:steps+=Local-Label $text}
# Another task of Wing. A turn belongs to the thread that took it, so this one has its own.
function Start-Other([int]$ms){
  $script:closed=[Threading.ManualResetEvent]::new($false)
  $held=[Threading.ManualResetEvent]::new($false)
  $script:other=[PowerShell]::Create()
  [void]$script:other.AddScript({
    param($name,$ms,$held,$closed)
    $turn=[Threading.Mutex]::new($false,$name)
    [void]$turn.WaitOne();[void]$held.Set()
    [void]$closed.WaitOne($ms)
    $turn.ReleaseMutex();$turn.Dispose()
  }).AddArgument($name).AddArgument($ms).AddArgument($held).AddArgument($script:closed)
  $script:work=$script:other.BeginInvoke()
  if(!$held.WaitOne(20000)){throw 'The other task did not start'}
}
function Stop-Other {[void]$script:closed.Set();[void]$script:other.EndInvoke($script:work);$script:other.Dispose()}
function Get-Turn([string]$action,[double]$seconds,[double]$patience){
  $script:steps=@()
  $Action=$action
  $turn=[Threading.Mutex]::new($false,$name)
  $clock=[Diagnostics.Stopwatch]::StartNew()
  $mine=Enter-WingTurn $turn $seconds $patience
  $script:took=$clock.Elapsed.TotalSeconds
  if($mine){$turn.ReleaseMutex()}
  $turn.Dispose()
  $mine
}
$script:running=$false
$script:asked=@()
function Own-Process($path){$script:running -and $path -ceq $Desktop}
# LeopardWM of an earlier version. Its start ends when it does.
function Invoke-FakeLwm($verb){$script:asked+=$verb;$script:running=$false;[void]$script:closed.Set()}
$Lwm='Invoke-FakeLwm'
Assert-Turn ((Get-Turn 'stage' 5 5) -and $script:took -lt 1 -and !$script:steps.Count) 'a free turn needs no wait and no message'
Start-Other 1500
Assert-Turn ((Get-Turn 'install' 20 20) -and $script:took -gt 0.5) 'setup waits for the start that runs after signing in'
Assert-Turn ($script:steps.Count -eq 1) ('it says so once: '+($script:steps -join ' / '))
Stop-Other
Start-Other 60000
Assert-Turn (!(Get-Turn 'stage' 1 9) -and $script:took -lt 5) 'a task that does not end is not waited for without end'
Assert-Turn (!(Get-Turn 'heal' 0 0) -and $script:took -lt 1) 'the automatic repair does not wait at all'
$script:running=$true
Assert-Turn (!(Get-Turn 'start' 1.5 0.5) -and !$script:asked.Count) 'only a step that closes the window manager anyway asks it to end'
Assert-Turn ((Get-Turn 'stage' 30 0.5) -and ($script:asked -join ',') -ceq 'stop') 'the start of 1.5.0, which waits for its window manager, lets the next version in'
Stop-Other
# The real script in a process of its own. It stops before it reads or changes anything of Windows.
$local=$env:LOCALAPPDATA
$shell=[Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$reason=Join-Path $box 'Achmage\Wing\setup-error.txt'
function Get-Reason([string]$action,[string]$hash){
  if([IO.File]::Exists($reason)){[IO.File]::Delete($reason)}
  Write-WingText "$box\package\inventory.json" (@{'wing.ps1'=$hash}|ConvertTo-Json)
  # With Stop, the first line of an error would end the script that is under test.
  $ErrorActionPreference='Continue'
  try{
    $env:LOCALAPPDATA=$box
    & $shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$box\package\wing.ps1" $action 2>$null | Out-Null
  }finally{$env:LOCALAPPDATA=$local}
  if($LASTEXITCODE -ne 1){throw "exit code $LASTEXITCODE"}
  if([IO.File]::Exists($reason)){[IO.File]::ReadAllText($reason,[Text.Encoding]::Unicode)}
}
[void][IO.Directory]::CreateDirectory("$box\package")
[IO.File]::Copy("$project\installer\wing.ps1","$box\package\wing.ps1")
$damaged=Get-Reason 'install' '00'
Assert-Turn ($damaged -match 'wing\.ps1' -and $damaged -match 'Download|내려받') "a damaged file is named: $damaged"
Assert-Turn ([IO.File]::ReadAllText("$box\Achmage\Wing\setup.log") -match 'wing\.ps1') 'and it is in the log'
$missing=Get-Reason 'install' (Get-WingSha256 "$box\package\wing.ps1")
Assert-Turn ($missing -match 'features\.json') "a missing file is named: $missing"
Assert-Turn ((Get-Reason 'stage' '00') -match '\S') 'a setup in the wrong place says so'
Assert-Turn (!(Get-Reason 'verify-package' '00')) 'checking a package leaves nothing behind'
Remove-Item -LiteralPath $box -Recurse -Force
Write-Output "Passed $script:tests checks of turns and reasons"
