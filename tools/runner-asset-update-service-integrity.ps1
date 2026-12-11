[CmdletBinding()]
param(
    [string]$SshHost = $(if ($env:BLUESKY_SSH_HOST) { $env:BLUESKY_SSH_HOST } else { "172.27.98.92" }),
    [string]$SshUser = $(if ($env:BLUESKY_SSH_USER) { $env:BLUESKY_SSH_USER } else { "sysadmin" }),
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ContainerName = "bluesky_backend",
    [ValidatePattern('^[A-Za-z0-9_./-]+)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-update-service-integrity"
$scenarioIds = @(
    "AST-UPD-SVC-001", "AST-UPD-SVC-002", "AST-UPD-SVC-003",
    "AST-UPD-SVC-004", "AST-UPD-SVC-005", "AST-UPD-SVC-006",
    "AST-UPD-SVC-007", "AST-UPD-SVC-008", "AST-UPD-SVC-009",
    "AST-UPD-SVC-010", "AST-UPD-SVC-011", "AST-UPD-SVC-012",
    "AST-UPD-DB-001", "AST-UPD-DB-002"
)
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$resultsDirectory = Join-Path $PSScriptRoot "asset/results"
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = "unknown"; Commit = "unknown"; DotNet = "unknown"; Database = "unknown" }

function Write-RunLog {
    param(
        [Parameter(Mandatory)][string]$Message,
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

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: execute 12 asset-update service tests and 2 status-history database tests."
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked "SSH host is not configured." }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked "SSH user is not configured." }

    $sshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $sshCommand) { $sshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $sshCommand) { Stop-Blocked "OpenSSH client was not found on this Windows workstation." }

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
        echo "__DB_ENV_\${name}__=SET"
    else
        echo "__DB_ENV_\${name}__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj --configuration Release
'@

    $remoteInnerScript = $remoteInnerScript.Replace("__REMOTE_REPO_PATH__", $RemoteRepoPath).Replace("__EXPECTED_DB_NAME__", $ExpectedDatabaseName).Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @(
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-p", "$SshPort",
        "$SshUser@$SshHost",
        $remoteCommand
    )

    Write-RunLog "Checking remote container, branch, .NET SDK, and database environment."
    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE

    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8

        if ($line -match '^__META_BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_DOTNET__=(.*)
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Database: $($metadata.Database)"
    if ($remoteExitCode -eq 22) {
        Stop-Blocked "Database safety check failed. Expected '$ExpectedDatabaseName'; remote container DB_NAME is '$($metadata.Database)'."
    }

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
)][string]$RemoteRepoPath = "/workspace",
    [ValidatePattern('^[A-Za-z0-9_]+)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-update-service-integrity"
$scenarioIds = @(
    "AST-UPD-SVC-001", "AST-UPD-SVC-002", "AST-UPD-SVC-003",
    "AST-UPD-SVC-004", "AST-UPD-SVC-005", "AST-UPD-SVC-006",
    "AST-UPD-SVC-007", "AST-UPD-SVC-008", "AST-UPD-SVC-009",
    "AST-UPD-SVC-010", "AST-UPD-SVC-011", "AST-UPD-SVC-012",
    "AST-UPD-DB-001", "AST-UPD-DB-002"
)
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$resultsDirectory = Join-Path $PSScriptRoot "asset/results"
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = "unknown"; Commit = "unknown"; DotNet = "unknown" }

function Write-RunLog {
    param(
        [Parameter(Mandatory)][string]$Message,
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

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: execute 12 asset-update service tests and 2 status-history database tests."
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked "SSH host is not configured." }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked "SSH user is not configured." }

    $sshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $sshCommand) { $sshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $sshCommand) { Stop-Blocked "OpenSSH client was not found on this Windows workstation." }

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
        echo "__DB_ENV_\${name}__=SET"
    else
        echo "__DB_ENV_\${name}__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj --configuration Release
'@

    $remoteInnerScript = $remoteInnerScript.Replace("__REMOTE_REPO_PATH__", $RemoteRepoPath).Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @(
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-p", "$SshPort",
        "$SshUser@$SshHost",
        $remoteCommand
    )

    Write-RunLog "Checking remote container, branch, .NET SDK, and database environment."
    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE

    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8

        if ($line -match '^__META_BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
)][string]$ExpectedDatabaseName = "bluesky"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-update-service-integrity"
$scenarioIds = @(
    "AST-UPD-SVC-001", "AST-UPD-SVC-002", "AST-UPD-SVC-003",
    "AST-UPD-SVC-004", "AST-UPD-SVC-005", "AST-UPD-SVC-006",
    "AST-UPD-SVC-007", "AST-UPD-SVC-008", "AST-UPD-SVC-009",
    "AST-UPD-SVC-010", "AST-UPD-SVC-011", "AST-UPD-SVC-012",
    "AST-UPD-DB-001", "AST-UPD-DB-002"
)
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$resultsDirectory = Join-Path $PSScriptRoot "asset/results"
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = "unknown"; Commit = "unknown"; DotNet = "unknown" }

function Write-RunLog {
    param(
        [Parameter(Mandatory)][string]$Message,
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

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: execute 12 asset-update service tests and 2 status-history database tests."
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked "SSH host is not configured." }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked "SSH user is not configured." }

    $sshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $sshCommand) { $sshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $sshCommand) { Stop-Blocked "OpenSSH client was not found on this Windows workstation." }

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
        echo "__DB_ENV_\${name}__=SET"
    else
        echo "__DB_ENV_\${name}__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj --configuration Release
'@

    $remoteInnerScript = $remoteInnerScript.Replace("__REMOTE_REPO_PATH__", $RemoteRepoPath).Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @(
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-p", "$SshPort",
        "$SshUser@$SshHost",
        $remoteCommand
    )

    Write-RunLog "Checking remote container, branch, .NET SDK, and database environment."
    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE

    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8

        if ($line -match '^__META_BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
) {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_DB__=(.*)
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
)][string]$RemoteRepoPath = "/workspace",
    [ValidatePattern('^[A-Za-z0-9_]+)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-update-service-integrity"
$scenarioIds = @(
    "AST-UPD-SVC-001", "AST-UPD-SVC-002", "AST-UPD-SVC-003",
    "AST-UPD-SVC-004", "AST-UPD-SVC-005", "AST-UPD-SVC-006",
    "AST-UPD-SVC-007", "AST-UPD-SVC-008", "AST-UPD-SVC-009",
    "AST-UPD-SVC-010", "AST-UPD-SVC-011", "AST-UPD-SVC-012",
    "AST-UPD-DB-001", "AST-UPD-DB-002"
)
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$resultsDirectory = Join-Path $PSScriptRoot "asset/results"
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = "unknown"; Commit = "unknown"; DotNet = "unknown" }

function Write-RunLog {
    param(
        [Parameter(Mandatory)][string]$Message,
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

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: execute 12 asset-update service tests and 2 status-history database tests."
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked "SSH host is not configured." }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked "SSH user is not configured." }

    $sshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $sshCommand) { $sshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $sshCommand) { Stop-Blocked "OpenSSH client was not found on this Windows workstation." }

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
        echo "__DB_ENV_\${name}__=SET"
    else
        echo "__DB_ENV_\${name}__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj --configuration Release
'@

    $remoteInnerScript = $remoteInnerScript.Replace("__REMOTE_REPO_PATH__", $RemoteRepoPath).Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @(
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-p", "$SshPort",
        "$SshUser@$SshHost",
        $remoteCommand
    )

    Write-RunLog "Checking remote container, branch, .NET SDK, and database environment."
    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE

    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8

        if ($line -match '^__META_BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
)][string]$ExpectedDatabaseName = "bluesky"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-update-service-integrity"
$scenarioIds = @(
    "AST-UPD-SVC-001", "AST-UPD-SVC-002", "AST-UPD-SVC-003",
    "AST-UPD-SVC-004", "AST-UPD-SVC-005", "AST-UPD-SVC-006",
    "AST-UPD-SVC-007", "AST-UPD-SVC-008", "AST-UPD-SVC-009",
    "AST-UPD-SVC-010", "AST-UPD-SVC-011", "AST-UPD-SVC-012",
    "AST-UPD-DB-001", "AST-UPD-DB-002"
)
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$resultsDirectory = Join-Path $PSScriptRoot "asset/results"
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = "unknown"; Commit = "unknown"; DotNet = "unknown" }

function Write-RunLog {
    param(
        [Parameter(Mandatory)][string]$Message,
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

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: execute 12 asset-update service tests and 2 status-history database tests."
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked "SSH host is not configured." }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked "SSH user is not configured." }

    $sshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $sshCommand) { $sshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $sshCommand) { Stop-Blocked "OpenSSH client was not found on this Windows workstation." }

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
        echo "__DB_ENV_\${name}__=SET"
    else
        echo "__DB_ENV_\${name}__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj --configuration Release
'@

    $remoteInnerScript = $remoteInnerScript.Replace("__REMOTE_REPO_PATH__", $RemoteRepoPath).Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @(
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-p", "$SshPort",
        "$SshUser@$SshHost",
        $remoteCommand
    )

    Write-RunLog "Checking remote container, branch, .NET SDK, and database environment."
    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE

    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8

        if ($line -match '^__META_BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
) {
            $metadata.Database = $Matches[1].Trim()
        }
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
)][string]$RemoteRepoPath = "/workspace",
    [ValidatePattern('^[A-Za-z0-9_]+)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-update-service-integrity"
$scenarioIds = @(
    "AST-UPD-SVC-001", "AST-UPD-SVC-002", "AST-UPD-SVC-003",
    "AST-UPD-SVC-004", "AST-UPD-SVC-005", "AST-UPD-SVC-006",
    "AST-UPD-SVC-007", "AST-UPD-SVC-008", "AST-UPD-SVC-009",
    "AST-UPD-SVC-010", "AST-UPD-SVC-011", "AST-UPD-SVC-012",
    "AST-UPD-DB-001", "AST-UPD-DB-002"
)
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$resultsDirectory = Join-Path $PSScriptRoot "asset/results"
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = "unknown"; Commit = "unknown"; DotNet = "unknown" }

function Write-RunLog {
    param(
        [Parameter(Mandatory)][string]$Message,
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

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: execute 12 asset-update service tests and 2 status-history database tests."
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked "SSH host is not configured." }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked "SSH user is not configured." }

    $sshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $sshCommand) { $sshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $sshCommand) { Stop-Blocked "OpenSSH client was not found on this Windows workstation." }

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
        echo "__DB_ENV_\${name}__=SET"
    else
        echo "__DB_ENV_\${name}__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj --configuration Release
'@

    $remoteInnerScript = $remoteInnerScript.Replace("__REMOTE_REPO_PATH__", $RemoteRepoPath).Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @(
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-p", "$SshPort",
        "$SshUser@$SshHost",
        $remoteCommand
    )

    Write-RunLog "Checking remote container, branch, .NET SDK, and database environment."
    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE

    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8

        if ($line -match '^__META_BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
)][string]$ExpectedDatabaseName = "bluesky"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-update-service-integrity"
$scenarioIds = @(
    "AST-UPD-SVC-001", "AST-UPD-SVC-002", "AST-UPD-SVC-003",
    "AST-UPD-SVC-004", "AST-UPD-SVC-005", "AST-UPD-SVC-006",
    "AST-UPD-SVC-007", "AST-UPD-SVC-008", "AST-UPD-SVC-009",
    "AST-UPD-SVC-010", "AST-UPD-SVC-011", "AST-UPD-SVC-012",
    "AST-UPD-DB-001", "AST-UPD-DB-002"
)
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$resultsDirectory = Join-Path $PSScriptRoot "asset/results"
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$metadata = @{ Branch = "unknown"; Commit = "unknown"; DotNet = "unknown" }

function Write-RunLog {
    param(
        [Parameter(Mandatory)][string]$Message,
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

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: execute 12 asset-update service tests and 2 status-history database tests."
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Local log: $logPath"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked "SSH host is not configured." }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked "SSH user is not configured." }

    $sshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $sshCommand) { $sshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $sshCommand) { Stop-Blocked "OpenSSH client was not found on this Windows workstation." }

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
        echo "__DB_ENV_\${name}__=SET"
    else
        echo "__DB_ENV_\${name}__=MISSING"
        missing=1
    fi
done
if [ "$missing" -ne 0 ]; then
    echo "Required DB environment variables are missing in the backend container."
    exit 20
fi
echo "__RUN_STARTED__=true"
dotnet run --project tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj --configuration Release
'@

    $remoteInnerScript = $remoteInnerScript.Replace("__REMOTE_REPO_PATH__", $RemoteRepoPath).Trim()
    $remoteCommand = "docker inspect --format '{{.State.Running}}' $ContainerName | grep -qx true && docker exec $ContainerName sh -lc '$remoteInnerScript'"
    $sshArguments = @(
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-p", "$SshPort",
        "$SshUser@$SshHost",
        $remoteCommand
    )

    Write-RunLog "Checking remote container, branch, .NET SDK, and database environment."
    $remoteOutput = @(& $sshCommand.Source @sshArguments 2>&1)
    $remoteExitCode = $LASTEXITCODE

    foreach ($item in $remoteOutput) {
        $line = $item.ToString()
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8

        if ($line -match '^__META_BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__META_DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__RUN_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summary = [pscustomobject]@{
                Passed = [int]$Matches[1]
                TotalForPass = [int]$Matches[2]
                Failed = [int]$Matches[3]
                TotalForFail = [int]$Matches[4]
            }
        }
    }

    Write-RunLog "Remote branch: $($metadata.Branch)"
    Write-RunLog "Remote commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "The harness did not start because one or more DB_* variables are missing in the backend container."
    }
    if (-not $executionStarted -and $remoteExitCode -ne 0) {
        Stop-Blocked "Remote preflight failed (SSH, Docker, container, repository, or SDK). Exit code: $remoteExitCode."
    }
    if (-not $executionStarted) {
        Stop-Blocked "The remote process returned without confirming that the test harness started."
    }

    Write-RunLog "Scenario results:"
    foreach ($scenarioId in $scenarioIds) {
        $matchesForId = @($scenarioResults | Where-Object { $_.Id -eq $scenarioId })
        if ($matchesForId.Count -eq 1) {
            $result = $matchesForId[0]
            $level = if ($result.Status -eq "PASS") { "PASS" } else { "FAIL" }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $result.Id, $result.Status, $result.Description)
        }
        else {
            Write-RunLog -Level "WARN" -Message "$scenarioId did not produce exactly one verifiable result row."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object -Property Id | Where-Object { $_.Count -gt 1 })
    $hasExpectedRows = (
        $scenarioResults.Count -eq 14 -and
        $duplicateIds.Count -eq 0 -and
        @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds }).Count -eq 0
    )

    if ($null -eq $summary -or -not $hasExpectedRows) {
        if ($remoteExitCode -eq 0) {
            $finalStatus = "INVALID"
            Write-RunLog -Level "WARN" -Message "The process exited successfully but did not produce all fourteen unique scenario rows and a valid TOTAL summary."
        }
        else {
            $finalStatus = "FAIL"
            Write-RunLog -Level "FAIL" -Message "The remote harness failed before producing a complete, verifiable summary. Exit code: $remoteExitCode."
        }
    }
    elseif (
        $summary.Passed -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForPass -ne 14 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0 -or
        @($scenarioResults | Where-Object { $_.Status -eq "FAIL" }).Count -gt 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message ("Harness summary: {0}/14 PASS; {1}/14 FAIL; process exit code {2}." -f $summary.Passed, $summary.Failed, $remoteExitCode)
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed and the harness returned exit code 0."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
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

    Write-Host ""
    Write-Host "ASSET UPDATE SERVICE / DATABASE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    Write-Host "Status: $finalStatus"
    Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
    Write-Host "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
    Write-Host "Log: $logPath"
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
