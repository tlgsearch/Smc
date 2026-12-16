$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$terminal = $env:MT5_TERMINAL_PATH
$data = $env:MT5_DATA_PATH
if (-not $terminal -or -not (Test-Path $terminal)) { throw "MT5_TERMINAL_PATH is missing or invalid." }
if (-not $data -or -not (Test-Path $data)) { throw "Set MT5_DATA_PATH to the active MT5 terminal data directory (the folder containing MQL5)." }

$sourceEx5 = Join-Path $repo "SMC_OrderBlock_EA.ex5"
if (-not (Test-Path $sourceEx5)) { throw "Compile the EA before running self-tests." }

# MT5_DATA_PATH must belong to the dedicated Windows runner account and a demo-only terminal profile.
$experts = Join-Path $data "MQL5/Experts"
New-Item -ItemType Directory -Force -Path $experts | Out-Null
Copy-Item $sourceEx5 (Join-Path $experts "SMC_OrderBlock_EA.ex5") -Force

$reports = Join-Path $repo "build/mt5/reports"
New-Item -ItemType Directory -Force -Path $reports | Out-Null
$report = Join-Path $reports "smc-selftest"
$ini = Join-Path $reports "smc-selftest.ini"
@"
[Tester]
Expert=SMC_OrderBlock_EA.ex5
Symbol=EURUSD
Period=H1
Model=1
ExecutionMode=0
Optimization=0
FromDate=2026.01.01
ToDate=2026.01.07
ForwardMode=0
Deposit=10000
Currency=USD
Leverage=100
Visual=0
Report=$report
ReplaceReport=1
ShutdownTerminal=1
[TesterInputs]
InpEnableTrading=false
InpRunSelfTest=true
InpSelfTestBars=2000
"@ | Set-Content -Path $ini -Encoding ASCII

$args = @("/portable", "/config:$ini")
$p = Start-Process -FilePath $terminal -ArgumentList $args -Wait -PassThru
$testerLogs = Get-ChildItem -Path $data -Recurse -File -Include "*.log" -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -match "Tester|Agent" } |
  Sort-Object LastWriteTime -Descending
$allLogs = @($testerLogs.FullName)
$combined = ($allLogs | Where-Object { Test-Path $_ } | ForEach-Object { Get-Content $_ -Raw }) -join "\`n"
$combined | Set-Content (Join-Path $reports "combined-selftest.log")

if ($combined -notmatch "\[SMC-OB\]\[TEST\].*ALL PASSED") {
  throw "Could not find the SMC Order Block self-test ALL PASSED marker. Inspect MT5 Tester/Agent logs."
}
if ($combined -match "\[SMC-(OB|CISD|CONN)\]\[TEST\] FAIL") {
  throw "One or more SMC deterministic self-tests reported failures."
}
Write-Host "PASS: SMC Order Block deterministic self-test marker found."
Write-Host "Review combined-selftest.log for CISD, connection, and panel suite summaries."
if ($p.ExitCode -ne 0) { throw "MT5 terminal exited with code $($p.ExitCode)." }
