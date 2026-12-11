[CmdletBinding()]
param(
    [string]$SshHost = $(if ($env:BLUESKY_SSH_HOST) { $env:BLUESKY_SSH_HOST } else { "172.27.98.92" }),
    [string]$SshUser = $(if ($env:BLUESKY_SSH_USER) { $env:BLUESKY_SSH_USER } else { "sysadmin" }),
    [int]$SshPort = 22,
    [string]$ContainerName = "bluesky_backend",
    [string]$RemoteRepoPath = "/workspace",
    [string]$ExpectedDatabaseName = "bluesky"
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
$metadata = @{ Branch = "unknown"; Commit = "unknown"; DotNet = "unknown"; Database = "unknown" }

function Write-RunLog {
    param([string]$Message, [string]$Level = "INFO")
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz"), $Level, $Message
    Write-Host $line
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}
function Stop-Blocked {
    param([string]$Message)
    Write-RunLog -Level "BLOCKED" -Message $Message
    throw [System.InvalidOperationException]::new($Message)
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: run 12 asset-update and 2 asset-status-history database scenarios."
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Container: $ContainerName; repository: $RemoteRepoPath"

    if ([string]::IsNullOrWhiteSpace($SshHost) -or [string]::IsNullOrWhiteSpace($SshUser)) {
        Stop-Blocked "SSH host/user is not configured."
    }
    $ssh = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $ssh) { $ssh = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $ssh) { Stop-Blocked "OpenSSH client was not found." }

    $remoteScript = @'
set -eu
cd "__REPO_PATH__"

# Report environment metadata before any guard can stop the run.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    branch="$(git branch --show-current 2>/dev/null || true)"
    commit="$(git rev-parse HEAD 2>/dev/null || true)"
    if [ -z "$branch" ]; then branch="DETACHED"; fi
else
    branch="NOT_A_GIT_WORKTREE"
    commit="unknown"
fi

db_name="$(printenv DB_NAME 2>/dev/null || true)"
if command -v dotnet >/dev/null 2>&1; then
    dotnet_version="$(dotnet --version 2>&1 || true)"
else
    dotnet_version="NOT_INSTALLED"
fi

echo "__BRANCH__=$branch"
echo "__COMMIT__=$commit"
echo "__DB_NAME__=$db_name"
echo "__DOTNET__=$dotnet_version"

if [ "$branch" != "feature/mvp1-database-foundation" ]; then
    echo "Expected feature/mvp1-database-foundation branch."
    exit 21
fi
if [ "$db_name" != "__EXPECTED_DATABASE__" ]; then
    echo "Wrong database; expected __EXPECTED_DATABASE__."
    exit 22
fi
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if ! printenv "$name" >/dev/null 2>&1; then
        echo "Missing required DB environment variable: $name"
        exit 20
    fi
done
if ! command -v dotnet >/dev/null 2>&1; then
    echo ".NET SDK/runtime command was not found inside the backend container."
    exit 24
fi

echo "__TESTS_STARTED__=true"
dotnet run --project tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj --configuration Release
'@
$remoteScript = $remoteScript.Replace("__REPO_PATH__", $RemoteRepoPath).Replace("__EXPECTED_DATABASE__", $ExpectedDatabaseName).Trim()

# Base64 transport avoids nested-shell quoting of the multiline script over SSH.
$encodedScript = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($remoteScript))
$remoteCommand = @'
docker_bin="$(command -v docker 2>/dev/null || true)"
echo "__DOCKER_BIN__=$docker_bin"
if [ -z "$docker_bin" ]; then
    echo "Docker CLI is not available in the SSH user's PATH."
    exit 33
fi

docker_version="$(docker --version 2>&1 || true)"
docker_context="$(docker context show 2>&1 || true)"
echo "__DOCKER_VERSION__=$docker_version"
echo "__DOCKER_CONTEXT__=$docker_context"

if container_state="$(docker inspect --format '{{.State.Running}}' "__CONTAINER__" 2>&1)"; then
    echo "__DOCKER_INSPECT_EXIT__=0"
    echo "__CONTAINER_STATE__=$container_state"
else
    inspect_exit=$?
    echo "__DOCKER_INSPECT_EXIT__=$inspect_exit"
    echo "__DOCKER_INSPECT_OUTPUT__=$container_state"
    docker_ps="$(docker ps --filter "name=^/__CONTAINER__$" --format '{{.Names}}' 2>&1 || true)"
    echo "__DOCKER_PS_MATCH__=$docker_ps"
    docker_info_error="$(docker info --format '{{.ServerVersion}}' 2>&1 || true)"
    echo "__DOCKER_SERVER_VERSION__=$docker_info_error"
    exit 30
fi

if [ "$container_state" != "true" ]; then
    echo "__CONTAINER_STATE__=$container_state"
    exit 31
fi
script_file="/tmp/asset-update-runner-$$.sh"
if ! printf '%s' '__ENCODED_SCRIPT__' | base64 -d > "$script_file"; then
    echo "Could not decode remote test script."
    rm -f "$script_file"
    exit 32
fi
if docker exec -i "__CONTAINER__" sh < "$script_file"; then
    result=0
else
    result=$?
fi
rm -f "$script_file"
exit "$result"
'@
$remoteCommand = $remoteCommand.Replace("__CONTAINER__", $ContainerName).Replace("__ENCODED_SCRIPT__", $encodedScript).Trim()

# Encode the complete SSH-side script too. This prevents the remote login shell
# from reparsing embedded Docker format strings and nested quotes as shell syntax.
$encodedRemoteCommand = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($remoteCommand))
$sshCommand = "printf '%s' '$encodedRemoteCommand' | base64 -d | bash"
    $sshArgs = @("-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-p", "$SshPort", "$SshUser@$SshHost", $sshCommand)

    $output = @(& $ssh.Source @sshArgs 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($item in $output) {
        $line = $item.ToString()
        Write-RunLog -Level "REMOTE" -Message $line
        if ($line -match '^__BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
        elseif ($line -match '^__DB_NAME__=(.*)$') { $metadata.Database = $Matches[1].Trim() }
        elseif ($line -match '^__DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -eq "__TESTS_STARTED__=true") { $executionStarted = $true }
        elseif ($line -match '^\s*(AST-UPD-(?:SVC|DB)-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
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
    Write-RunLog "Database: $($metadata.Database)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    if ($remoteExitCode -eq 20) { Stop-Blocked "Remote container is missing required DB_* variables." }
    if ($remoteExitCode -eq 21) { Stop-Blocked "Remote repository is not on feature/mvp1-database-foundation (reported branch: '$($metadata.Branch)')." }
    if ($remoteExitCode -eq 22) { Stop-Blocked "Expected database '$ExpectedDatabaseName'; remote container uses '$($metadata.Database)'." }
    if ($remoteExitCode -eq 24) { Stop-Blocked "The .NET SDK/runtime command is not available inside the backend container." }
    if ($remoteExitCode -eq 30) { Stop-Blocked "Docker inspection failed on the SSH host; review the REMOTE diagnostic above." }
    if ($remoteExitCode -eq 31) { Stop-Blocked "Backend container '$ContainerName' is not running on the SSH host." }
    if ($remoteExitCode -eq 32) { Stop-Blocked "Could not decode the remote test script on the SSH host." }
    if ($remoteExitCode -eq 33) { Stop-Blocked "Docker CLI is not available in the SSH user's PATH." }
    if (-not $executionStarted) { Stop-Blocked "Remote test harness did not confirm startup (exit code $remoteExitCode)." }

    foreach ($id in $scenarioIds) {
        $found = @($scenarioResults | Where-Object { $_.Id -eq $id })
        if ($found.Count -eq 1) {
            Write-RunLog -Level $found[0].Status -Message "$($found[0].Id) $($found[0].Status) $($found[0].Description)"
        } else {
            Write-RunLog -Level "WARN" -Message "$id did not produce exactly one result row."
        }
    }
    $duplicates = @($scenarioResults | Group-Object Id | Where-Object { $_.Count -gt 1 })
    $unexpected = @($scenarioResults | Where-Object { $_.Id -notin $scenarioIds })
    $complete = $scenarioResults.Count -eq 14 -and $duplicates.Count -eq 0 -and $unexpected.Count -eq 0
    if (-not $complete -or $null -eq $summary) {
        $finalStatus = "INVALID"
        Write-RunLog -Level "FAIL" -Message "Expected fourteen unique scenario rows plus a TOTAL summary."
    }
    elseif ($summary.Passed -ne 14 -or $summary.TotalForPass -ne 14 -or $summary.Failed -ne 0 -or $summary.TotalForFail -ne 14 -or $remoteExitCode -ne 0) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message "Summary was $($summary.Passed)/14 PASS and $($summary.Failed)/14 FAIL; exit code $remoteExitCode."
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All fourteen AST-UPD scenarios passed."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "INVALID")) {
        $finalStatus = if ($executionStarted) { "FAIL" } else { "BLOCKED" }
    }
    Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
}
finally {
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog "Completed: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz'))"
        Write-RunLog "Final status: $finalStatus"
        Write-RunLog "Remote exit code: $remoteExitCode"
        Write-RunLog "Evidence log: $logPath"
    }
}
Write-Host ""
Write-Host "ASSET UPDATE SERVICE / STATUS HISTORY TEST SUMMARY" -ForegroundColor Cyan
Write-Host "Status: $finalStatus"
Write-Host "Scenarios reported: $($scenarioResults.Count)/14"
Write-Host "Log: $logPath"
switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
