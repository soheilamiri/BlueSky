[CmdletBinding()]
param(
    [string]$SshHost = $env:BLUESKY_SSH_HOST,
    [string]$SshUser = $env:BLUESKY_SSH_USER,
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ContainerName = 'bluesky_backend',
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$RemoteRepoPath = '/workspace',
    [string]$HarnessProject = 'tools/AssetDatabaseIntegrityCheck/AssetDatabaseIntegrityCheck.csproj',
    [string]$ExpectedDatabaseName = $env:BLUESKY_TEST_DB_NAME,
    [string]$ExpectedBranch = 'feature/mvp1-database-foundation'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$runnerId = 'runner-asset-db-integrity'
$expectedTestIds = @(
    'AST-DB-FK-001',
    'AST-DB-CHK-001',
    'AST-DB-CHK-002',
    'AST-DB-CHK-003',
    'AST-DB-CHK-004',
    'AST-DB-CHK-005',
    'AST-DB-CHK-006',
    'AST-DB-DEL-001'
)
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$testExecutionStarted = $false
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = 'unknown'; Commit = 'unknown'; DotNet = 'unknown'; Database = 'unknown'; Docker = 'unknown' }

function Write-RunLog {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [ValidateSet('INFO', 'PASS', 'FAIL', 'WARN', 'BLOCKED')][string]$Level = 'INFO'
    )
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    $color = switch ($Level) {
        'PASS' { 'Green' }
        'FAIL' { 'Red' }
        'WARN' { 'Yellow' }
        'BLOCKED' { 'DarkYellow' }
        default { 'Gray' }
    }
    Write-Host $line -ForegroundColor $color
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}

function Stop-Blocked {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-RunLog -Level 'BLOCKED' -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

function ConvertTo-SingleQuotedShellArgument {
    param([Parameter(Mandatory = $true)][string]$Value)
    return "'" + $Value.Replace("'", "'""'""'") + "'"
}

function Invoke-RemoteCommand {
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter(Mandatory = $true)][string]$Description
    )
    Write-RunLog "Remote check: $Description"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $Command)
    $output = @(& $script:sshCommand.Source @sshArguments 2>&1)
    $exitCode = $LASTEXITCODE
    foreach ($item in $output) {
        Add-Content -LiteralPath $logPath -Value $item.ToString() -Encoding UTF8
    }
    return [pscustomobject]@{
        Output = @($output | ForEach-Object { $_.ToString() })
        ExitCode = $exitCode
    }
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog 'Purpose: verify PostgreSQL asset constraints and building-delete protection.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Expected scenarios: $($expectedTestIds.Count)"
    Write-RunLog "Local evidence log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is not configured. Pass -SshHost or set BLUESKY_SSH_HOST.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is not configured. Pass -SshUser or set BLUESKY_SSH_USER.' }
    if ([string]::IsNullOrWhiteSpace($ExpectedDatabaseName)) { Stop-Blocked 'Expected test database name is required. Pass -ExpectedDatabaseName or set BLUESKY_TEST_DB_NAME.' }
    if ([string]::IsNullOrWhiteSpace($ExpectedBranch)) { Stop-Blocked 'Expected branch cannot be empty.' }

    $sshCommand = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $sshCommand) { $sshCommand = Get-Command 'ssh' -ErrorAction SilentlyContinue }
    if (-not $sshCommand) { Stop-Blocked 'OpenSSH client was not found. Install or enable the Windows OpenSSH Client feature.' }
    $script:sshCommand = $sshCommand

    Write-RunLog ('SSH target: {0}@{1}:{2}' -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Remote container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog "Harness project: $HarnessProject"
    Write-RunLog "Required branch: $ExpectedBranch"

    $dockerResult = Invoke-RemoteCommand -Command "docker version --format '{{.Server.Version}}'" -Description 'Docker Engine availability'
    if ($dockerResult.ExitCode -ne 0) { Stop-Blocked "Docker Engine is unavailable on the remote host (exit code $($dockerResult.ExitCode))." }
    $metadata.Docker = ($dockerResult.Output -join ' ').Trim()
    if ([string]::IsNullOrWhiteSpace($metadata.Docker)) { Stop-Blocked 'Docker Engine returned an empty server version.' }
    Write-RunLog "Remote Docker Engine: $($metadata.Docker)"

    $containerResult = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$ContainerName'" -Description 'Backend container state'
    if ($containerResult.ExitCode -ne 0 -or ($containerResult.Output -join '').Trim() -ne 'true') {
        Stop-Blocked "Backend container '$ContainerName' is not running or cannot be inspected."
    }
    Write-RunLog -Level 'PASS' -Message "Backend container '$ContainerName' is running."

    $remotePreflight = @'
set -eu
cd __REMOTE_REPO_PATH__
branch="$(git branch --show-current 2>/dev/null || echo unavailable)"
echo "__META_BRANCH__=$branch"
if [ "$branch" != "__EXPECTED_BRANCH__" ]; then
    echo "Expected branch __EXPECTED_BRANCH__; found $branch."
    exit 21
fi
echo "__META_COMMIT__=$(git rev-parse HEAD 2>/dev/null || echo unavailable)"
echo "__META_DOTNET__=$(dotnet --version)"
echo "__META_DATABASE__=$(printenv DB_NAME 2>/dev/null || true)"
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if [ -n "$(printenv "$name" 2>/dev/null || true)" ]; then
        echo "__ENV_"$name"__=SET"
    else
        echo "__ENV_"$name"__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "One or more required DB_* variables are missing."
    exit 20
fi
if [ ! -f "__HARNESS_PROJECT__" ]; then
    echo "Harness project not found: __HARNESS_PROJECT__"
    exit 22
fi
echo "__PREFLIGHT_OK__=true"
'@
    $remotePreflight = $remotePreflight.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath)
    $remotePreflight = $remotePreflight.Replace('__EXPECTED_BRANCH__', $ExpectedBranch)
    $remotePreflight = $remotePreflight.Replace('__HARNESS_PROJECT__', $HarnessProject)
    $preflightCommand = "docker exec '$ContainerName' sh -lc $(ConvertTo-SingleQuotedShellArgument -Value $remotePreflight)"
    $preflightResult = Invoke-RemoteCommand -Command $preflightCommand -Description 'Repository, branch, SDK, database environment, and harness checks'

    foreach ($line in $preflightResult.Output) {
        if ($line -match '^__META_BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__META_COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__META_DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -match '^__META_DATABASE__=(.*)$') { $metadata.Database = $Matches[1].Trim() }
    }

    if ($preflightResult.ExitCode -eq 20) { Stop-Blocked 'Required DB_* environment variables are missing in the backend container.' }
    if ($preflightResult.ExitCode -eq 21) { Stop-Blocked "Remote repository is not on the required branch '$ExpectedBranch'." }
    if ($preflightResult.ExitCode -eq 22) { Stop-Blocked "Harness project '$HarnessProject' was not found inside the backend container." }
    if ($preflightResult.ExitCode -ne 0 -or -not ($preflightResult.Output -contains '__PREFLIGHT_OK__=true')) {
        Stop-Blocked "Remote preflight failed (exit code $($preflightResult.ExitCode)). Check SSH, container, repository mount, and .NET SDK."
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Database reported by backend container: $($metadata.Database)"

    if ([string]::IsNullOrWhiteSpace($metadata.Database)) { Stop-Blocked 'The backend container returned an empty DB_NAME. Refusing to run.' }
    if ($metadata.Database -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database safety check failed. Expected '$ExpectedDatabaseName' but backend DB_NAME is '$($metadata.Database)'. No tests were executed."
    }

    Write-Host ''
    Write-Host "Target database: $($metadata.Database)" -ForegroundColor Yellow
    Write-Host "Expected database: $ExpectedDatabaseName" -ForegroundColor Yellow
    $confirmation = Read-Host 'Type the exact database name to authorize this integrity test run'
    if ($confirmation -cne $ExpectedDatabaseName) { Stop-Blocked 'Database confirmation did not match. No tests were executed.' }

    Write-RunLog -Level 'PASS' -Message "Database identity confirmed: $($metadata.Database)."
    Write-RunLog 'Starting the remote asset database-integrity harness...'

    $remoteRunScript = @'
set -eu
cd __REMOTE_REPO_PATH__
echo "__TEST_EXECUTION_STARTED__=true"
dotnet run --project "__HARNESS_PROJECT__" --configuration Release
'@
    $remoteRunScript = $remoteRunScript.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath)
    $remoteRunScript = $remoteRunScript.Replace('__HARNESS_PROJECT__', $HarnessProject)
    $runCommand = "docker exec '$ContainerName' sh -lc $(ConvertTo-SingleQuotedShellArgument -Value $remoteRunScript)"
    $testResult = Invoke-RemoteCommand -Command $runCommand -Description 'Execute AST-DB asset database-integrity scenarios'
    $remoteExitCode = $testResult.ExitCode

    foreach ($line in $testResult.Output) {
        if ($line -eq '__TEST_EXECUTION_STARTED__=true') { $testExecutionStarted = $true }
        if ($line -match '^(AST-DB-(?:FK|CHK|DEL)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; PassTotal = [int]$Matches[2]
                Failed = [int]$Matches[3]; FailTotal = [int]$Matches[4]
            }
        }
    }

    Write-RunLog 'Scenario results:'
    foreach ($testId in $expectedTestIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $testId })
        if ($matchesForId.Count -eq 1) {
            $scenario = $matchesForId[0]
            $level = if ($scenario.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $scenario.Id, $scenario.Status, $scenario.Description)
        } elseif ($matchesForId.Count -eq 0) {
            Write-RunLog -Level 'WARN' -Message "$testId did not produce a result row."
        } else {
            Write-RunLog -Level 'FAIL' -Message "$testId produced duplicate result rows."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
    $reportedIds = @($scenarioResults | ForEach-Object { $_.Id })
    $missingIds = @($expectedTestIds | Where-Object { $_ -notin $reportedIds })
    $unexpectedIds = @($scenarioResults | Where-Object { $_.Id -notin $expectedTestIds } | ForEach-Object { $_.Id } | Select-Object -Unique)
    $failedIds = @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' } | ForEach-Object { $_.Id })

    if (-not $testExecutionStarted) {
        $finalStatus = 'BLOCKED'
        Write-RunLog -Level 'BLOCKED' -Message 'The remote harness did not confirm that test execution started.'
    }
    elseif ($null -eq $summary -or $scenarioResults.Count -ne $expectedTestIds.Count -or
        $duplicateIds.Count -gt 0 -or $missingIds.Count -gt 0 -or $unexpectedIds.Count -gt 0) {
        $finalStatus = 'INVALID'
        if ($missingIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Missing scenario IDs: $($missingIds -join ', ')" }
        if ($duplicateIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Duplicate scenario IDs: $($duplicateIds -join ', ')" }
        if ($unexpectedIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Unexpected scenario IDs: $($unexpectedIds -join ', ')" }
        Write-RunLog -Level 'WARN' -Message 'The harness did not produce exactly eight unique expected results and a valid TOTAL summary.'
    }
    elseif ($summary.Passed -ne 8 -or $summary.PassTotal -ne 8 -or $summary.Failed -ne 0 -or
        $summary.FailTotal -ne 8 -or $failedIds.Count -gt 0 -or $remoteExitCode -ne 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/8 PASS; {1}/8 FAIL; remote exit code: {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
        if ($failedIds.Count -gt 0) { Write-RunLog -Level 'FAIL' -Message "Failed scenarios: $($failedIds -join ', ')" }
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All eight asset database-integrity scenarios passed.'
    }
}
catch {
    if ($finalStatus -notin @('FAIL', 'INVALID')) {
        $finalStatus = if ($testExecutionStarted) { 'FAIL' } else { 'BLOCKED' }
    }
    if (Test-Path -LiteralPath $logPath) { Write-RunLog -Level 'WARN' -Message $_.Exception.Message }
    else { Write-Host $_.Exception.Message -ForegroundColor Red }
}
finally {
    $completedAt = Get-Date
    $duration = $completedAt - $startedAt
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog "Completed: $($completedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
        Write-RunLog ("Duration: {0:hh\:mm\:ss}" -f $duration)
        Write-RunLog "Final status: $finalStatus"
        Write-RunLog "Remote process exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
        Write-RunLog "Evidence log: $logPath"
    }
    Write-Host ''
    Write-Host 'ASSET DATABASE INTEGRITY TEST SUMMARY' -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host "Status: $finalStatus" -ForegroundColor $statusColor
    Write-Host "Scenarios reported: $($scenarioResults.Count)/8"
    if ($null -ne $summary) { Write-Host ("Harness totals: {0}/8 PASS; {1}/8 FAIL" -f $summary.Passed, $summary.Failed) }
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
