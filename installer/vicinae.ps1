. (Join-Path $PSScriptRoot 'json.ps1')
# Optional, per-user Vicinae integration. Only suppress built-ins for which
# there is an owned, working replacement. Voice and ordinary search differ.
function Get-WingRoutes {
  @(
    @{key='files';cmd='files';app='Wing Files';name='파일 탐색기 · RustyFiles';alias='explorer';ico='files\rustyfiles.exe';ids=@('win32:aumid:microsoft.windows.explorer');voice=@('탐색기','파일탐색기','윈도우탐색기','fileexplorer','explorer','아틀라스')}
    @{key='name_index';cmd='lookup';app='Wing Search';name='파일 검색 · Wing Search';alias='files';ico='files\rustyfiles.exe';ids=@();voice=@('파일검색','파일 검색')}
    @{key='note';cmd='note';app='Wing Notepad';name='메모장 · Wing Notepad';alias='notepad';ico='apps\wintools.exe';ids=@('uwp:microsoft.windowsnotepad_8wekyb3d8bbwe!app',('win32:'+$env:SystemRoot.ToLowerInvariant()+'\system32\notepad.exe'),('win32:'+$env:SystemRoot.ToLowerInvariant()+'\notepad.exe'));voice=@('메모장','notepad')}
    @{key='calc';cmd='calc';app='Wing Calculator';name='계산기 · Wing Calculator';alias='calc';ico='apps\wintools.exe';ids=@('uwp:microsoft.windowscalculator_8wekyb3d8bbwe!app');voice=@('계산기','calculator','calc')}
    @{key='photo';cmd='photo';app='Wing PhotoView';name='사진 · Wing PhotoView';alias='photos';ico='apps\photoview.exe';ids=@('uwp:microsoft.windows.photos_8wekyb3d8bbwe!app');voice=@('사진','사진뷰어','photos')}
    @{key='media';cmd='media';app='Wing Media Player';name='미디어 플레이어 · Wing Media Player';alias='wmplayer';ico='apps\wintools.exe';ids=@('uwp:microsoft.zunemusic_8wekyb3d8bbwe!microsoft.zunemusic','uwp:microsoft.zunevideo_8wekyb3d8bbwe!microsoft.zunevideo','win32:aumid:microsoft.windows.mediaplayer32');voice=@('미디어플레이어','mediaplayer','영화및tv','wmplayer')}
    @{key='shot';cmd='shot';app='Wing Capture';name='캡처 도구 · Wing Capture';alias='snippingtool';ico='capture\wing-capture.exe';ids=@('uwp:microsoft.screensketch_8wekyb3d8bbwe!app',('win32:'+$env:SystemRoot.ToLowerInvariant()+'\system32\snippingtool.exe'));voice=@('캡처','캡처도구','스크린샷','snippingtool')}
    @{key='argus';cmd='monitor';app='Wing Argus';name='작업 관리자 · Argus';alias='taskmgr';ico='apps\Argus.exe';ids=@(('win32:'+$env:SystemRoot.ToLowerInvariant()+'\system32\taskmgr.exe /7'));voice=@('작업관리자','작업관리','taskmanager','taskmgr')}
  )
}
function Get-VicinaeFiles {
  $programs=[Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)
  $v=Join-Path $env:LOCALAPPDATA 'Programs\Vicinae'
  @{
    links=(Join-Path $programs 'Achmage Wing')
    explorer=(Join-Path $programs 'File Explorer.lnk')
    config=(Join-Path $env:LOCALAPPDATA 'vicinae\config\settings.json')
    voice=(Join-Path $v 'Achmage\apps.json')
    installed=(Test-Path -LiteralPath "$v\bin\vicinae-server.exe" -PathType Leaf)
    receipt=(Join-Path $HomeDir 'vicinae-owner.json')
  }
}
function Get-WingEntry($route){Join-Path $Root ('launchers\'+$route.app+'.exe')}
# WScript.Shell can convert a link filename through the active ANSI code page.
# Use the wide Shell interface for the link metadata and IPersistFile for its path.
function Initialize-WingShortcuts {
  if('AchmageWing.Shortcut' -as [type]){return}
  Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
namespace AchmageWing {
  [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
  internal class ShellLink {}
  [ComImport, Guid("000214F9-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  internal interface IShellLinkW {
    void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder value, int size, IntPtr findData, uint flags);
    void GetIDList(out IntPtr idList);
    void SetIDList(IntPtr idList);
    void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder value, int size);
    void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string value);
    void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder value, int size);
    void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string value);
    void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder value, int size);
    void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string value);
    void GetHotkey(out ushort key);
    void SetHotkey(ushort key);
    void GetShowCmd(out int value);
    void SetShowCmd(int value);
    void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int size, out int index);
    void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string path, int index);
    void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string path, uint reserved);
    void Resolve(IntPtr window, uint flags);
    void SetPath([MarshalAs(UnmanagedType.LPWStr)] string path);
  }
  public sealed class Shortcut {
    public string TargetPath, Arguments, Description, WorkingDirectory, IconPath;
    public static Shortcut Read(string path) {
      var link = (IShellLinkW)new ShellLink();
      try {
        ((IPersistFile)link).Load(path, 0);
        var result = new Shortcut();
        var buf = new StringBuilder(32768);
        link.GetPath(buf, buf.Capacity, IntPtr.Zero, 4);
        result.TargetPath = buf.ToString();
        link.GetArguments(buf.Clear(), buf.Capacity);
        result.Arguments = buf.ToString();
        link.GetDescription(buf.Clear(), buf.Capacity);
        result.Description = buf.ToString();
        link.GetWorkingDirectory(buf.Clear(), buf.Capacity);
        result.WorkingDirectory = buf.ToString();
        int index;link.GetIconLocation(buf.Clear(), buf.Capacity, out index);
        result.IconPath = buf.ToString();
        return result;
      } finally { Marshal.FinalReleaseComObject(link); }
    }
    public static void Write(string path, string exe, string root, string icon) {
      var link = (IShellLinkW)new ShellLink();
      try {
        link.SetPath(exe);
        link.SetDescription("Achmage Wing");
        link.SetWorkingDirectory(root);
        link.SetIconLocation(icon, 0);
        ((IPersistFile)link).Save(path, true);
      } finally { Marshal.FinalReleaseComObject(link); }
    }
  }
}
'@
}
function Test-WingLink($path,$route){
  if(!(Test-Path -LiteralPath $path -PathType Leaf)){return $false}
  if([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint){return $false}
  Initialize-WingShortcuts
  try{$l=[AchmageWing.Shortcut]::Read($path)}catch{return $false}
  return ($l.Description -ceq 'Achmage Wing' -and (
    ($l.TargetPath -eq (Get-WingEntry $route) -and !$l.Arguments) -or
    ($l.TargetPath -eq $Bar -and $l.Arguments -ceq ('--wing '+$route.cmd))))
}
function New-WingLink($path,$route){
  $exe=Get-WingEntry $route
  if(!(Test-Path -LiteralPath $exe -PathType Leaf)){return $false}
  Initialize-WingShortcuts
  $replace=Test-Path -LiteralPath $path
  if($replace){
    if(!(Test-WingLink $path $route)){return $false}
    if([AchmageWing.Shortcut]::Read($path).TargetPath -eq $exe){return $true}
  }
  $folder=[IO.Path]::GetDirectoryName($path)
  [void][IO.Directory]::CreateDirectory($folder)
  $tmp=Join-Path $folder ('Wing-'+[guid]::NewGuid().ToString('N')+'.lnk')
  try{
    [AchmageWing.Shortcut]::Write($tmp,$exe,$Root,(Join-Path $Root $route.ico))
    if(!(Test-WingLink $tmp $route)){return $false}
    if($replace -and !(Test-WingLink $path $route)){return $false}
    if($replace){[IO.File]::Replace($tmp,$path,[NullString]::Value)}else{[IO.File]::Move($tmp,$path)}
  }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
  Test-WingLink $path $route
}
# Keep the original JSONC, including comments outside the applications list.
# The receipt records only owned entries. No launcher history or database is read.
function Get-WingVicinaeConfig([string]$text) {
  if($PSVersionTable.PSVersion.Major -eq 5){
    Initialize-WingJson
    $raw=[Wing.Json]::Section($text)
    return [pscustomobject]@{Raw=$raw;Members=($raw|ConvertFrom-WingJson)}
  }
  $o=[Text.Json.JsonDocumentOptions]::new()
  $o.CommentHandling=[Text.Json.JsonCommentHandling]::Skip
  $o.AllowTrailingCommas=$true
  $doc=[Text.Json.JsonDocument]::Parse($text,$o)
  try{
    $section=$doc.RootElement
    foreach($key in 'providers','applications','entrypoints'){
      $next=[Text.Json.JsonElement]::new()
      if(!$section.TryGetProperty($key,[ref]$next)){break}
      if($next.ValueKind -ne 'Object'){throw "Unexpected Vicinae $key"}
      $section=$next
    }
    $raw=$section.GetRawText()
    [pscustomobject]@{Raw=$raw;Members=($raw|ConvertFrom-WingJson)}
  }finally{$doc.Dispose()}
}
function Set-WingVicinaeConfig([string]$text,$changes,$record){
  $doc=Get-WingVicinaeConfig $text
  $all=$text|ConvertFrom-WingJson
  $missing=@()
  foreach($item in 'providers','applications','entrypoints'){
    if(!$all.Contains($item)){$missing+=$item;$all=@{}}
    else{$all=$all[$item]}
  }
  $entries=if($missing.Count){[ordered]@{}}else{$doc.Members}
  Sync-WingValues $entries $changes $record.entries $true
  if(!$entries.Count -and $record["insert"]){
    $at=$text.IndexOf([string]$record["insert"],[StringComparison]::Ordinal)
    if($at -ge 0){return $text.Remove($at,$record["insert"].Length)}
  }
  if($missing.Count){
    if(!$entries.Count){return $text}
    $wrapped=$entries
    for($i=$missing.Count-1;$i -ge 0;$i--){$wrapped=@{($missing[$i])=$wrapped}}
    $json=ConvertTo-Json -InputObject $wrapped -Depth 50 -Compress
    $prefix=$json.Substring(1,$json.Length-2)
    if($doc.Members.Count){$prefix+=','}
    $replacement='{'+$prefix+$doc.Raw.Substring(1)
    $record["insert"]=$prefix
  }else{
    if($doc.Raw -match '(?m)^\s*(//|/\*)'){throw 'Vicinae entrypoints contain custom comments. Preserved.'}
    $replacement=ConvertTo-Json -InputObject $entries -Depth 50 -Compress
    if($record["insert"] -and $record["insert"].Contains($doc.Raw)){$record["insert"]=$record["insert"].Replace($doc.Raw,$replacement)}
  }
  $at=$text.IndexOf($doc.Raw,[StringComparison]::Ordinal)
  if($at -lt 0 -or $at -ne $text.LastIndexOf($doc.Raw,[StringComparison]::Ordinal)){throw 'Ambiguous Vicinae provider object'}
  $text.Remove($at,$doc.Raw.Length).Insert($at,$replacement)
}
function Sync-WingValues($items,$targets,$owned,[bool]$entry){
  foreach($id in @($owned.Keys)){
    $row=$owned[$id]
    $obj=if($entry){$items[$id]}else{$items}
    $k=if($entry){$row.field}else{$id}
    if(!$obj -or !$obj.Contains($k) -or $obj[$k] -cne $row.set){
      # The user changed this field after setup. Do not claim it again.
      $row.detached=$true
    }
    if($targets.Contains($id)){continue}
    if(!$row.detached){
      if($row.had){$obj[$k]=$row.old}else{$obj.Remove($k)}
      if($entry -and !$obj.Count -and !$row.existed){$items.Remove($id)}
    }
    $owned.Remove($id)
  }
  foreach($id in $targets.Keys){
    if($owned.Contains($id)){continue}
    $target=$targets[$id]
    $existed=$items.Contains($id)
    if($entry -and !$existed){$items[$id]=[ordered]@{}}
    $obj=if($entry){$items[$id]}else{$items}
    $k=if($entry){$target.field}else{$id}
    $had=$obj.Contains($k)
    if($had -and ($obj[$k] -ceq $target.value -or ($entry -and $k -eq 'alias') -or (!$entry -and $obj[$k] -ne $target.legacy))){continue}
    $owned[$id]=@{field=$k;had=$had;old=$obj[$k];set=$target.value;existed=$existed}
    $obj[$k]=$target.value
  }
}
function Write-WingConfigIfUnchanged($file,$before,$after){
  if($before -ceq $after){return}
  if([IO.File]::ReadAllText($file) -cne $before){throw 'Vicinae preferences changed during setup'}
  Write-WingText $file $after
}
# Preserve JSONC and user changes. Suppress only the duplicate file provider
# while Wing Search has a usable, owned shortcut.
function Set-WingFileProvider([string]$text,$record,[bool]$active){
  $obj=$text|ConvertFrom-WingJson
  $files=$obj.providers.files
  $pattern='"files"\s*:\s*\{'
  $hits=[regex]::Matches($text,$pattern)
  $marker='"enabled":false, '
  if($hits.Count -ne 1 -or !($files -is [Collections.IDictionary]) -or !$files.Count){return $text}
  $at=$hits[0].Index+$hits[0].Length
  if($record['filesSwitch']){
    if(!$text.Substring($at).StartsWith($marker,[StringComparison]::Ordinal)){return $text}
    if(!$active){
      $record.Remove('filesSwitch')
      return $text.Remove($at,$marker.Length)
    }
  }elseif($active -and !$files.Contains('enabled')){
    $candidate=$text.Insert($at,$marker)
    if(($candidate|ConvertFrom-WingJson).providers.files.enabled -eq $false){
      $record['filesSwitch']=$true
      return $candidate
    }
  }
  return $text
}
function Sync-WingVicinae($c){
  $p=Get-VicinaeFiles
  $active=$c.associations -eq '1'
  $known=Test-Path -LiteralPath $p.receipt -PathType Leaf
  if(!$active -and !$known){return}
  $routes=Get-WingRoutes
  $saved=Read-WingRecord $p.receipt -Map
  $record=if($saved){$saved}else{@{root=$Root;entries=@{};aliases=@{};links=@{}}}
  # A damaged record. Links that lead to Wing are still told apart below.
  if($known -and !$saved){foreach($route in $routes){$record.links[$route.cmd]=$true}}
  if($record.root -ne $Root){throw 'Vicinae integration belongs to another Wing installation'}
  $changes=[ordered]@{};$voiceTargets=[ordered]@{};$keep=@{}
  foreach($route in $routes){
    $path=Join-Path $p.links ($route.name+'.lnk')
    if(($route.cmd -eq 'lookup' -and $c.files -ne '1') -or !$active -or $c[$route.key] -ne '1' -or !(Test-Path -LiteralPath (Join-Path $Root $route.ico) -PathType Leaf)){continue}
    if(!(New-WingLink $path $route)){continue}
    $keep[$route.cmd]=$true
    $record.links[$route.cmd]=$true
    if(!$p.installed){continue}
    foreach($id in $route.ids){$changes[$id]=@{field='enabled';value=$false}}
    $newId='win32:'+(Get-WingEntry $route).ToLowerInvariant()
    $changes[$newId]=@{field='alias';value=$route.alias}
    foreach($alias in $route.voice){
      $legacy=if($route.key -eq 'files'){$p.explorer}else{$null}
      $voiceTargets[$alias]=@{value=$path;legacy=$legacy}
    }
  }
  $changesToWrite=@()
  foreach($part in 'config','voice'){
    $file=$p[$part]
    if(!(Test-Path -LiteralPath $file -PathType Leaf)){continue}
    if([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint){throw "Unexpected link for Vicinae $part"}
    $before=[IO.File]::ReadAllText($file)
    if($part -eq 'config'){
      $after=Set-WingVicinaeConfig $before $changes $record
      $after=Set-WingFileProvider $after $record ([bool]$keep.lookup)
    }else{
      $map=$before|ConvertFrom-WingJson
      $original=ConvertTo-Json -InputObject $map -Depth 10 -Compress
      Sync-WingValues $map $voiceTargets $record.aliases $false
      if((ConvertTo-Json -InputObject $map -Depth 10 -Compress) -ceq $original){continue}
      $after=ConvertTo-Json -InputObject $map -Depth 10
    }
    if($after -cne $before){
      $null=$after|ConvertFrom-WingJson
      $changesToWrite+=@{file=$file;before=$before;after=$after}
    }
  }
  if($active -and !$saved){Write-WingText $p.receipt (ConvertTo-Json -InputObject $record -Depth 30 -Compress)}
  $written=@()
  try{
    foreach($change in $changesToWrite){
      Write-WingConfigIfUnchanged $change.file $change.before $change.after
      $written+=$change
    }
    foreach($route in $routes){
      if(!$record.links[$route.cmd] -or $keep[$route.cmd]){continue}
      $path=Join-Path $p.links ($route.name+'.lnk')
      if(Test-WingLink $path $route){[IO.File]::Delete($path)}
      $record.links.Remove($route.cmd)
    }
    if($active){Write-WingText $p.receipt (ConvertTo-Json -InputObject $record -Depth 30 -Compress)}
    elseif([IO.File]::Exists($p.receipt)){[IO.File]::Delete($p.receipt)}
  }catch{
    foreach($change in $written){Write-WingConfigIfUnchanged $change.file $change.after $change.before}
    throw
  }
}
