# Phase 6 — one-factor-at-a-time HTF OB -> LTF CISD connection diagnostics.
# All runs are historical MT5 Strategy Tester simulations, never live/demo-chart orders.
$ErrorActionPreference = "Stop"

$repo = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$terminal = $env:MT5_TERMINAL_PATH
$data = $env:MT5_DATA_PATH
$install = $env:MT5_INSTALL_PATH
if (-not $terminal -or -not (Test-Path $terminal)) { throw "MT5_TERMINAL_PATH is missing or invalid." }
if (-not $data -or -not (Test-Path $data)) { throw "MT5_DATA_PATH is missing or invalid." }
if (-not $install -or -not (Test-Path $install)) { throw "MT5_INSTALL_PATH is missing or invalid." }

$demoLogin = $env:SMC_MT5_DEMO_LOGIN
$demoPassword = $env:SMC_MT5_DEMO_PASSWORD
$demoServer = $env:SMC_MT5_DEMO_SERVER
if (-not $demoLogin -or $demoLogin -notmatch "^\d+$" -or -not $demoPassword -or -not $demoServer) {
  throw "Missing dedicated DEMO account secrets. Configure SMC_MT5_DEMO_LOGIN, SMC_MT5_DEMO_PASSWORD and SMC_MT5_DEMO_SERVER. Live-account credentials must never be used."
}

$symbol = $env:SMC_GOLD_TEST_SYMBOL
if ([string]::IsNullOrWhiteSpace($symbol)) { $symbol = "XAUUSD" }
if ($symbol -notmatch "^[A-Za-z0-9._-]{3,32}$") { throw "Invalid tester symbol '$symbol'." }

$fromDate = "2023.10.01"
$toDate = "2026.12.15"
$fromParsed = [datetime]::ParseExact($fromDate, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
$toParsed = [datetime]::ParseExact($toDate, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
if ($fromParsed -ge $toParsed) { throw "Phase 6 comparison date range is invalid." }

$baselinePreset = Join-Path $repo "presets/Phase5/RR_Forward_Baseline_1R.set"
if (-not (Test-Path $baselinePreset)) { throw "Phase 5 baseline preset missing: $baselinePreset" }
$baseline = [ordered]@{}
foreach ($line in Get-Content -Path $baselinePreset) {
  if ($line -match '^\s*(Inp[A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') {
    if ($baseline.Contains($Matches[1])) { throw "Duplicate input $($Matches[1]) in baseline preset." }
    $baseline[$Matches[1]] = $Matches[2]
  }
}
$required = @(
  "InpTrendFilter", "InpTrendATRMult", "InpConnMitigationStops", "InpConnRetestMode",
  "InpConnMaxRetests", "InpTargetRR", "InpLots", "InpRiskPercentMode",
  "InpRequireDemoAccount", "InpCapitalGuards", "InpGuardDailyLoss", "InpGuardWeeklyLoss",
  "InpGuardMaxConsec", "InpGuardEquityStop", "InpGuardSpreadPctOfR",
  "InpConfidenceFile", "InpResultFile", "InpLogLevel"
)
foreach ($key in $required) {
  if (-not $baseline.Contains($key)) { throw "Baseline preset is missing required input $key." }
}
if ($baseline["InpTrendFilter"] -ne "true" -or
    $baseline["InpTrendATRMult"] -ne "2.5" -or
    $baseline["InpConnMitigationStops"] -ne "true" -or
    $baseline["InpConnRetestMode"] -ne "0" -or
    $baseline["InpTargetRR"] -ne "1.0" -or
    $baseline["InpLots"] -ne "0.01" -or
    $baseline["InpRiskPercentMode"] -ne "false" -or
    $baseline["InpRequireDemoAccount"] -ne "true") {
  throw "Phase 6 baseline no longer matches the approved Phase 5 1:1 demo configuration."
}

$sourceEx5 = Join-Path $repo "build/mt5/SMC_OrderBlock_EA.ex5"
if (-not (Test-Path $sourceEx5)) { throw "Compiled EA not found: $sourceEx5" }
$experts = Join-Path $data "MQL5/Experts"
New-Item -ItemType Directory -Force -Path $experts | Out-Null
Copy-Item $sourceEx5 (Join-Path $experts "SMC_OrderBlock_EA.ex5") -Force

$reports = Join-Path $repo "build/mt5/phase6-connection-diagnostics"
New-Item -ItemType Directory -Force -Path $reports | Out-Null
$configDir = Join-Path $data "config"
New-Item -ItemType Directory -Force -Path $configDir | Out-Null
$commonIni = Join-Path $configDir "common.ini"
$commonLines = @("[Common]", ("Login=" + $demoLogin), ("Server=" + $demoServer), ("Password=" + $demoPassword))
[System.IO.File]::WriteAllText($commonIni, ($commonLines -join [Environment]::NewLine), [System.Text.UTF8Encoding]::new($false))

$logRoots = @(
  (Join-Path $data "Tester"),
  (Join-Path $install "Tester"),
  (Join-Path $data "MQL5/Logs"),
  (Join-Path $env:APPDATA "MetaQuotes/Tester"),
  (Join-Path $env:APPDATA "MetaQuotes/Terminal")
) | Where-Object { $_ -and (Test-Path $_) }

function Get-TesterJournalText {
  param([datetime]$Started, [hashtable]$PriorLineCounts = @{})
  $files = @()
  foreach ($root in $logRoots) {
    $files += Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue |
      Where-Object { $_.LastWriteTime -ge $Started.AddMinutes(-3) }
  }
  $files = @($files | Sort-Object FullName -Unique)
  if ($files.Count -eq 0) { throw "No fresh MT5 tester journal was produced." }
  $agentFiles = @($files | Where-Object { $_.FullName -match '[\\/]Tester[\\/]Agent-[^\\/]+[\\/]logs[\\/]' })
  if ($agentFiles.Count -gt 0) { $files = $agentFiles }
  $parts = foreach ($file in $files) {
    $allLines = @(Get-Content $file.FullName)
    $skip = 0
    if ($PriorLineCounts.ContainsKey($file.FullName)) { $skip = [int]$PriorLineCounts[$file.FullName] }
    if ($skip -lt $allLines.Count) {
      "===== $($file.FullName) ====="
      $allLines | Select-Object -Skip $skip
    }
  }
  $result = $parts -join [Environment]::NewLine
  if ([string]::IsNullOrWhiteSpace($result)) { throw "MT5 tester produced no new journal lines." }
  return $result
}

function Get-TesterStats {
  param([string]$Journal, [string]$Label)
  $pattern = '\[TESTER_STATS\]\s+profit=([-+]?\d+(?:\.\d+)?)\s+trades=(\d+)\s+winrate=([-+]?\d+(?:\.\d+)?)\s+pf=([-+]?\d+(?:\.\d+)?)\s+rf=([-+]?\d+(?:\.\d+)?)\s+dd=([-+]?\d+(?:\.\d+)?)\s+ddpc=([-+]?\d+(?:\.\d+)?)'
  $matches = [regex]::Matches($Journal, $pattern)
  if ($matches.Count -lt 1) { throw "$Label did not produce a [TESTER_STATS] summary." }
  $m = $matches[$matches.Count - 1]
  $culture = [Globalization.CultureInfo]::InvariantCulture
  return [pscustomobject]@{
    NetProfit = [double]::Parse($m.Groups[1].Value, $culture)
    CompletedTrades = [int]::Parse($m.Groups[2].Value, $culture)
    WinRatePct = [double]::Parse($m.Groups[3].Value, $culture)
    ProfitFactor = [double]::Parse($m.Groups[4].Value, $culture)
    RecoveryFactor = [double]::Parse($m.Groups[5].Value, $culture)
    EquityDrawdown = [double]::Parse($m.Groups[6].Value, $culture)
    EquityDrawdownPct = [double]::Parse($m.Groups[7].Value, $culture)
  }
}

function Get-ConnectionStats {
  param([string]$Journal, [string]$Label)
  $pattern = 'rawCISD=(\d+)\s+trendAccepted=(\d+)\s+trendRejected=(\d+).*?retests=(\d+)\s+\(ignored\s+(\d+)\).*?invalidated beforeCISD/monitoring=(\d+)/(\d+)\s+expired=(\d+)'
  $matches = [regex]::Matches($Journal, $pattern)
  if ($matches.Count -lt 1) { throw "$Label did not produce the instrumented [SMC-CONN] final statistics." }
  $m = $matches[$matches.Count - 1]
  return [pscustomobject]@{
    ConfirmedCISDs = [int]::Parse($m.Groups[1].Value)
    TrendAcceptedCISDs = [int]::Parse($m.Groups[2].Value)
    TrendRejectedCISDs = [int]::Parse($m.Groups[3].Value)
    Retests = [int]::Parse($m.Groups[4].Value)
    IgnoredRetests = [int]::Parse($m.Groups[5].Value)
    InvalidatedBeforeCISD = [int]::Parse($m.Groups[6].Value)
    InvalidatedWhileMonitoring = [int]::Parse($m.Groups[7].Value)
    ExpiredSequences = [int]::Parse($m.Groups[8].Value)
  }
}

$variants = @(
  [pscustomobject]@{ Key = "baseline"; Label = "Baseline"; Override = @{} },
  [pscustomobject]@{ Key = "trend-off"; Label = "Trend filter OFF"; Override = @{ InpTrendFilter = "false" } },
  [pscustomobject]@{ Key = "mitigation-off"; Label = "Mitigation stops CISD OFF"; Override = @{ InpConnMitigationStops = "false" } },
  [pscustomobject]@{ Key = "multi-retest"; Label = "Multi retest"; Override = @{ InpConnRetestMode = "1" } }
)
$results = @()
foreach ($variant in $variants) {
  $values = [ordered]@{}
  foreach ($key in $baseline.Keys) { $values[$key] = $baseline[$key] }
  foreach ($key in $variant.Override.Keys) {
    if (-not $values.Contains($key)) { throw "$($variant.Label) attempted to override unknown input $key." }
    $values[$key] = $variant.Override[$key]
  }
  $values["InpLogLevel"] = "2" # diagnostics only: log individual trend/sequence rejection reasons
  $values["InpConfidenceFile"] = ("SMC_Confidence_Phase6_" + $variant.Key + ".csv")
  $values["InpResultFile"] = ("SMC_Results_Phase6_" + $variant.Key + ".csv")
  $values["InpConfigProfile"] = ("phase6-" + $variant.Key)

  $setPath = Join-Path $reports ($variant.Key + ".set")
  $setLines = foreach ($key in $values.Keys) { "$key=$($values[$key])" }
  [System.IO.File]::WriteAllLines($setPath, $setLines, [System.Text.UTF8Encoding]::new($false))

  $report = Join-Path $reports ("phase6-" + $variant.Key)
  $ini = Join-Path $reports ("phase6-" + $variant.Key + ".ini")
  $inputLines = foreach ($key in $values.Keys) { "$key=$($values[$key])" }
  $iniLines = @(
    "[Tester]",
    "Expert=SMC_OrderBlock_EA.ex5",
    ("Symbol=" + $symbol),
    "Period=H1",
    "Model=4",
    "ExecutionMode=0",
    "Optimization=0",
    ("FromDate=" + $fromDate),
    ("ToDate=" + $toDate),
    "ForwardMode=0",
    "Deposit=100000",
    "Currency=USD",
    "Leverage=100",
    "Visual=0",
    "UseLocal=1",
    "UseRemote=0",
    "UseCloud=0",
    ("Report=" + $report),
    "ReplaceReport=1",
    "ShutdownTerminal=1",
    "[TesterInputs]"
  ) + $inputLines
  Set-Content -Path $ini -Value $iniLines -Encoding ASCII

  Write-Host "Running Phase 6: $($variant.Label) ($symbol H1 OB -> M5 CISD, $fromDate-$toDate, fixed 0.01 lots, RR 1:1)."
  Write-Host "Only the designated connection gate changes; all other strategy and capital-protection inputs are copied from the Phase 5 baseline."
  Write-Host "Historical Strategy Tester simulation only. No live or demo-chart orders are placed."

  $priorLineCounts = @{}
  foreach ($root in $logRoots) {
    Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue | ForEach-Object {
      $priorLineCounts[$_.FullName] = (Get-Content $_.FullName).Count
    }
  }
  $started = Get-Date
  $process = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$ini") -PassThru
  if (-not $process.WaitForExit(1500000)) {
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    throw "Phase 6 $($variant.Key) Strategy Tester run exceeded 25 minutes and was stopped."
  }
  $process.Refresh()
  $journal = Get-TesterJournalText -Started $started -PriorLineCounts $priorLineCounts
  $journalPath = Join-Path $reports ("phase6-" + $variant.Key + ".log")
  $journal | Set-Content -Path $journalPath

  if ($process.ExitCode -ne 0) { throw "Phase 6 $($variant.Key) tester exited with code $($process.ExitCode)." }
  if ($journal -notmatch '(?i)Test passed in') { throw "Phase 6 $($variant.Key) did not log a completed Strategy Tester run." }

  $stats = Get-TesterStats -Journal $journal -Label $variant.Label
  $connection = Get-ConnectionStats -Journal $journal -Label $variant.Label
  $eligible = ([regex]::Matches($journal, '\[SMC-ENTRY-FILTER\]\s+ACCEPTED')).Count
  $filterRejected = ([regex]::Matches($journal, '\[SMC-ENTRY-FILTER\]\s+REJECTED')).Count
  $confirmedFills = ([regex]::Matches($journal, '\[SMC-TRADE\]\s+confirmed:')).Count

  $results += [pscustomobject]@{
    Variant = $variant.Key
    Configuration = $variant.Label
    TrendFilter = $values["InpTrendFilter"]
    MitigationStopsCISD = $values["InpConnMitigationStops"]
    RetestMode = if ($values["InpConnRetestMode"] -eq "0") { "Single" } else { "Multi" }
    ConfirmedCISDs = $connection.ConfirmedCISDs
    TrendAcceptedCISDs = $connection.TrendAcceptedCISDs
    TrendRejectedCISDs = $connection.TrendRejectedCISDs
    EligibleEntries = $eligible
    EntryFilterRejections = $filterRejected
    ConfirmedFills = $confirmedFills
    CompletedTrades = $stats.CompletedTrades
    WinRatePct = $stats.WinRatePct
    ProfitFactor = $stats.ProfitFactor
    NetProfit = $stats.NetProfit
    EquityDrawdown = $stats.EquityDrawdown
    EquityDrawdownPct = $stats.EquityDrawdownPct
    Retests = $connection.Retests
    IgnoredRetests = $connection.IgnoredRetests
    InvalidatedBeforeCISD = $connection.InvalidatedBeforeCISD
    InvalidatedWhileMonitoring = $connection.InvalidatedWhileMonitoring
    ExpiredSequences = $connection.ExpiredSequences
    Journal = (Split-Path -Leaf $journalPath)
    Report = (Split-Path -Leaf ($report + ".htm"))
    Preset = (Split-Path -Leaf $setPath)
  }

  $last = $results[$results.Count - 1]
  Write-Host ("{0}: raw CISDs={1}; trend pass/reject={2}/{3}; eligible entries={4}; trades={5}; win rate={6:N2}%; PF={7:N3}; equity DD={8:N2} ({9:N2}%)." -f
    $variant.Key,$last.ConfirmedCISDs,$last.TrendAcceptedCISDs,$last.TrendRejectedCISDs,$last.EligibleEntries,
    $last.CompletedTrades,$last.WinRatePct,$last.ProfitFactor,$last.EquityDrawdown,$last.EquityDrawdownPct)
}

$csv = Join-Path $reports "phase6-connection-comparison.csv"
$json = Join-Path $reports "phase6-connection-comparison.json"
$markdown = Join-Path $reports "phase6-connection-comparison.md"
$results | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
$results | ConvertTo-Json -Depth 4 | Set-Content -Path $json -Encoding UTF8

$rows = @(
  "# Phase 6 — HTF OB to LTF CISD connection diagnostics",
  "",
  "Instrument: $symbol | OB timeframe: H1 | CISD timeframe: M5 | Model: every tick based on real ticks",
  "Period: $fromDate to $toDate | Deposit: USD 100,000 | Fixed volume: 0.01 lots | Target: 1:1",
  "",
  "| Variant | Trend filter | Mitigation stops CISD | Retest mode | Raw confirmed CISDs | Trend pass / reject | Eligible entries | Completed trades | Win rate | PF | Equity DD |",
  "|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|"
)
foreach ($r in $results) {
  $rows += "| $($r.Configuration) | $($r.TrendFilter) | $($r.MitigationStopsCISD) | $($r.RetestMode) | $($r.ConfirmedCISDs) | $($r.TrendAcceptedCISDs) / $($r.TrendRejectedCISDs) | $($r.EligibleEntries) | $($r.CompletedTrades) | $([math]::Round($r.WinRatePct,2))% | $([math]::Round($r.ProfitFactor,3)) | $([math]::Round($r.EquityDrawdown,2)) ($([math]::Round($r.EquityDrawdownPct,2))%) |"
}
$rows += ""
$rows += "## Sequence diagnostics"
$rows += ""
$rows += "| Variant | Retests | Ignored retests | Invalidated before CISD | Invalidated while monitoring | Expired sequences |"
$rows += "|---|---:|---:|---:|---:|---:|"
foreach ($r in $results) {
  $rows += "| $($r.Configuration) | $($r.Retests) | $($r.IgnoredRetests) | $($r.InvalidatedBeforeCISD) | $($r.InvalidatedWhileMonitoring) | $($r.ExpiredSequences) |"
}
$rows += ""
$rows += "## Interpretation limits"
$rows += ""
$rows += "- Each variant changes one setting from the Phase 5 baseline; all entry-quality filters, lot size, risk guards, symbol, model and dates are held constant."
$rows += "- Eligible entries count connected CISD confirmations that pass trend gating and optional entry filters. Confirmed fills and completed tester trades are reported separately."
$rows += "- Equity drawdown is the MT5 Strategy Tester equity drawdown statistic, not a forward-account estimate."
$rows += "- Results are historical simulations, not evidence of future profitability. A larger trade count alone is not a reason to disable a protection."
$rows += "- The baseline preset and the EA's default trading settings are not modified by this experiment."
$rows += ""
$rows += "## Inputs and artifacts"
$rows += ""
foreach ($r in $results) { $rows += "- $($r.Configuration): preset $($r.Preset), journal $($r.Journal), report $($r.Report)." }
$rows | Set-Content -Path $markdown -Encoding UTF8

$commonFiles = Join-Path $env:APPDATA "MetaQuotes/Terminal/Common/Files"
if (Test-Path $commonFiles) {
  Get-ChildItem -Path $commonFiles -File -Filter "SMC_*Phase6_*.csv" -ErrorAction SilentlyContinue |
    Copy-Item -Destination $reports -Force
}
if ($env:GITHUB_STEP_SUMMARY) { $rows | Add-Content -Path $env:GITHUB_STEP_SUMMARY -Encoding UTF8 }
Write-Host "Phase 6 comparison complete. CSV: $csv"
Write-Host "Markdown report: $markdown"
Write-Host "PASS: baseline plus three one-variable connection-gate Strategy Tester passes completed."
