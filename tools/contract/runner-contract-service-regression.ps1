[CmdletBinding()]
param(
    [string]$SshHost = $(if ($env:BLUESKY_SSH_HOST) { $env:BLUESKY_SSH_HOST } else { "172.27.98.92" }),
    [string]$SshUser = $(if ($env:BLUESKY_SSH_USER) { $env:BLUESKY_SSH_USER } else { "sysadmin" }),
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ContainerName = "bluesky_backend",
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$DatabaseContainerName = "bluesky_postgres",
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$RemoteRepoPath = "/workspace",
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$ProjectPath = "backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj",
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$ExpectedBranch = "feature/mvp1-database-foundation",
    [ValidatePattern('^[A-Za-z0-9_]+$')][string]$ExpectedDatabaseName = "bluesky",
    [ValidateRange(1, 10000)][int]$MinimumTestCount = 50
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-contract-service-regression"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logDirectory = Join-Path $PSScriptRoot "results"
$null = New-Item -ItemType Directory -Path $logDirectory -Force
$logPath = Join-Path $logDirectory "$runnerId-$timestamp.log"
$target = "$SshUser@$SshHost"
$script:SshCommand = $null
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$metadata = [ordered]@{
    Branch = "unknown"
    Commit = "unknown"
    DotNet = "unknown"
    Database = "unknown"
    Migration009 = "unknown"
}

function Write-RunLog {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [ValidateSet("INFO", "PASS", "FAIL", "WARN", "BLOCKED")][string]$Level = "INFO"
    )

    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz"), $Level, $Message
    Write-Host $line
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}

function Stop-Blocked {
    param([Parameter(Mandatory)][string]$Message)
    Write-RunLog -Level "BLOCKED" -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

function Invoke-Ssh {
    param([Parameter(Mandatory)][string]$RemoteCommand)

    $output = @(& $script:SshCommand.Source -o BatchMode=yes -o ConnectTimeout=10 -p "$SshPort" $target $RemoteCommand 2>&1)
    $exitCode = $LASTEXITCODE
    $lines = @($output | ForEach-Object { $_.ToString() })

    foreach ($line in $lines) {
        Write-RunLog -Level "INFO" -Message $line
    }

    return [pscustomobject]@{
        Output = $lines
        ExitCode = $exitCode
    }
}

try {
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog -Message "Runner: $runnerId"
    Write-RunLog -Message "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    Write-RunLog -Message "SSH target: $target"
    Write-RunLog -Message "Backend container: $ContainerName"
    Write-RunLog -Message "PostgreSQL container: $DatabaseContainerName"
    Write-RunLog -Message "Repository path: $RemoteRepoPath"
    Write-RunLog -Message "Test project: $ProjectPath"
    Write-RunLog -Message "Expected branch: $ExpectedBranch"
    Write-RunLog -Message "Expected database: $ExpectedDatabaseName"
    Write-RunLog -Message "Minimum discovered test cases: $MinimumTestCount"
    Write-RunLog -Message "Database tests use transaction rollback; explicit confirmation of the selected development database is required."

    if ([string]::IsNullOrWhiteSpace($SshHost) -or [string]::IsNullOrWhiteSpace($SshUser)) {
        Stop-Blocked "SSH host or user is not configured."
    }

    $script:SshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $script:SshCommand) {
        $script:SshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue
    }
    if (-not $script:SshCommand) {
        Stop-Blocked "Windows OpenSSH client was not found."
    }

    $docker = Invoke-Ssh -RemoteCommand "docker version --format '{{.Server.Version}}'"
    if ($docker.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace(($docker.Output -join "").Trim())) {
        Stop-Blocked "Remote Docker Engine is unavailable."
    }

    foreach ($container in @($ContainerName, $DatabaseContainerName)) {
        $state = Invoke-Ssh -RemoteCommand "docker inspect --format '{{.State.Running}}' '$container'"
        if ($state.ExitCode -ne 0 -or ($state.Output -join "").Trim() -ne "true") {
            Stop-Blocked "Required container '$container' is not running or cannot be inspected."
        }
    }

    $metadataCommand = 'docker exec {0} sh -lc ''cd {1} && printf "__BRANCH__=" && git -c safe.directory={1} branch --show-current && printf "__COMMIT__=" && git -c safe.directory={1} rev-parse HEAD && printf "__DOTNET__=" && dotnet --version && printf "__DB_NAME__=" && printenv DB_NAME''' -f $ContainerName, $RemoteRepoPath
    $metadataResult = Invoke-Ssh -RemoteCommand $metadataCommand
    if ($metadataResult.ExitCode -ne 0) {
        Stop-Blocked "Unable to read branch, commit, .NET SDK, or database metadata from the backend container."
    }

    foreach ($line in $metadataResult.Output) {
        if ($line -match '^__BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -match '^__DB_NAME__=(.*)$') { $metadata.Database = $Matches[1].Trim() }
    }

    if ($metadata.Branch -cne $ExpectedBranch) {
        Stop-Blocked "Expected branch '$ExpectedBranch'; remote bind-mounted source is '$($metadata.Branch)'. Pull the intended branch before running."
    }
    if ($metadata.Database -cne $ExpectedDatabaseName) {
        Stop-Blocked "Expected development database '$ExpectedDatabaseName'; backend container is configured for '$($metadata.Database)'."
    }
    if ([string]::IsNullOrWhiteSpace($metadata.DotNet) -or $metadata.DotNet -eq "NOT_INSTALLED") {
        Stop-Blocked ".NET SDK is not available in the backend container."
    }

    Write-RunLog -Message "Verified branch: $($metadata.Branch)" -Level "PASS"
    Write-RunLog -Message "Verified source commit: $($metadata.Commit)"
    Write-RunLog -Message ".NET SDK: $($metadata.DotNet)"
    Write-RunLog -Message "Database: $($metadata.Database)" -Level "PASS"

    $confirmation = Read-Host "Type '$ExpectedDatabaseName' to confirm this is the intended DEVELOPMENT database"
    if ($confirmation -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database confirmation did not match. No tests were executed."
    }

    $environmentCheck = 'docker exec {0} sh -lc ''test -n "$DB_HOST" && test -n "$DB_PORT" && test -n "$DB_NAME" && test -n "$DB_USER" && test -n "$DB_PASSWORD"''' -f $ContainerName
    $environment = Invoke-Ssh -RemoteCommand $environmentCheck
    if ($environment.ExitCode -ne 0) {
        Stop-Blocked "One or more required DB_* variables are missing in the backend container."
    }

    $migrationCommand = 'docker exec {0} sh -lc ''cd {1} && dotnet run --project tools/DatabaseMigrator/DatabaseMigrator.csproj --configuration Release -- --status''' -f $ContainerName, $RemoteRepoPath
    Write-RunLog -Message "Checking migration ledger (read-only; no migration will be applied)."
    $migration = Invoke-Ssh -RemoteCommand $migrationCommand
    if ($migration.ExitCode -ne 0) {
        Stop-Blocked "Could not read the migration ledger. Verify DB access before running tests."
    }

    $migrationText = $migration.Output -join [Environment]::NewLine
    if ($migrationText -notmatch '\[APPLIED\]\s+009\s+009_contract_expiry_notifications\.sql') {
        Stop-Blocked "Migration 009 is not recorded as applied. Review --status, apply migrations deliberately, then rerun this test suite."
    }
    $metadata.Migration009 = "APPLIED"
    Write-RunLog -Message "Migration 009 is recorded as applied." -Level "PASS"

    $testCommand = 'docker exec {0} sh -lc ''cd {1} && dotnet test {2} --configuration Release --logger "console;verbosity=normal"''' -f $ContainerName, $RemoteRepoPath, $ProjectPath
    Write-RunLog -Message "Executing xUnit regression suite."
    Write-RunLog -Message "Command: $testCommand"
    $testRun = Invoke-Ssh -RemoteCommand $testCommand
    $remoteExitCode = $testRun.ExitCode

    $combinedOutput = $testRun.Output -join [Environment]::NewLine
    $legacy = [regex]::Matches($combinedOutput, '(?m)^(?:Passed|Failed)!\s+-\s+Failed:\s+(\d+),\s+Passed:\s+(\d+),\s+Skipped:\s+(\d+),\s+Total:\s+(\d+)')
    $totalMatches = [regex]::Matches($combinedOutput, '(?m)^Total tests:\s*(\d+)\s*$')
    $passedMatches = [regex]::Matches($combinedOutput, '(?m)^\s*Passed:\s*(\d+)\s*$')
    $failedMatches = [regex]::Matches($combinedOutput, '(?m)^\s*Failed:\s*(\d+)\s*$')
    $skippedMatches = [regex]::Matches($combinedOutput, '(?m)^\s*Skipped:\s*(\d+)\s*$')

    $passed = $null
    $failed = $null
    $skipped = $null
    $total = $null

    if ($legacy.Count -eq 1 -and $totalMatches.Count -eq 0) {
        $summary = $legacy[0]
        $failed = [int]$summary.Groups[1].Value
        $passed = [int]$summary.Groups[2].Value
        $skipped = [int]$summary.Groups[3].Value
        $total = [int]$summary.Groups[4].Value
    }
    elseif (
        $legacy.Count -eq 0 -and
        $totalMatches.Count -eq 1 -and
        $passedMatches.Count -eq 1 -and
        $failedMatches.Count -le 1 -and
        $skippedMatches.Count -le 1 -and
        $combinedOutput -match '(?m)^Test Run Successful\.$'
    ) {
        $total = [int]$totalMatches[0].Groups[1].Value
        $passed = [int]$passedMatches[0].Groups[1].Value
        $failed = if ($failedMatches.Count -eq 1) { [int]$failedMatches[0].Groups[1].Value } else { 0 }
        $skipped = if ($skippedMatches.Count -eq 1) { [int]$skippedMatches[0].Groups[1].Value } else { 0 }
    }
    else {
        $finalStatus = "INVALID"
        Write-RunLog -Message "The test run did not produce exactly one supported VSTest summary." -Level "FAIL"
        throw [System.InvalidOperationException]::new("Test summary was missing or ambiguous.")
    }

    Write-RunLog -Message "Remote test process exit code: $remoteExitCode"
    Write-RunLog -Message "Discovered test cases: $total"
    Write-RunLog -Message "Passed: $passed; Failed: $failed; Skipped: $skipped"

    if ($remoteExitCode -ne 0 -or $failed -gt 0 -or $skipped -gt 0 -or $total -lt $MinimumTestCount -or $passed -ne $total) {
        $finalStatus = "FAIL"
        Write-RunLog -Message "Regression gate failed. Require exit 0, zero failed/skipped tests, and at least $MinimumTestCount passing cases." -Level "FAIL"
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Message "All discovered xUnit cases passed; zero skipped; minimum test-count gate satisfied." -Level "PASS"
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = "BLOCKED"
    }
    Write-RunLog -Message $_.Exception.GetBaseException().Message -Level "WARN"
}
finally {
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Message "Completed: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
        foreach ($key in $metadata.Keys) {
            Write-RunLog -Message ("{0}: {1}" -f $key, $metadata[$key])
        }
        Write-RunLog -Message "Remote exit code: $remoteExitCode"
        Write-RunLog -Message "Final status: $finalStatus"
        Write-RunLog -Message "Log: $logPath"
    }
}

Write-Host ""
Write-Host "$runnerId SUMMARY" -ForegroundColor Cyan
Write-Host "Status: $finalStatus"
Write-Host "Log: $logPath"

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
