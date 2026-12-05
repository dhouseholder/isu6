# Runs the ISU-6 test suite one Godot process per test.
#
# Each test gets its own headless Godot process with a watchdog: if the
# process is still running when the test's timeout is up, it is killed and
# reported as
#
#   TIMEOUT  <name> - killed by the watchdog after <N>s
#
# and counts as failed. A test whose process logs a Godot script error also
# counts as failed, even when every check passed and the process exited 0:
#
#   FAIL  <name> - N script error(s) in the test output
#
# (a script error aborts the test mid-way, so the remaining checks never ran
# — e.g. a test written against a deleted or renamed API)
#
# Per-test timeouts come from the TEST_TIMEOUTS table
# at the top of tests/test_galaxy_generator.gd (default 30s), read via the
# suite's `-- --list` output.
#
# Usage (from the project folder, or anywhere):
#   .\tools\run_tests.ps1
#   .\tools\run_tests.ps1 -Timeout 120      # give every test 120s instead
#   .\tools\run_tests.ps1 -Godot "C:\path\to\Godot_v4.7.2-stable_win64_console.exe"
#
# Anything after `--` is passed through to every test process, e.g.
#   .\tools\run_tests.ps1 -- --update-golden
#
# Exit code: 0 when every test passes, 1 on any failure or timeout.
param(
	[string]$Godot = "d:\.godot\bin\Godot_v4.7.2-stable_win64_console.exe",
	[int]$Timeout = 0,
	[Parameter(ValueFromRemainingArguments = $true)]
	[string[]]$ExtraArgs
)

$ErrorActionPreference = "Stop"
$ProjectDir = Split-Path -Parent $PSScriptRoot
$TestScript = "res://tests/test_galaxy_generator.gd"

if (-not (Test-Path -LiteralPath $Godot)) {
	Write-Error "Godot binary not found: $Godot (pass -Godot to override)"
	exit 1
}

# 1. Ask the suite for its test list: one `name<TAB>timeout` line per test.
$listOutput = & $Godot --headless --path $ProjectDir -s $TestScript -- --list
if ($LASTEXITCODE -ne 0) {
	Write-Error "The -- --list step failed with exit code ${LASTEXITCODE}:"
	$listOutput | ForEach-Object { Write-Host "    $_" }
	exit 1
}
$tests = @()
foreach ($line in $listOutput) {
	$parts = ([string]$line).Split("`t")
	if ($parts.Count -lt 2) { continue }
	$secs = 0.0
	if (-not [double]::TryParse($parts[1].Trim(), [ref]$secs)) { $secs = 30.0 }
	$tests += [pscustomobject]@{ Name = $parts[0].Trim(); Timeout = [int]$secs }
}
if ($tests.Count -eq 0) {
	Write-Error "The -- --list step reported no tests"
	exit 1
}

# 2. Run each test in its own process, capped by the watchdog.
$logDir = Join-Path $env:TEMP ("isu6-test-logs\" + (Get-Date -Format "yyyyMMdd-HHmmss"))
New-Item -ItemType Directory -Path $logDir | Out-Null

$passed = 0
$failed = 0
$timedOut = 0
for ($i = 0; $i -lt $tests.Count; $i++) {
	$t = $tests[$i]
	$cap = if ($Timeout -gt 0) { $Timeout } else { $t.Timeout }
	Write-Host "==> [$($i + 1)/$($tests.Count)] $($t.Name)"
	$safeName = ($t.Name -replace '[^a-zA-Z0-9]+', '-').Trim('-')
	if ($safeName -eq "") { $safeName = "test" }
	$outFile = Join-Path $logDir ("{0:00}-{1}.out" -f $i, $safeName)
	$errFile = Join-Path $logDir ("{0:00}-{1}.err" -f $i, $safeName)
	# Start-Process -PassThru in Windows PowerShell 5.1 never populates
	# .ExitCode, so the process is started through System.Diagnostics directly.
	$argString = ('--headless --path "{0}" -s {1} -- --only-index {2}' -f $ProjectDir, $TestScript, $i)
	if ($ExtraArgs -and $ExtraArgs.Count -gt 0) { $argString += " " + ($ExtraArgs -join " ") }
	$psi = New-Object System.Diagnostics.ProcessStartInfo
	$psi.FileName = $Godot
	$psi.Arguments = $argString
	$psi.UseShellExecute = $false
	$psi.RedirectStandardOutput = $true
	$psi.RedirectStandardError = $true
	$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
	$psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
	$psi.WorkingDirectory = $ProjectDir
	$p = New-Object System.Diagnostics.Process
	$p.StartInfo = $psi
	$p.Start() | Out-Null
	$outTask = $p.StandardOutput.ReadToEndAsync()
	$errTask = $p.StandardError.ReadToEndAsync()
	$killed = $false
	if (-not $p.WaitForExit($cap * 1000)) {
		$p.Kill()
		$p.WaitForExit()
		$killed = $true
	}
	# A script error aborts the test mid-way, so the remaining checks never
	# ran; fail the test on any "SCRIPT ERROR" in its output even when every
	# check that did run passed and the process exited 0.
	$scriptErrors = 0
	foreach ($line in (($outTask.Result -split "`n") + ($errTask.Result -split "`n"))) {
		if ($line -match "SCRIPT ERROR") { $scriptErrors++ }
	}
	if ($killed) {
		$timedOut++
		Write-Host "TIMEOUT  $($t.Name) - killed by the watchdog after ${cap}s (test was still running)"
	} elseif ($p.ExitCode -eq 0 -and $scriptErrors -eq 0) {
		$passed++
	} else {
		$failed++
		if ($p.ExitCode -eq 0 -and $scriptErrors -gt 0) {
			Write-Host "FAIL   $($t.Name) - $scriptErrors script error(s) in the test output"
		}
	}
	Set-Content -Path $outFile -Value $outTask.Result -Encoding UTF8
	Set-Content -Path $errFile -Value $errTask.Result -Encoding UTF8
	foreach ($logLine in (Get-Content $outFile -Encoding UTF8 -ErrorAction SilentlyContinue)) { Write-Host "    $logLine" }
	foreach ($logLine in (Get-Content $errFile -Encoding UTF8 -ErrorAction SilentlyContinue)) { Write-Host "    $logLine" }
}

Write-Host ""
Write-Host ("{0} passed, {1} failed, {2} timed out, of {3} tests" -f $passed, $failed, $timedOut, $tests.Count)
Write-Host "Logs: $logDir"
if ($failed -gt 0 -or $timedOut -gt 0) { exit 1 }
exit 0
