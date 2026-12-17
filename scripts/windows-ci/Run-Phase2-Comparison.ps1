# Run A-D one-variable Phase 2 comparisons in MT5 Strategy Tester.
# Strategy Tester orders are simulated; this script never starts a live chart.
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
if ($fromParsed -ge $toParsed) { throw "Phase 2 comparison date range is invalid." }

$sourceEx5 = Join-Path $repo "build/mt5/SMC_OrderBlock_EA.ex5"
if (-not (Test-Path $sourceEx5)) { throw "Compiled EA not found: $sourceEx5" }
$experts = Join-Path $data "MQL5/Experts"
New-Item -ItemType Directory -Force -Path $experts | Out-Null
Copy-Item $sourceEx5 (Join-Path $experts "SMC_OrderBlock_EA.ex5") -Force

$reports = Join-Path $repo "build/mt5/phase2-comparison"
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
    if ($PriorLineCounts.ContainsKey($file.FullName)) {
      $skip = [int]$PriorLineCounts[$file.FullName]
    }
    if ($skip -lt $allLines.Count) {
      "===== $($file.FullName) ====="
      $allLines | Select-Object -Skip $skip
    }
  }
  $result = $parts -join [Environment]::NewLine
  if ([string]::IsNullOrWhiteSpace($result)) { throw "MT5 tester produced no new journal lines." }
  return $result
}

function Get-TesterSummary {
  param([string]$Journal, [string]$Label)
  $pattern = '\[TESTER_STATS\]\s+profit=([-+]?\d+(?:\.\d+)?)\s+trades=(\d+)\s+winrate=([-+]?\d+(?:\.\d+)?)\s+pf=([-+]?\d+(?:\.\d+)?)\s+rf=([-+]?\d+(?:\.\d+)?)\s+dd=([-+]?\d+(?:\.\d+)?)\s+ddpc=([-+]?\d+(?:\.\d+)?)\s+sharpe=([-+]?\d+(?:\.\d+)?)\s+expect=([-+]?\d+(?:\.\d+)?)'
  $matches = [regex]::Matches($Journal, $pattern)
  if ($matches.Count -lt 1) { throw "$Label did not produce a [TESTER_STATS] summary." }
  $m = $matches[$matches.Count - 1]
  $culture = [Globalization.CultureInfo]::InvariantCulture
  return [pscustomobject]@{
    Profit = [double]::Parse($m.Groups[1].Value, $culture)
    Trades = [int]::Parse($m.Groups[2].Value, $culture)
    WinRate = [double]::Parse($m.Groups[3].Value, $culture)
    ProfitFactor = [double]::Parse($m.Groups[4].Value, $culture)
    RecoveryFactor = [double]::Parse($m.Groups[5].Value, $culture)
    EquityDrawdown = [double]::Parse($m.Groups[6].Value, $culture)
    EquityDrawdownPct = [double]::Parse($m.Groups[7].Value, $culture)
    Sharpe = [double]::Parse($m.Groups[8].Value, $culture)
    Expectancy = [double]::Parse($m.Groups[9].Value, $culture)
  }
}

$variants = @(
  [pscustomobject]@{ Label = "A"; Name = "Baseline"; Preset = "A_Baseline.set" },
  [pscustomobject]@{ Label = "B"; Name = "Liquidity sweep"; Preset = "B_LiquiditySweep.set" },
  [pscustomobject]@{ Label = "C"; Name = "Stronger CISD"; Preset = "C_StrongerCISD.set" },
  [pscustomobject]@{ Label = "D"; Name = "Fresh OB"; Preset = "D_FreshOB.set" }
)
$results = @()
foreach ($variant in $variants) {
  $preset = Join-Path $repo ("presets/Phase2/" + $variant.Preset)
  if (-not (Test-Path $preset)) { throw "Phase 2 preset missing: $preset" }

  $values = [ordered]@{}
  foreach ($line in Get-Content -Path $preset) {
    if ($line -match '^\s*(Inp[A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') {
      $values[$Matches[1]] = $Matches[2]
    }
  }
  $safetyOverrides = [ordered]@{
    InpTimeframePair = "1"
    InpEnableTrading = "true"
    InpLots = "0.01"
    InpRiskPercentMode = "false"
    InpRunSelfTest = "false"
    InpCapitalGuards = "true"
    InpGuardDailyLoss = "2.0"
    InpGuardWeeklyLoss = "4.0"
    InpGuardMaxConsec = "5"
    InpGuardEquityStop = "12.0"
    InpGuardSpreadPctOfR = "3.0"
    InpGuardVolSpike = "0.0"
    InpShowControlPanel = "false"
    InpApplyTheme = "false"
    InpEntryAlert = "false"
    InpConfidenceFile = ("SMC_Confidence_Phase2_" + $variant.Label + ".csv")
    InpResultFile = ("SMC_Results_v2_Phase2_" + $variant.Label + ".csv")
  }
  foreach ($key in $safetyOverrides.Keys) { $values[$key] = $safetyOverrides[$key] }
  foreach ($key in $safetyOverrides.Keys) {
    if (-not $values.Contains($key)) { throw "$($variant.Label) preset missing required input $key." }
  }

  $report = Join-Path $reports ("phase2-" + $variant.Label.ToLowerInvariant() + "-" + $variant.Name.Replace(" ","-").ToLowerInvariant())
  $ini = Join-Path $reports ("phase2-" + $variant.Label.ToLowerInvariant() + ".ini")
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
    "Deposit=10000",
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

  Write-Host "Running Phase 2 test $($variant.Label): $($variant.Name) ($symbol H1, $fromDate-$toDate, 0.01 lots, RR 1:1)."
  Write-Host "This pass is a Strategy Tester simulation only; it does not place a live or demo-chart order."
  $priorLineCounts = @{}
  foreach ($root in $logRoots) {
    Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue | ForEach-Object {
      $priorLineCounts[$_.FullName] = (Get-Content $_.FullName).Count
    }
  }
  $started = Get-Date
  $process = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$ini") -Wait -PassThru
  $journal = Get-TesterJournalText -Started $started -PriorLineCounts $priorLineCounts
  $journalPath = Join-Path $reports ("phase2-" + $variant.Label.ToLowerInvariant() + ".log")
  $journal | Set-Content -Path $journalPath

  if ($process.ExitCode -ne 0) { throw "Phase 2 test $($variant.Label) tester exited with code $($process.ExitCode)." }
  if ($journal -notmatch '(?i)Test passed in') { throw "Phase 2 test $($variant.Label) did not log a completed Strategy Tester run." }
  $stats = Get-TesterSummary -Journal $journal -Label "Phase 2 test $($variant.Label)"
  $filterAccepts = ([regex]::Matches($journal, '\[SMC-ENTRY-FILTER\]\s+ACCEPTED')).Count
  $filterRejects = ([regex]::Matches($journal, '\[SMC-ENTRY-FILTER\]\s+REJECTED')).Count
  $results += [pscustomobject]@{
    Test = $variant.Label
    Configuration = $variant.Name
    NetProfit = $stats.Profit
    Trades = $stats.Trades
    WinRatePct = $stats.WinRate
    ProfitFactor = $stats.ProfitFactor
    RecoveryFactor = $stats.RecoveryFactor
    EquityDrawdown = $stats.EquityDrawdown
    EquityDrawdownPct = $stats.EquityDrawdownPct
    Sharpe = $stats.Sharpe
    Expectancy = $stats.Expectancy
    FilterAcceptedSetups = $filterAccepts
    FilterRejectedSetups = $filterRejects
    Journal = (Split-Path -Leaf $journalPath)
    Report = (Split-Path -Leaf ($report + ".htm"))
  }
  Write-Host ("{0}: profit={1:N2} trades={2} winrate={3:N2}% PF={4:N3} equityDD={5:N2} ({6:N2}%) expectancy={7:N2}; filters accepted/rejected={8}/{9}" -f
    $variant.Label,$stats.Profit,$stats.Trades,$stats.WinRate,$stats.ProfitFactor,$stats.EquityDrawdown,$stats.EquityDrawdownPct,$stats.Expectancy,$filterAccepts,$filterRejects)
}

$csv = Join-Path $reports "phase2-comparison.csv"
$markdown = Join-Path $reports "phase2-comparison.md"
$results | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
$rows = @(
  "| Test | Configuration | Net profit | Trades | Win rate | PF | Equity DD | Expectancy | Accepted / rejected |",
  "|---|---|---:|---:|---:|---:|---:|---:|---:|"
)
foreach ($r in $results) {
  $rows += "| $($r.Test) | $($r.Configuration) | $([math]::Round($r.NetProfit,2)) | $($r.Trades) | $([math]::Round($r.WinRatePct,2))% | $([math]::Round($r.ProfitFactor,3)) | $([math]::Round($r.EquityDrawdown,2)) ($([math]::Round($r.EquityDrawdownPct,2))%) | $([math]::Round($r.Expectancy,2)) | $($r.FilterAcceptedSetups) / $($r.FilterRejectedSetups) |"
}
$rows += ""
$rows += "Test E is intentionally not selected by automation. Review B-D against A, choose only filters with defensible out-of-sample evidence, then configure and run E separately."
$rows += ""
$rows += "All four passes are historical Strategy Tester simulations. Results do not establish future profitability or constitute demo/live forward testing."
$rows | Set-Content -Path $markdown -Encoding UTF8

# Collect the per-variant Phase 1 journals written with FILE_COMMON.
$commonFiles = Join-Path $env:APPDATA "MetaQuotes/Terminal/Common/Files"
if (Test-Path $commonFiles) {
  Get-ChildItem -Path $commonFiles -File -Filter "*Phase2_*.csv" -ErrorAction SilentlyContinue |
    Copy-Item -Destination $reports -Force
}

Write-Host "A-D comparison complete. CSV: $csv"
Write-Host "Markdown report: $markdown"
Write-Host "PASS: four separate, same-settings XAUUSD Strategy Tester passes completed. Test E remains pending evidence review."
