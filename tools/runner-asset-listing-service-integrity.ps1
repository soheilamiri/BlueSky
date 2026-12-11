[CmdletBinding()]
param(
    [string]$SshHost = if ($env:BLUESKY_SSH_HOST) { $env:BLUESKY_SSH_HOST } else { '172.27.98.92' },
    [string]$SshUser = if ($env:BLUESKY_SSH_USER) { $env:BLUESKY_SSH_USER } else { 'sysadmin' },
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ContainerName = 'bluesky_backend',
    [ValidatePattern('^[A-Za-z0-9_./-]+)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$runnerId = 'runner-asset-listing-service-integrity'
$scenarioIds = @('AST-LIST-001', 'AST-LIST-002', 'AST-LIST-003', 'AST-LIST-004', 'AST-LIST-005', 'AST-LIST-006')
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'BackendTests/results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = 'unknown'; Commit = 'unknown'; DotNet = 'unknown'; Database = 'unknown' }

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
    param([string]$Message)
    Write-RunLog -Level 'BLOCKED' -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog 'Purpose: execute AST-LIST-001 through AST-LIST-006 in the remote backend container.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is not configured. Pass -SshHost or set BLUESKY_SSH_HOST.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is not configured. Pass -SshUser or set BLUESKY_SSH_USER.' }
    $sshCommand = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $sshCommand) { Stop-Blocked 'OpenSSH client (ssh.exe) was not found on this Windows workstation.' }

    Write-RunLog "SSH target: $($SshUser)@$($SshHost):$SshPort"
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog 'Checking remote container, repository, .NET SDK, and database environment...'

    # Report only whether required variables exist. Never print their values.
    $remoteInnerScript = @'
set -eu
cd __REMOTE_REPO_PATH__
branch="$(git branch --show-current 2>/dev/null || echo unavailable)"
echo "__META_BRANCH__=$branch"
if [ "$branch" != "feature/mvp1-database-foundation" ]; then
    echo "Runner requires branch feature/mvp1-database-foundation."
    exit 21
fi
echo "__META_COMMIT__=$(git rev-parse HEAD 2>/dev/null || echo unavailable)"
echo "__META_DOTNET__=$(dotnet --version)"
database_name="$(printenv DB_NAME)"
echo "__META_DB__=$database_name"
if [ "$database_name" != "__EXPECTED_DB_NAME__" ]; then
    echo "Expected database __EXPECTED_DB_NAME__, found $database_name."
    exit 22
fi
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if printenv "$name" >/dev/null 2>&1; then
        echo "__DB_ENV_"$name"__=SET"
    else
        echo "__DB_ENV_"$name"__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj --configuration Release
'@
    $remoteInnerScript = $remoteInnerScript.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath).Replace('__EXPECTED_DB_NAME__', $ExpectedDatabaseName)
$remoteInnerScript = $remoteInnerScript.Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $remoteCommand)

    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
        if ($line -match '^__META_BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__META_COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__META_DOTNET__=(.*)
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Database: $($metadata.Database)"
    if ($remoteExitCode -eq 22) { Stop-Blocked "Database safety check failed. Expected '$ExpectedDatabaseName'; remote container DB_NAME is '$($metadata.Database)'." }
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
)][string]$RemoteRepoPath = '/workspace',
    [ValidatePattern('^[A-Za-z0-9_]+)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$runnerId = 'runner-asset-listing-service-integrity'
$scenarioIds = @('AST-LIST-001', 'AST-LIST-002', 'AST-LIST-003', 'AST-LIST-004', 'AST-LIST-005', 'AST-LIST-006')
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'BackendTests/results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = 'unknown'; Commit = 'unknown'; DotNet = 'unknown' }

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
    param([string]$Message)
    Write-RunLog -Level 'BLOCKED' -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog 'Purpose: execute AST-LIST-001 through AST-LIST-006 in the remote backend container.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is not configured. Pass -SshHost or set BLUESKY_SSH_HOST.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is not configured. Pass -SshUser or set BLUESKY_SSH_USER.' }
    $sshCommand = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $sshCommand) { Stop-Blocked 'OpenSSH client (ssh.exe) was not found on this Windows workstation.' }

    Write-RunLog "SSH target: $($SshUser)@$($SshHost):$SshPort"
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog 'Checking remote container, repository, .NET SDK, and database environment...'

    # Report only whether required variables exist. Never print their values.
    $remoteInnerScript = @'
set -eu
cd __REMOTE_REPO_PATH__
branch="$(git branch --show-current 2>/dev/null || echo unavailable)"
echo "__META_BRANCH__=$branch"
if [ "$branch" != "feature/mvp1-database-foundation" ]; then
    echo "Runner requires branch feature/mvp1-database-foundation."
    exit 21
fi
echo "__META_COMMIT__=$(git rev-parse HEAD 2>/dev/null || echo unavailable)"
echo "__META_DOTNET__=$(dotnet --version)"
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if printenv "$name" >/dev/null 2>&1; then
        echo "__DB_ENV_"$name"__=SET"
    else
        echo "__DB_ENV_"$name"__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj --configuration Release
'@
    $remoteInnerScript = $remoteInnerScript.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath)
$remoteInnerScript = $remoteInnerScript.Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $remoteCommand)

    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
        if ($line -match '^__META_BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__META_COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__META_DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
)][string]$ExpectedDatabaseName = 'bluesky'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$runnerId = 'runner-asset-listing-service-integrity'
$scenarioIds = @('AST-LIST-001', 'AST-LIST-002', 'AST-LIST-003', 'AST-LIST-004', 'AST-LIST-005', 'AST-LIST-006')
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'BackendTests/results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = 'unknown'; Commit = 'unknown'; DotNet = 'unknown' }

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
    param([string]$Message)
    Write-RunLog -Level 'BLOCKED' -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog 'Purpose: execute AST-LIST-001 through AST-LIST-006 in the remote backend container.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is not configured. Pass -SshHost or set BLUESKY_SSH_HOST.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is not configured. Pass -SshUser or set BLUESKY_SSH_USER.' }
    $sshCommand = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $sshCommand) { Stop-Blocked 'OpenSSH client (ssh.exe) was not found on this Windows workstation.' }

    Write-RunLog "SSH target: $($SshUser)@$($SshHost):$SshPort"
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog 'Checking remote container, repository, .NET SDK, and database environment...'

    # Report only whether required variables exist. Never print their values.
    $remoteInnerScript = @'
set -eu
cd __REMOTE_REPO_PATH__
branch="$(git branch --show-current 2>/dev/null || echo unavailable)"
echo "__META_BRANCH__=$branch"
if [ "$branch" != "feature/mvp1-database-foundation" ]; then
    echo "Runner requires branch feature/mvp1-database-foundation."
    exit 21
fi
echo "__META_COMMIT__=$(git rev-parse HEAD 2>/dev/null || echo unavailable)"
echo "__META_DOTNET__=$(dotnet --version)"
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if printenv "$name" >/dev/null 2>&1; then
        echo "__DB_ENV_"$name"__=SET"
    else
        echo "__DB_ENV_"$name"__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj --configuration Release
'@
    $remoteInnerScript = $remoteInnerScript.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath)
$remoteInnerScript = $remoteInnerScript.Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $remoteCommand)

    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
        if ($line -match '^__META_BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__META_COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__META_DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
) { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -match '^__META_DB__=(.*)
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
)][string]$RemoteRepoPath = '/workspace',
    [ValidatePattern('^[A-Za-z0-9_]+)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$runnerId = 'runner-asset-listing-service-integrity'
$scenarioIds = @('AST-LIST-001', 'AST-LIST-002', 'AST-LIST-003', 'AST-LIST-004', 'AST-LIST-005', 'AST-LIST-006')
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'BackendTests/results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = 'unknown'; Commit = 'unknown'; DotNet = 'unknown' }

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
    param([string]$Message)
    Write-RunLog -Level 'BLOCKED' -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog 'Purpose: execute AST-LIST-001 through AST-LIST-006 in the remote backend container.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is not configured. Pass -SshHost or set BLUESKY_SSH_HOST.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is not configured. Pass -SshUser or set BLUESKY_SSH_USER.' }
    $sshCommand = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $sshCommand) { Stop-Blocked 'OpenSSH client (ssh.exe) was not found on this Windows workstation.' }

    Write-RunLog "SSH target: $($SshUser)@$($SshHost):$SshPort"
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog 'Checking remote container, repository, .NET SDK, and database environment...'

    # Report only whether required variables exist. Never print their values.
    $remoteInnerScript = @'
set -eu
cd __REMOTE_REPO_PATH__
branch="$(git branch --show-current 2>/dev/null || echo unavailable)"
echo "__META_BRANCH__=$branch"
if [ "$branch" != "feature/mvp1-database-foundation" ]; then
    echo "Runner requires branch feature/mvp1-database-foundation."
    exit 21
fi
echo "__META_COMMIT__=$(git rev-parse HEAD 2>/dev/null || echo unavailable)"
echo "__META_DOTNET__=$(dotnet --version)"
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if printenv "$name" >/dev/null 2>&1; then
        echo "__DB_ENV_"$name"__=SET"
    else
        echo "__DB_ENV_"$name"__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj --configuration Release
'@
    $remoteInnerScript = $remoteInnerScript.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath)
$remoteInnerScript = $remoteInnerScript.Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $remoteCommand)

    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
        if ($line -match '^__META_BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__META_COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__META_DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
)][string]$ExpectedDatabaseName = 'bluesky'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$runnerId = 'runner-asset-listing-service-integrity'
$scenarioIds = @('AST-LIST-001', 'AST-LIST-002', 'AST-LIST-003', 'AST-LIST-004', 'AST-LIST-005', 'AST-LIST-006')
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'BackendTests/results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = 'unknown'; Commit = 'unknown'; DotNet = 'unknown' }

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
    param([string]$Message)
    Write-RunLog -Level 'BLOCKED' -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog 'Purpose: execute AST-LIST-001 through AST-LIST-006 in the remote backend container.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is not configured. Pass -SshHost or set BLUESKY_SSH_HOST.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is not configured. Pass -SshUser or set BLUESKY_SSH_USER.' }
    $sshCommand = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $sshCommand) { Stop-Blocked 'OpenSSH client (ssh.exe) was not found on this Windows workstation.' }

    Write-RunLog "SSH target: $($SshUser)@$($SshHost):$SshPort"
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog 'Checking remote container, repository, .NET SDK, and database environment...'

    # Report only whether required variables exist. Never print their values.
    $remoteInnerScript = @'
set -eu
cd __REMOTE_REPO_PATH__
branch="$(git branch --show-current 2>/dev/null || echo unavailable)"
echo "__META_BRANCH__=$branch"
if [ "$branch" != "feature/mvp1-database-foundation" ]; then
    echo "Runner requires branch feature/mvp1-database-foundation."
    exit 21
fi
echo "__META_COMMIT__=$(git rev-parse HEAD 2>/dev/null || echo unavailable)"
echo "__META_DOTNET__=$(dotnet --version)"
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if printenv "$name" >/dev/null 2>&1; then
        echo "__DB_ENV_"$name"__=SET"
    else
        echo "__DB_ENV_"$name"__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj --configuration Release
'@
    $remoteInnerScript = $remoteInnerScript.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath)
$remoteInnerScript = $remoteInnerScript.Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $remoteCommand)

    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
        if ($line -match '^__META_BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__META_COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__META_DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
) { $metadata.Database = $Matches[1].Trim() }
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
)][string]$RemoteRepoPath = '/workspace',
    [ValidatePattern('^[A-Za-z0-9_]+)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$runnerId = 'runner-asset-listing-service-integrity'
$scenarioIds = @('AST-LIST-001', 'AST-LIST-002', 'AST-LIST-003', 'AST-LIST-004', 'AST-LIST-005', 'AST-LIST-006')
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'BackendTests/results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = 'unknown'; Commit = 'unknown'; DotNet = 'unknown' }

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
    param([string]$Message)
    Write-RunLog -Level 'BLOCKED' -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog 'Purpose: execute AST-LIST-001 through AST-LIST-006 in the remote backend container.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is not configured. Pass -SshHost or set BLUESKY_SSH_HOST.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is not configured. Pass -SshUser or set BLUESKY_SSH_USER.' }
    $sshCommand = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $sshCommand) { Stop-Blocked 'OpenSSH client (ssh.exe) was not found on this Windows workstation.' }

    Write-RunLog "SSH target: $($SshUser)@$($SshHost):$SshPort"
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog 'Checking remote container, repository, .NET SDK, and database environment...'

    # Report only whether required variables exist. Never print their values.
    $remoteInnerScript = @'
set -eu
cd __REMOTE_REPO_PATH__
branch="$(git branch --show-current 2>/dev/null || echo unavailable)"
echo "__META_BRANCH__=$branch"
if [ "$branch" != "feature/mvp1-database-foundation" ]; then
    echo "Runner requires branch feature/mvp1-database-foundation."
    exit 21
fi
echo "__META_COMMIT__=$(git rev-parse HEAD 2>/dev/null || echo unavailable)"
echo "__META_DOTNET__=$(dotnet --version)"
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if printenv "$name" >/dev/null 2>&1; then
        echo "__DB_ENV_"$name"__=SET"
    else
        echo "__DB_ENV_"$name"__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj --configuration Release
'@
    $remoteInnerScript = $remoteInnerScript.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath)
$remoteInnerScript = $remoteInnerScript.Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $remoteCommand)

    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
        if ($line -match '^__META_BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__META_COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__META_DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
)][string]$ExpectedDatabaseName = 'bluesky'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$runnerId = 'runner-asset-listing-service-integrity'
$scenarioIds = @('AST-LIST-001', 'AST-LIST-002', 'AST-LIST-003', 'AST-LIST-004', 'AST-LIST-005', 'AST-LIST-006')
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'BackendTests/results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = 'unknown'; Commit = 'unknown'; DotNet = 'unknown' }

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
    param([string]$Message)
    Write-RunLog -Level 'BLOCKED' -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog 'Purpose: execute AST-LIST-001 through AST-LIST-006 in the remote backend container.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is not configured. Pass -SshHost or set BLUESKY_SSH_HOST.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is not configured. Pass -SshUser or set BLUESKY_SSH_USER.' }
    $sshCommand = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $sshCommand) { Stop-Blocked 'OpenSSH client (ssh.exe) was not found on this Windows workstation.' }

    Write-RunLog "SSH target: $($SshUser)@$($SshHost):$SshPort"
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog 'Checking remote container, repository, .NET SDK, and database environment...'

    # Report only whether required variables exist. Never print their values.
    $remoteInnerScript = @'
set -eu
cd __REMOTE_REPO_PATH__
branch="$(git branch --show-current 2>/dev/null || echo unavailable)"
echo "__META_BRANCH__=$branch"
if [ "$branch" != "feature/mvp1-database-foundation" ]; then
    echo "Runner requires branch feature/mvp1-database-foundation."
    exit 21
fi
echo "__META_COMMIT__=$(git rev-parse HEAD 2>/dev/null || echo unavailable)"
echo "__META_DOTNET__=$(dotnet --version)"
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if printenv "$name" >/dev/null 2>&1; then
        echo "__DB_ENV_"$name"__=SET"
    else
        echo "__DB_ENV_"$name"__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj --configuration Release
'@
    $remoteInnerScript = $remoteInnerScript.Replace('__REMOTE_REPO_PATH__', $RemoteRepoPath)
$remoteInnerScript = $remoteInnerScript.Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $remoteCommand)

    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
        if ($line -match '^__META_BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__META_COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__META_DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -eq '__RUN_STARTED__=true') { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{ Id = $Matches[1]; Status = $Matches[2]; Description = $Matches[3] }
        }
        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]; TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]; TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked 'The harness did not start because one or more DB_* environment variables are missing in the backend container.' }
    if (-not $executionStarted -and $remoteExitCode -ne 0) { Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Remote exit code: $remoteExitCode." }

    Write-RunLog 'Scenario results:'
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        } else {
            Write-RunLog -Level 'WARN' -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasValidSummary = $null -ne $summary
    $hasExpectedRows = (
        $scenarioResults.Count -eq 6 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if (-not $hasValidSummary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = 'INVALID'
            Write-RunLog -Level 'WARN' -Message 'The process exited successfully but did not produce all twelve unique scenario rows and a valid TOTAL summary.'
        } else {
            $finalStatus = 'FAIL'
            Write-RunLog -Level 'FAIL' -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif ($summary.Passed -ne 6 -or $summary.Failed -ne 0 -or $summary.TotalForPass -ne 6 -or $summary.TotalForFail -ne 6 -or $remoteExitCode -ne 0 -or @($scenarioResults | Where-Object { $_.Status -eq 'FAIL' }).Count -gt 0) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness summary: {0}/6 PASS; {1}/6 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All six AST-LIST scenarios passed and the harness returned exit code 0.'
    }
}
catch {
    if ($finalStatus -ne 'FAIL' -and $finalStatus -ne 'INVALID') {
        $finalStatus = if ($executionStarted) { 'FAIL' } else { 'BLOCKED' }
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
    Write-Host 'ASSET UPDATE SERVICE INTEGRATION TEST SUMMARY' -ForegroundColor Cyan
    Write-Host ('Runner:  {0}' -f $runnerId)
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -eq 'FAIL' -or $finalStatus -eq 'INVALID') { 'Red' } else { 'Yellow' }
    Write-Host ('Status:  {0}' -f $finalStatus) -ForegroundColor $statusColor
    Write-Host ('Scenarios: {0}/6 reported' -f $scenarioResults.Count)
    Write-Host ('Remote exit code: {0}' -f $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode }))
    Write-Host ('Log: {0}' -f $logPath)
}
switch ($finalStatus) {
    'PASS' { exit 0 }
    'FAIL' { exit 1 }
    'BLOCKED' { exit 2 }
    'INVALID' { exit 3 }
    default { exit 3 }
}
