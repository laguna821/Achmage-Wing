# Loads only the decisions of the folder handoff. No window, COM object or process is touched.
$ErrorActionPreference='Stop'
$script=Join-Path $PSScriptRoot '..\installer\handoff.ps1'
. ([ScriptBlock]::Create([IO.File]::ReadAllText($script))) -Handle 0 -Owner 0 -Load
function Assert-Case([bool]$ok,[string]$name){if(!$ok){throw $name};"ok $name"}
$thisPc='::{20D04FE0-3AEA-1069-A2D8-08002B30309D}'
$quick='::{679F85CB-0220-4080-B29B-5540CC05AAB6}'
$homePage='::{F874310E-B6B7-47DC-BC84-B9E6B38F5903}'
$bin='::{645FF040-5081-101B-9F08-00AA002F954E}'

# Explorer opens on Quick access (Windows 10) or Home (Windows 11), which have no path.
Assert-Case ((Get-WingPlace $quick) -ceq 'shell:HomeFolder') 'Quick access is Home'
Assert-Case ((Get-WingPlace $homePage) -ceq 'shell:HomeFolder') 'Windows 11 Home is Home'
Assert-Case ((Get-WingPlace $thisPc) -ceq 'shell:MyComputerFolder') 'This PC'
Assert-Case ((Get-WingPlace $thisPc.ToLowerInvariant()) -ceq 'shell:MyComputerFolder') 'names compare without case'
Assert-Case ((Get-WingPlace $bin) -ceq 'shell:RecycleBinFolder') 'Recycle Bin'
Assert-Case ((Get-WingPlace $env:SystemRoot) -ieq $env:SystemRoot) 'existing folder kept'
# RustyFiles has no page for these. They stay in Explorer.
foreach($name in '::{26EE0668-A00A-44D7-9371-BEB064C98683}','::{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}',
  "$thisPc\\\?\usb#vid_04e8",'\\server\share','C:\no such folder','',$null){
  Assert-Case ($null -eq (Get-WingPlace $name)) "left alone: $name"
}

function Reply([string]$text){,@($text -split "`n")}
$folder=[pscustomobject]@{dir='C:\Data';target='C:\Data'}
$file=[pscustomobject]@{dir='C:\Data';target='C:\Data\a.txt'}
Assert-Case (Test-WingArrived $folder (Reply "ready`nc:\data")) 'folder arrived'
Assert-Case (!(Test-WingArrived $folder (Reply "ready`nC:\Other"))) 'other folder is not an answer'
Assert-Case (!(Test-WingArrived $folder (Reply 'ready'))) 'no answer yet'
Assert-Case (Test-WingArrived $file (Reply "ready`nC:\Data`nC:\Data\a.txt")) 'file selected'
Assert-Case (!(Test-WingArrived $file (Reply "ready`nC:\Data"))) 'file not selected yet'
# Reusing a window does not prove it shows the requested place.
foreach($place in 'shell:HomeFolder','shell:MyComputerFolder'){
  $request=[pscustomobject]@{dir=$place;target=$place}
  Assert-Case (Test-WingArrived $request (Reply "ready`n$place")) "$place arrived"
  Assert-Case (!(Test-WingArrived $request (Reply "ready`nC:\Data"))) "$place must not close for a different folder"
  Assert-Case (!(Test-WingArrived $request (Reply 'ready'))) "$place without an answer"
}
$request=[pscustomobject]@{dir='shell:RecycleBinFolder';target='shell:RecycleBinFolder'}
Assert-Case (Test-WingArrived $request (Reply "ready`nshell:RecycleBinFolder")) 'Recycle Bin arrived'
Assert-Case (!(Test-WingArrived $request (Reply "ready`nC:\Data"))) 'Recycle Bin needs its own page'
Assert-Case (!(Test-WingArrived $folder (Reply "building`nC:\Data"))) 'an unconfirmed reply cannot close Explorer'
& {
  $dir=$env:SystemRoot
  $doc=[pscustomobject]@{Folder=@{Self=@{Path=$dir}}}
  $doc | Add-Member ScriptMethod SelectedItems { @{Count=0} }
  $win=[pscustomobject]@{Busy=$false;Document=$doc;Closed=$false}
  $win | Add-Member ScriptMethod Quit {$this.Closed=$true}
  $before=[pscustomobject]@{dir=$dir;target=$dir;win=$win}
  function Test-WingWindowPair($expectedWindow){$safe -and $expectedWindow -eq $front}
  foreach($safe in $false,$true){
    foreach($front in 22,33){
      $win.Closed=$false
      Complete-WingHandoff $before 22
      Assert-Case ($win.Closed -eq ($safe -and $front -eq 22)) 'recheck tabs and foreground after the reply'
    }
  }
  $front=22;$win.Busy=$true;$win.Closed=$false
  Complete-WingHandoff $before 22
  Assert-Case (!$win.Closed) 'leave a navigating Explorer open'
}
'Passed folder handoff decisions'
