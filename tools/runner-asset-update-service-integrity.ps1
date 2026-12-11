[CmdletBinding()]
param(
    [string]$SshHost = $(if ($env:BLUESKY_SSH_HOST) { $env:BLUESKY_SSH_HOST } else { "172.27.98.92" }),
    [string]$SshUser = $(if ($env:BLUESKY_SSH_USER) { $env:BLUESKY_SSH_USER } else { "sysadmin" }),
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ContainerName = "bluesky_backend",
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$DatabaseContainerName = "bluesky_postgres",
    [string]$RemoteRepoPath = "/workspace",
    [string]$ExpectedDatabaseName = "bluesky",
    [ValidatePattern("^[A-Za-z0-9_./-]+$")][string]$ExpectedBranch = "feature/mvp1-database-foundation"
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
$script:SshCommand = $null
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

function ConvertTo-RemoteBase64 {
    param([Parameter(Mandatory)][string]$Text)
    $cr = [string][char]13
    $lf = [string][char]10
    $linuxText = $Text.Replace($cr + $lf, $lf).Replace($cr, $lf)
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($linuxText))
}

function Invoke-RemoteCommand {
    param(
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string]$Description
    )

    Write-RunLog "Remote operation: $Description"
    $output = @(& $script:SshCommand.Source -o BatchMode=yes -o ConnectTimeout=10 -p "$SshPort" "$SshUser@$SshHost" $Command 2>&1)
    $exitCode = $LASTEXITCODE
    $outputLines = @($output | ForEach-Object { $_.ToString() })

    foreach ($line in $outputLines) {
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
    }

    return [pscustomobject]@{
        Output = $outputLines
        ExitCode = $exitCode
    }
}

try {
    New-Item -ItemType Directory -Path $resultsDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null
    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Purpose: run 12 asset-update and 2 asset-status-history database scenarios."
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Backend container: $ContainerName"
    Write-RunLog "PostgreSQL container: $DatabaseContainerName"
    Write-RunLog "Expected branch: $ExpectedBranch"
    Write-RunLog "Expected database: $ExpectedDatabaseName"

    if ([string]::IsNullOrWhiteSpace($SshHost) -or [string]::IsNullOrWhiteSpace($SshUser)) {
        Stop-Blocked "SSH host/user is not configured."
    }

    $script:SshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $script:SshCommand) {
        $script:SshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue
    }
    if (-not $script:SshCommand) {
        Stop-Blocked "OpenSSH client was not found on this Windows workstation."
    }

    # Use the same direct SSH command pattern as runner-asset-listing-api.ps1.
    # Container inspection is a separate, simple remote command.
    foreach ($container in @($ContainerName, $DatabaseContainerName)) {
        $state = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$container'" -Description "Check container '$container'"
        if ($state.ExitCode -ne 0 -or ($state.Output -join "").Trim() -ne "true") {
            $details = ($state.Output -join " ").Trim()
            Stop-Blocked "Required container '$container' is not running or cannot be inspected (remote exit $($state.ExitCode)). $details"
        }
    }

    # Verify the branch from the Docker /workspace bind-mount source, matching
    # runner-asset-listing-api.ps1. This avoids requiring Git inside the SDK container.
    $hostGitCommand = 'mount_source=$(docker inspect --format ''{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}'' "' + $ContainerName + '"); ' +
        'if [ -z "$mount_source" ]; then echo "No Docker /workspace mount found."; exit 23; fi; ' +
        'if ! git -C "$mount_source" rev-parse --is-inside-work-tree >/dev/null 2>&1; then echo "Docker /workspace source is not a Git working tree."; exit 23; fi; ' +
        'branch=$(git -C "$mount_source" branch --show-current); commit=$(git -C "$mount_source" rev-parse HEAD); ' +
        'echo "__BRANCH__=$branch"; echo "__COMMIT__=$commit"; ' +
        '[ "$branch" = "' + $ExpectedBranch + '" ] || { echo "Unexpected source branch."; exit 21; }'

    $gitResult = Invoke-RemoteCommand -Command $hostGitCommand -Description "Verify Docker /workspace source branch and commit"
    foreach ($line in $gitResult.Output) {
        Write-RunLog -Level "REMOTE" -Message $line
        if ($line -match '^__BRANCH__=(.*)
for name in DB_HOST DB_NAME DB_USER DB_PASSWORD; do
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

    $remoteScript = $remoteScript.Replace("__REPO_PATH__", $RemoteRepoPath)
        $remoteScript = $remoteScript.Replace("__EXPECTED_DATABASE__", $ExpectedDatabaseName)
    $encodedScript = ConvertTo-RemoteBase64 -Text $remoteScript

    $dockerCommand = "printf '%s' '$encodedScript' | base64 -d | docker exec -i '$ContainerName' sh"
    $testRun = Invoke-RemoteCommand -Command $dockerCommand -Description "Run asset update/lifecycle test harness inside '$ContainerName'"

    $remoteExitCode = $testRun.ExitCode
    foreach ($line in $testRun.Output) {
        Write-RunLog -Level "REMOTE" -Message $line

        if ($line -match '^__BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__DB_NAME__=(.*)$') {
            $metadata.Database = $Matches[1].Trim()
        }
        elseif ($line -match '^__DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__TESTS_STARTED__=true") {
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
    Write-RunLog "Database: $($metadata.Database)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "Backend container is missing one or more required DB_* variables."
    }
    if ($remoteExitCode -eq 21) {
        Stop-Blocked "Remote source branch does not match '$ExpectedBranch'."
    }
    if ($remoteExitCode -eq 22) {
        Stop-Blocked "Expected database '$ExpectedDatabaseName'; backend container uses '$($metadata.Database)'."
    }
    if ($remoteExitCode -eq 24) {
        Stop-Blocked ".NET SDK/runtime command is not available inside '$ContainerName'."
    }
    if (-not $executionStarted) {
        $details = $testRun.Output -join " "
        Stop-Blocked "Remote test harness did not confirm startup (exit code $remoteExitCode). $details"
    }

    foreach ($id in $scenarioIds) {
        $found = @($scenarioResults | Where-Object { $_.Id -eq $id })
        if ($found.Count -eq 1) {
            Write-RunLog -Level $found[0].Status -Message "$($found[0].Id) $($found[0].Status) $($found[0].Description)"
        }
        else {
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
    elseif (
        $summary.Passed -ne 14 -or
        $summary.TotalForPass -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0
    ) {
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
) { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__COMMIT__=(.*)
for name in DB_HOST DB_NAME DB_USER DB_PASSWORD; do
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

    $remoteScript = $remoteScript.Replace("__REPO_PATH__", $RemoteRepoPath)
    $remoteScript = $remoteScript.Replace("__EXPECTED_BRANCH__", $ExpectedBranch)
    $remoteScript = $remoteScript.Replace("__EXPECTED_DATABASE__", $ExpectedDatabaseName)
    $encodedScript = ConvertTo-RemoteBase64 -Text $remoteScript

    $dockerCommand = "printf '%s' '$encodedScript' | base64 -d | docker exec -i '$ContainerName' sh"
    $testRun = Invoke-RemoteCommand -Command $dockerCommand -Description "Run asset update/lifecycle test harness inside '$ContainerName'"

    $remoteExitCode = $testRun.ExitCode
    foreach ($line in $testRun.Output) {
        Write-RunLog -Level "REMOTE" -Message $line

        if ($line -match '^__BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__DB_NAME__=(.*)$') {
            $metadata.Database = $Matches[1].Trim()
        }
        elseif ($line -match '^__DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__TESTS_STARTED__=true") {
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
    Write-RunLog "Database: $($metadata.Database)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "Backend container is missing one or more required DB_* variables."
    }
    if ($remoteExitCode -eq 21) {
        Stop-Blocked "Backend container repository is not on '$ExpectedBranch' (reported branch: '$($metadata.Branch)')."
    }
    if ($remoteExitCode -eq 22) {
        Stop-Blocked "Expected database '$ExpectedDatabaseName'; backend container uses '$($metadata.Database)'."
    }
    if ($remoteExitCode -eq 24) {
        Stop-Blocked ".NET SDK/runtime command is not available inside '$ContainerName'."
    }
    if (-not $executionStarted) {
        $details = $testRun.Output -join " "
        Stop-Blocked "Remote test harness did not confirm startup (exit code $remoteExitCode). $details"
    }

    foreach ($id in $scenarioIds) {
        $found = @($scenarioResults | Where-Object { $_.Id -eq $id })
        if ($found.Count -eq 1) {
            Write-RunLog -Level $found[0].Status -Message "$($found[0].Id) $($found[0].Status) $($found[0].Description)"
        }
        else {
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
    elseif (
        $summary.Passed -ne 14 -or
        $summary.TotalForPass -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0
    ) {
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
) { $metadata.Commit = $Matches[1].Trim() }
    }
    if ($gitResult.ExitCode -eq 21) {
        Stop-Blocked "Docker /workspace source is not on '$ExpectedBranch' (reported branch: '$($metadata.Branch)')."
    }
    if ($gitResult.ExitCode -ne 0) {
        Stop-Blocked "Could not verify the Docker /workspace Git source (remote exit $($gitResult.ExitCode)). $($gitResult.Output -join ' ')"
    }

    # Run DB/.NET preflight and the harness inside the backend container.
    # Base64 carries the script as stdin, matching the listing runner's docker-exec pattern.
    $remoteScript = @'
set -eu
cd "__REPO_PATH__"

db_name="$(printenv DB_NAME 2>/dev/null || true)"
if command -v dotnet >/dev/null 2>&1; then
    dotnet_version="$(dotnet --version 2>&1 || true)"
else
    dotnet_version="NOT_INSTALLED"
fi

echo "__DB_NAME__=$db_name"
echo "__DOTNET__=$dotnet_version"

if [ "$db_name" != "__EXPECTED_DATABASE__" ]; then
    echo "Expected database __EXPECTED_DATABASE__."
    exit 22
fi
for name in DB_HOST DB_NAME DB_USER DB_PASSWORD; do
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

    $remoteScript = $remoteScript.Replace("__REPO_PATH__", $RemoteRepoPath)
    $remoteScript = $remoteScript.Replace("__EXPECTED_BRANCH__", $ExpectedBranch)
    $remoteScript = $remoteScript.Replace("__EXPECTED_DATABASE__", $ExpectedDatabaseName)
    $encodedScript = ConvertTo-RemoteBase64 -Text $remoteScript

    $dockerCommand = "printf '%s' '$encodedScript' | base64 -d | docker exec -i '$ContainerName' sh"
    $testRun = Invoke-RemoteCommand -Command $dockerCommand -Description "Run asset update/lifecycle test harness inside '$ContainerName'"

    $remoteExitCode = $testRun.ExitCode
    foreach ($line in $testRun.Output) {
        Write-RunLog -Level "REMOTE" -Message $line

        if ($line -match '^__BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
        elseif ($line -match '^__DB_NAME__=(.*)$') {
            $metadata.Database = $Matches[1].Trim()
        }
        elseif ($line -match '^__DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__TESTS_STARTED__=true") {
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
    Write-RunLog "Database: $($metadata.Database)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"

    if ($remoteExitCode -eq 20) {
        Stop-Blocked "Backend container is missing one or more required DB_* variables."
    }
    if ($remoteExitCode -eq 21) {
        Stop-Blocked "Backend container repository is not on '$ExpectedBranch' (reported branch: '$($metadata.Branch)')."
    }
    if ($remoteExitCode -eq 22) {
        Stop-Blocked "Expected database '$ExpectedDatabaseName'; backend container uses '$($metadata.Database)'."
    }
    if ($remoteExitCode -eq 24) {
        Stop-Blocked ".NET SDK/runtime command is not available inside '$ContainerName'."
    }
    if (-not $executionStarted) {
        $details = $testRun.Output -join " "
        Stop-Blocked "Remote test harness did not confirm startup (exit code $remoteExitCode). $details"
    }

    foreach ($id in $scenarioIds) {
        $found = @($scenarioResults | Where-Object { $_.Id -eq $id })
        if ($found.Count -eq 1) {
            Write-RunLog -Level $found[0].Status -Message "$($found[0].Id) $($found[0].Status) $($found[0].Description)"
        }
        else {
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
    elseif (
        $summary.Passed -ne 14 -or
        $summary.TotalForPass -ne 14 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForFail -ne 14 -or
        $remoteExitCode -ne 0
    ) {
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
