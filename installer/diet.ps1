[CmdletBinding()]
param(
  [ValidateSet('scan','report','apply','restore','panel')][string]$Action='panel',
  [string]$Selection='',
  [string]$Review='',
  [switch]$Json
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
try{[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)}catch{}
. (Join-Path $PSScriptRoot 'diet-engine.ps1')
try{
  if($Action -eq 'panel'){
    . (Join-Path $PSScriptRoot 'diet-panel.ps1')
    Show-DietPanel
    return
  }
  if($Action -in 'scan','report' -and ($Selection -or $Review)){throw '조회 명령에는 검토 ID와 선택 목록을 지정하지 마세요.'}
  $result=Invoke-DietAction $Action $Selection $Review
  if($Json){$result|ConvertTo-Json -Depth 10 -Compress;return}
  if($Action -in 'scan','report'){
    "Wing 시스템 다이어트    $($result.createdUtc)    최근 $($result.windowDays)일"
    ($result.inventory.PSObject.Properties|ForEach-Object {"$($_.Name) $(@($_.Value).Count)"}) -join '   '
    foreach($row in $result.items){"[$($row.status)] $($row.id)  $($row.label)  $($row.impact)"}
    if($result.issues.Count){'확인 제한  '+($result.issues -join ', ')}
    '등록이나 실행 흔적은 실사용을 보장하지 않습니다. RAM은 해당 그룹의 점유량이며 예상 절감량과 다릅니다.'
    'Review  '+$result.review
    'aw diet apply --selection <id,id> --review <review>'
  }else{$result|ConvertTo-Json -Depth 5}
}catch{
  if($Json){[pscustomobject]@{error=$_.Exception.Message}|ConvertTo-Json -Compress}
  else{[Console]::Error.WriteLine($_.Exception.Message)}
  exit 1
}
