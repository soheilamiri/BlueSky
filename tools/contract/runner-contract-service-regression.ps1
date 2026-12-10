[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')][string]$ContainerName = "bluesky_backend",
    [string]$ProjectPath = "backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj"
)

$ErrorActionPreference = "Stop"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logDirectory = Join-Path $PSScriptRoot "results"
$null = New-Item -ItemType Directory -Path $logDirectory -Force
$logPath = Join-Path $logDirectory "runner-contract-service-regression-$timestamp.log"
$target = "$SshUser@$SshHost"

function Write-RunLog {
    param([string]$Text)
    $Text | Tee-Object -FilePath $logPath -Append
}

function Invoke-Ssh {
    param([Parameter(Mandatory)][string]$RemoteCommand)
    $output = @(& $script:sshCommand.Source -p $SshPort -o ConnectTimeout=10 $target $RemoteCommand 2>&1)
    $code = $LASTEXITCODE
    return [pscustomobject]@{ Output = $output; ExitCode = $code }
}

$sshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
if (-not $sshCommand) { $sshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
if (-not $sshCommand) {
    throw "OpenSSH client was not found. Install/enable the Windows OpenSSH Client feature."
}

Write-RunLog "TEST ID: runner-contract-service-regression"
Write-RunLog "Started (Windows local time): $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
Write-RunLog "SSH target: $target"
Write-RunLog "Container: $ContainerName"
Write-RunLog "Project: $ProjectPath"
Write-RunLog "Windows log: $logPath"
Write-RunLog ""

$docker = Invoke-Ssh -RemoteCommand "docker version --format '{{.Server.Version}}'"
$docker.Output | ForEach-Object { Write-RunLog ([string]$_) }
if ($docker.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace(($docker.Output -join '').Trim())) {
    Write-RunLog "RESULT: BLOCKED — remote Docker Engine unavailable."
    throw "Remote Docker Engine unavailable. Review $logPath"
}

$container = Invoke-Ssh -RemoteCommand "docker inspect --format '{{.State.Running}}' '$ContainerName'"
$container.Output | ForEach-Object { Write-RunLog ([string]$_) }
if ($container.ExitCode -ne 0 -or ($container.Output -join '').Trim() -ne "true") {
    Write-RunLog "RESULT: BLOCKED — backend container is not running."
    throw "Backend container '$ContainerName' is not running. Review $logPath"
}

$metadataCommand = "docker exec '$ContainerName' bash -lc 'cd /workspace && echo BRANCH: && git -c safe.directory=/workspace branch --show-current && echo COMMIT: && git -c safe.directory=/workspace rev-parse HEAD && echo DOTNET: && dotnet --version'"
$metadata = Invoke-Ssh -RemoteCommand $metadataCommand
$metadata.Output | ForEach-Object { Write-RunLog ([string]$_) }
if ($metadata.ExitCode -ne 0) {
    Write-RunLog "RESULT: BLOCKED — unable to read repository/.NET metadata."
    throw "Unable to read remote repository metadata. Review $logPath"
}

$remoteTestCommand = "docker exec '$ContainerName' bash -lc 'cd /workspace && dotnet test $ProjectPath --configuration Debug'"
Write-RunLog ""
Write-RunLog "EXECUTING TESTS"
Write-RunLog "Command: $remoteTestCommand"
$testRun = Invoke-Ssh -RemoteCommand $remoteTestCommand
$testRun.Output | ForEach-Object { Write-RunLog ([string]$_) }
Write-RunLog "Remote process exit code: $($testRun.ExitCode)"

$summaryLine = @($testRun.Output | ForEach-Object { [string]$_ } | Where-Object {
    $_ -match '(?=.*Passed:\s*\d+)(?=.*Failed:\s*\d+)(?=.*Skipped:\s*\d+)'
} | Select-Object -Last 1)

if ($testRun.ExitCode -ne 0) {
    Write-RunLog "RESULT: FAIL — dotnet test returned a non-zero exit code."
    throw "Backend tests failed. Review $logPath"
}

if ($summaryLine.Count -eq 0) {
    Write-RunLog "RESULT: INVALID — no VSTest Passed/Failed/Skipped summary was found."
    throw "Test process exited successfully but produced no verifiable test summary. Review $logPath"
}

$summary = [string]$summaryLine[0]
$passed = [int]([regex]::Match($summary, 'Passed:\s*(\d+)').Groups[1].Value)
$failed = [int]([regex]::Match($summary, 'Failed:\s*(\d+)').Groups[1].Value)
$skipped = [int]([regex]::Match($summary, 'Skipped:\s*(\d+)').Groups[1].Value)
$total = $passed + $failed + $skipped

Write-RunLog ""
Write-RunLog "================ FINAL SUMMARY ================"
Write-RunLog "Passed:  $passed"
Write-RunLog "Failed:  $failed"
Write-RunLog "Skipped: $skipped"
Write-RunLog "Total:   $total"

if ($total -eq 0 -or $failed -gt 0) {
    Write-RunLog "RESULT: FAIL"
    throw "Automated tests did not pass. Review $logPath"
}

Write-RunLog "RESULT: PASS (all discovered tests passed; skipped=$skipped)"
Write-RunLog "Completed (Windows local time): $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
Write-RunLog "LOG FILE: $logPath"

Write-Host ""
Write-Host "runner-contract-service-regression : PASS" -ForegroundColor Green
Write-Host "runner-contract-service-regression | Passed: $passed | Failed: $failed | Skipped: $skipped | Total: $total"
Write-Host "Log: $logPath"
