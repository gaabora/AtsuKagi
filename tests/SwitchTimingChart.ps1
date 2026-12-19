# Draw where the time of each desktop switch from the overview goes. Reads one Haribol log and writes one HTML page. It changes nothing else.
# Use: powershell -File tests\SwitchTimingChart.ps1 [-Log <path>] [-Out <path>]. Without -Log it takes the newest log.
param([string]$Log, [string]$Out)
$root = Split-Path $PSScriptRoot -Parent
if (!$Log) { $Log = (Get-ChildItem (Join-Path $root 'logs') -Filter 'synthetic-workspaces-*.jsonl' | Sort-Object LastWriteTime | Select-Object -Last 1).FullName }
if (!$Out) { $Out = Join-Path $root 'tmp\switch-timing.html' }
# Logs from before the worker reported its times: the cover stayed 120 ms after the windows were in place.
$oldSettleMs = 120
$names = Get-Content (Join-Path $PSScriptRoot 'SwitchTimingChart.names.json') -Raw -Encoding UTF8 | ConvertFrom-Json

$rows = @(Get-Content $Log -Encoding UTF8 | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json })
$switches = @()
for ($i = 0; $i -lt $rows.Count; $i++) {
  if ($rows[$i].stage -ne 'command.start') { continue }
  $request = $rows[$i].details.requestId
  $endIndex = -1
  for ($j = $i + 1; $j -lt $rows.Count; $j++) { if ($rows[$j].stage -eq 'command.end' -and $rows[$j].details.requestId -eq $request) { $endIndex = $j; break } }
  if ($endIndex -lt 0) { continue }
  $zero = $rows[$i].timeMs
  $steps = New-Object System.Collections.ArrayList
  $presented = 0
  $lastEnd = 0
  function Add-Step($key, $from, $to, $phase) { if ($to -gt $from) { [void]$steps.Add([pscustomobject]@{ key = $key; from = [int]$from; to = [int]$to; phase = $phase }) } }
  $worker = $rows[$i..([Math]::Min($rows.Count - 1, $endIndex + 12))] | Where-Object { $_.stage -eq 'overview.worker' } | Select-Object -First 1
  $verifyEnd = 0
  foreach ($row in $rows[$i..$endIndex]) {
    $at = $row.timeMs - $zero
    $from = $at - [Math]::Max(0, $row.elapsedMs)
    $phase = if ($presented) { 'back' } else { 'wait' }
    switch ($row.stage) {
      'refresh.cached' { Add-Step 'refresh' $from $at $phase }
      'refresh.prepared' { Add-Step 'refresh' $from $at $phase }
      'refresh.end' { Add-Step 'fullscan' $from $at $phase }
      'plan.prepare' { Add-Step 'plan' $from $at $phase }
      'apply.end' {
        if ($row.details.result -match 'write=(\d+) stack-focus=(\d+) settle=(\d+)') {
          $write = [int]$Matches[1]; $focus = [int]$Matches[2]; $settle = [int]$Matches[3]
          Add-Step 'write' $from ($from + $write) $phase
          Add-Step 'focus' ($from + $write) ($from + $write + $focus) $phase
          Add-Step 'frames' ($from + $write + $focus) ($from + $write + $focus + $settle) $phase
        }
      }
      'overview.transition.hold' {
        $presented = $at
        if (!$worker) { Add-Step 'settle' $at ($at + $oldSettleMs) 'wait' }
      }
      'verify.end' { Add-Step 'verify' $from $at $phase; $verifyEnd = $at }
      'read-back.end' { Add-Step 'events' $verifyEnd $from $phase; Add-Step 'readback' $from $at $phase }
      'overview.input-config' { Add-Step 'input' $from $at $phase }
      'overview.snapshot' { Add-Step 'snapshot' $from $at $phase }
    }
  }
  if (!$presented) { continue }
  $shown = $presented + $oldSettleMs
  if ($worker -and $worker.details.result -match 'cover=(\d+)-(\d+) settle=(\d+)-(\d+) reveal=(\d+)') {
    $v = $Matches; $numbers = 1..5 | ForEach-Object { [long]$v[$_] - $zero }
    Add-Step 'cover' ([Math]::Max(0, $numbers[0])) $numbers[1] 'wait'
    Add-Step 'settle' $numbers[2] $numbers[3] 'wait'
    Add-Step 'reveal' $numbers[3] $numbers[4] 'wait'
    $shown = $numbers[4]
  }
  $switches += [pscustomobject]@{
    time = ([DateTime]$rows[$i].utc).ToLocalTime().ToString('HH:mm:ss'); from = "$($rows[$i].details.sourceSlot)"; to = "$($rows[$i].details.destinationSlot)"
    shown = [int]$shown; total = [int][Math]::Max($shown, $rows[$endIndex].timeMs - $zero); steps = @($steps | Sort-Object from, to)
  }
}
if (!$switches.Count) { "No switches from the overview in $Log"; exit 1 }
$data = ConvertTo-Json @{ names = $names; switches = @($switches) } -Depth 6 -Compress
$page = Get-Content (Join-Path $PSScriptRoot 'SwitchTimingChart.template.html') -Raw -Encoding UTF8
$page = $page.Replace('/*DATA*/null', $data.Replace('</', '<\/'))
$null = New-Item -ItemType Directory -Force (Split-Path $Out -Parent)
[IO.File]::WriteAllText($Out, $page, (New-Object Text.UTF8Encoding $false))
$sorted = @($switches | Sort-Object shown)
"$($switches.Count) switches, shown after: median $($sorted[[Math]::Floor($sorted.Count / 2)].shown) ms, min $($sorted[0].shown), max $($sorted[-1].shown)"
$switches | ForEach-Object { $_.steps } | Group-Object key | ForEach-Object {
  $lengths = @($_.Group | ForEach-Object { $_.to - $_.from } | Sort-Object)
  "$($_.Name) n=$($lengths.Count) median=$($lengths[[Math]::Floor($lengths.Count / 2)]) max=$($lengths[-1])"
}
"Saved $Out"
