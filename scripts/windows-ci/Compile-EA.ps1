$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$build = Join-Path $repo "build/mt5"
New-Item -ItemType Directory -Force -Path $build | Out-Null

$editor = $env:METAEDITOR_PATH
if (-not $editor -or -not (Test-Path $editor)) { throw "METAEDITOR_PATH is missing or invalid." }

$source = Join-Path $repo "SMC_OrderBlock_EA.mq5"
$log = Join-Path $build "metaeditor-compile.log"
$destination = Join-Path $build "SMC_OrderBlock_EA.ex5"
if (Test-Path $destination) { Remove-Item $destination -Force }
if (Test-Path $log) { Remove-Item $log -Force }

Write-Host "Compiling $source"
$p = Start-Process -FilePath $editor -ArgumentList @("/compile:$source", "/log:$log") -Wait -PassThru
Start-Sleep -Seconds 2
if (-not (Test-Path $log)) { throw "MetaEditor did not produce a compile log. Check terminal installation and permissions." }
$logText = Get-Content $log -Raw
$logText | Write-Host
if ($logText -match "(?im)\b[1-9][0-9]*\s+errors?\b") { throw "MetaEditor reported compilation errors." }
if ($logText -notmatch "(?im)0\s+errors?") { throw "Could not confirm zero MetaEditor compilation errors." }

# MetaEditor normally writes the EX5 beside the source.
$sourceEx5 = [System.IO.Path]::ChangeExtension($source, ".ex5")
if (-not (Test-Path $sourceEx5)) { throw "Compiled EX5 was not created: $sourceEx5" }
Copy-Item $sourceEx5 $destination -Force
Write-Host "PASS: compiled EX5 copied to $destination"
Write-Host "MetaEditor process exit code: $($p.ExitCode)"
