[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')][string]$ContainerName = "bluesky_backend",
    [string]$TestProject = "backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj"
)

$ErrorActionPreference = "Stop"
$expectedTestCount = 8
$testFilter = "FullyQualifiedName~ExternalIdentityResolverTests"

$ssh = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
if (-not $ssh) { $ssh = Get-Command "ssh" -ErrorAction SilentlyContinue }
if (-not $ssh) {
    throw "OpenSSH client was not found. Install/enable the OpenSSH Client feature."
}

$target = "$SshUser@$SshHost"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $PSScriptRoot "runner-identity-resolver-service-user-$timestamp.log"

function Invoke-RemoteCommand {
    param(
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string]$Description
    )

    Write-Host "Remote check: $Description" -ForegroundColor Cyan
    $result = @(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $Command 2>&1)
    $exitCode = $LASTEXITCODE

    if ($exitCode -ne 0) {
        $result | ForEach-Object { Write-Host $_ }
        throw "Remote command failed ($exitCode): $Description"
    }

    return ,$result
}

Write-Host "runner-identity-resolver-service-user" -ForegroundColor Cyan
Write-Host "SSH target: $target"
Write-Host "Remote Docker container: $ContainerName"
Write-Host "Test project: $TestProject"
Write-Host "Expected tests: $expectedTestCount"

$dockerVersion = Invoke-RemoteCommand `
    -Command "docker version --format '{{.Server.Version}}'" `
    -Description "Docker Engine availability"
$dockerVersionText = ($dockerVersion -join " ").Trim()
if ([string]::IsNullOrWhiteSpace($dockerVersionText)) {
    throw "Docker Engine returned an empty server version."
}

$containerState = Invoke-RemoteCommand `
    -Command "docker inspect --format '{{.State.Running}}' '$ContainerName'" `
    -Description "Backend container state"
if (($containerState -join "").Trim() -ne "true") {
    throw "Remote container '$ContainerName' is not running."
}

$databaseNameResult = Invoke-RemoteCommand `
    -Command "docker exec '$ContainerName' printenv DB_NAME" `
    -Description "Read target database name"
$databaseName = ($databaseNameResult -join "").Trim()
if ([string]::IsNullOrWhiteSpace($databaseName)) {
    throw "DB_NAME is missing in the backend container. Refusing to run."
}
if ($databaseName -match '(?i)(prod|production|stage|staging)') {
    throw "Database name '$databaseName' resembles a production/staging database. Refusing to run."
}

$envCheck = 'docker exec ' + $ContainerName + ' sh -lc ''for v in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do test -n "$(printenv "$v")" || exit 20; done'''
$null = Invoke-RemoteCommand -Command $envCheck -Description "Required PostgreSQL environment variables"

$projectCheck = "docker exec '$ContainerName' test -f '/workspace/$TestProject'"
$null = Invoke-RemoteCommand -Command $projectCheck -Description "Identity resolver test project availability"

Write-Host ""
Write-Host "Target database: $databaseName" -ForegroundColor Yellow
$confirmation = Read-Host "Type the exact database name to confirm this is your DEVELOPMENT test database"
if ($confirmation -cne $databaseName) {
    throw "Database name confirmation did not match. No tests were executed."
}

$remoteTestCommand = "docker exec '$ContainerName' bash -lc `"cd /workspace && dotnet test '$TestProject' --filter '$testFilter' --logger 'console;verbosity=normal'`""

Write-Host ""
Write-Host "Executing PostgreSQL-backed external identity resolver tests..." -ForegroundColor Cyan
$testOutput = @(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $remoteTestCommand 2>&1)
$remoteExitCode = $LASTEXITCODE
$testOutput | Tee-Object -FilePath $logPath

@(
    "SSH target: $target"
    "Container: $ContainerName"
    "Database: $databaseName"
    "Test project: $TestProject"
    "Test filter: $testFilter"
    "Expected test count: $expectedTestCount"
    "Remote exit code: $remoteExitCode"
) | Out-File -LiteralPath $logPath -Append -Encoding utf8

if ($remoteExitCode -ne 0) {
    throw "Identity resolver test command failed with exit code $remoteExitCode. Review: $logPath"
}

$combinedOutput = $testOutput -join "`n"
$legacySummaryMatches = [regex]::Matches(
    $combinedOutput,
    '(?m)^(?:Passed|Failed)!\s+-\s+Failed:\s+(\d+),\s+Passed:\s+(\d+),\s+Skipped:\s+(\d+),\s+Total:\s+(\d+)'
)

# .NET 10 can emit the concise "Test Run Successful" summary instead of
# the legacy "Passed! - Failed: ..., Passed: ..." summary.
$modernTotalMatches = [regex]::Matches($combinedOutput, '(?m)^Total tests:\s*(\d+)\s*

if ($total -ne $expectedTestCount -or
    $passed -ne $expectedTestCount -or
    $failed -ne 0 -or
    $skipped -ne 0) {
    throw "Identity resolver suite did not produce $expectedTestCount/$expectedTestCount PASS (Passed=$passed, Failed=$failed, Skipped=$skipped, Total=$total). Review: $logPath"
}

Write-Host ""
Write-Host "IDENTITY RESOLVER SERVICE TEST RESULT: $passed/$expectedTestCount PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
)
$modernPassedMatches = [regex]::Matches($combinedOutput, '(?m)^\s*Passed:\s*(\d+)\s*

if ($total -ne $expectedTestCount -or
    $passed -ne $expectedTestCount -or
    $failed -ne 0 -or
    $skipped -ne 0) {
    throw "Identity resolver suite did not produce $expectedTestCount/$expectedTestCount PASS (Passed=$passed, Failed=$failed, Skipped=$skipped, Total=$total). Review: $logPath"
}

Write-Host ""
Write-Host "IDENTITY RESOLVER SERVICE TEST RESULT: $passed/$expectedTestCount PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
)
$modernFailedMatches = [regex]::Matches($combinedOutput, '(?m)^\s*Failed:\s*(\d+)\s*

if ($total -ne $expectedTestCount -or
    $passed -ne $expectedTestCount -or
    $failed -ne 0 -or
    $skipped -ne 0) {
    throw "Identity resolver suite did not produce $expectedTestCount/$expectedTestCount PASS (Passed=$passed, Failed=$failed, Skipped=$skipped, Total=$total). Review: $logPath"
}

Write-Host ""
Write-Host "IDENTITY RESOLVER SERVICE TEST RESULT: $passed/$expectedTestCount PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
)
$modernSkippedMatches = [regex]::Matches($combinedOutput, '(?m)^\s*Skipped:\s*(\d+)\s*

if ($total -ne $expectedTestCount -or
    $passed -ne $expectedTestCount -or
    $failed -ne 0 -or
    $skipped -ne 0) {
    throw "Identity resolver suite did not produce $expectedTestCount/$expectedTestCount PASS (Passed=$passed, Failed=$failed, Skipped=$skipped, Total=$total). Review: $logPath"
}

Write-Host ""
Write-Host "IDENTITY RESOLVER SERVICE TEST RESULT: $passed/$expectedTestCount PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
)

if ($legacySummaryMatches.Count -eq 1 -and
    $modernTotalMatches.Count -eq 0) {
    $summary = $legacySummaryMatches[0]
    $failed = [int]$summary.Groups[1].Value
    $passed = [int]$summary.Groups[2].Value
    $skipped = [int]$summary.Groups[3].Value
    $total = [int]$summary.Groups[4].Value
}
elseif ($legacySummaryMatches.Count -eq 0 -and
        $modernTotalMatches.Count -eq 1 -and
        $modernPassedMatches.Count -eq 1 -and
        $modernFailedMatches.Count -le 1 -and
        $modernSkippedMatches.Count -le 1 -and
        $combinedOutput -match '(?m)^Test Run Successful\.

if ($total -ne $expectedTestCount -or
    $passed -ne $expectedTestCount -or
    $failed -ne 0 -or
    $skipped -ne 0) {
    throw "Identity resolver suite did not produce $expectedTestCount/$expectedTestCount PASS (Passed=$passed, Failed=$failed, Skipped=$skipped, Total=$total). Review: $logPath"
}

Write-Host ""
Write-Host "IDENTITY RESOLVER SERVICE TEST RESULT: $passed/$expectedTestCount PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
) {
    $total = [int]$modernTotalMatches[0].Groups[1].Value
    $passed = [int]$modernPassedMatches[0].Groups[1].Value
    $failed = if ($modernFailedMatches.Count -eq 1) {
        [int]$modernFailedMatches[0].Groups[1].Value
    } else {
        0
    }
    $skipped = if ($modernSkippedMatches.Count -eq 1) {
        [int]$modernSkippedMatches[0].Groups[1].Value
    } else {
        0
    }
}
else {
    throw "Could not identify exactly one supported .NET test summary. A zero-test or ambiguous run is not accepted. Review: $logPath"
}

if ($total -ne $expectedTestCount -or
    $passed -ne $expectedTestCount -or
    $failed -ne 0 -or
    $skipped -ne 0) {
    throw "Identity resolver suite did not produce $expectedTestCount/$expectedTestCount PASS (Passed=$passed, Failed=$failed, Skipped=$skipped, Total=$total). Review: $logPath"
}

Write-Host ""
Write-Host "IDENTITY RESOLVER SERVICE TEST RESULT: $passed/$expectedTestCount PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
