[CmdletBinding()]
param(
    [string]$SshHost = $(if ($env:BLUESKY_SSH_HOST) { $env:BLUESKY_SSH_HOST } else { "172.27.98.92" }),
    [string]$SshUser = $(if ($env:BLUESKY_SSH_USER) { $env:BLUESKY_SSH_USER } else { "sysadmin" }),
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ContainerName = "bluesky_backend",
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$DatabaseContainerName = "bluesky_postgres",
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$RemoteRepoPath = "/workspace",
    [ValidatePattern('^[A-Za-z0-9_]+$')][string]$ExpectedDatabaseName = "bluesky",
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$ExpectedBranch = "feature/mvp1-database-foundation"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-listing-service-integrity"
$scenarioIds = @(
    "AST-LIST-001", "AST-LIST-002", "AST-LIST-003",
    "AST-LIST-004", "AST-LIST-005", "AST-LIST-006",
    "AST-LIST-007", "AST-LIST-008", "AST-LIST-009", "AST-LIST-010"
)
$runId = Get-Date -Format "yyyyMMdd-HHmmss"
$resultsDirectory = Join-Path $PSScriptRoot "asset/results"
$logPath = Join-Path $resultsDirectory "$runnerId-$runId.log"
$script:SshCommand = $null
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteExitCode = $null
$scenarioResults = @()
$summary = $null
$summaryCount = 0
$metadata = @{
    Branch = "unknown"
    Commit = "unknown"
    DotNet = "unknown"
    Database = "unknown"
}

function Write-RunLog {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [string]$Level = "INFO"
    )

    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz"), $Level, $Message
    Write-Host $line

    if (Test-Path -LiteralPath $script:logPath) {
        Add-Content -LiteralPath $script:logPath -Value $line -Encoding UTF8
    }
}

function Stop-Blocked {
    param([Parameter(Mandatory)][string]$Message)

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
    $sshArgs = @(
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-p", "$SshPort",
        "$SshUser@$SshHost",
        $Command
    )
    $output = @(& $script:SshCommand.Source @sshArgs 2>&1)
    $exitCode = $LASTEXITCODE
    $outputLines = @($output | ForEach-Object { $_.ToString() })

    foreach ($line in $outputLines) {
        Write-RunLog -Level "REMOTE" -Message $line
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
    Write-RunLog "Purpose: execute the ten AssetListingService integration scenarios."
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

    # Inspect the backend and database containers independently so a Docker
    # or container-name failure is reported before attempting test execution.
    foreach ($container in @($ContainerName, $DatabaseContainerName)) {
        $state = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$container'" -Description "Check container '$container'"
        if ($state.ExitCode -ne 0 -or ($state.Output -join "").Trim() -ne "true") {
            $details = ($state.Output -join " ").Trim()
            Stop-Blocked "Required container '$container' is not running or cannot be inspected (remote exit $($state.ExitCode)). $details"
        }
    }

    # Read Git metadata from the host-side source of the backend's /workspace
    # bind mount. This avoids requiring Git to be installed in the API image.
    $hostGitCommand = 'mount_source=$(docker inspect --format ''{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}'' "' + $ContainerName + '"); ' +
        'if [ -z "$mount_source" ]; then echo "No Docker /workspace mount found."; exit 23; fi; ' +
        'if ! git -C "$mount_source" rev-parse --is-inside-work-tree >/dev/null 2>&1; then echo "Docker /workspace source is not a Git working tree."; exit 23; fi; ' +
        'branch=$(git -C "$mount_source" branch --show-current); commit=$(git -C "$mount_source" rev-parse HEAD); ' +
        'echo "__BRANCH__=$branch"; echo "__COMMIT__=$commit"; ' +
        '[ "$branch" = "' + $ExpectedBranch + '" ] || { echo "Unexpected source branch."; exit 21; }'

    $gitResult = Invoke-RemoteCommand -Command $hostGitCommand -Description "Verify Docker /workspace source branch and commit"
    foreach ($line in $gitResult.Output) {
        if ($line -match '^__BRANCH__=(.*)$') {
            $metadata.Branch = $Matches[1].Trim()
        }
        elseif ($line -match '^__COMMIT__=(.*)$') {
            $metadata.Commit = $Matches[1].Trim()
        }
    }

    if ($gitResult.ExitCode -eq 21) {
        Stop-Blocked "Docker /workspace source is not on '$ExpectedBranch' (reported branch: '$($metadata.Branch)')."
    }
    if ($gitResult.ExitCode -ne 0) {
        Stop-Blocked "Could not verify the Docker /workspace Git source (remote exit $($gitResult.ExitCode)). $($gitResult.Output -join ' ')"
    }

    # Transport the script as Base64 on stdin. This avoids nested multiline
    # shell quoting and mirrors the proven asset update/API runner pattern.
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

for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    value="$(printenv "$name" 2>/dev/null || true)"
    if [ -z "$value" ]; then
        echo "Missing or empty required DB environment variable: $name"
        exit 20
    fi
done

if ! command -v dotnet >/dev/null 2>&1; then
    echo ".NET SDK/runtime command was not found inside the backend container."
    exit 24
fi

echo "__HARNESS_LAUNCHING__=true"
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj --configuration Release
'@

    $remoteScript = $remoteScript.Replace("__REPO_PATH__", $RemoteRepoPath)
    $remoteScript = $remoteScript.Replace("__EXPECTED_DATABASE__", $ExpectedDatabaseName)
    $encodedScript = ConvertTo-RemoteBase64 -Text $remoteScript
    $dockerCommand = "printf '%s' '$encodedScript' | base64 -d | docker exec -i '$ContainerName' sh"

    $testRun = Invoke-RemoteCommand -Command $dockerCommand -Description "Run asset listing service test harness inside '$ContainerName'"
    $remoteExitCode = $testRun.ExitCode

    foreach ($line in $testRun.Output) {
        if ($line -match '^__DB_NAME__=(.*)$') {
            $metadata.Database = $Matches[1].Trim()
        }
        elseif ($line -match '^__DOTNET__=(.*)$') {
            $metadata.DotNet = $Matches[1].Trim()
        }
        elseif ($line -eq "__TESTS_STARTED__=true") {
            $executionStarted = $true
        }
        elseif ($line -match '^\s*(AST-LIST-\d{3})\s+(PASS|FAIL)\s+(.+?)\s*$') {
            $scenarioResults += [pscustomobject]@{
                Id = $Matches[1]
                Status = $Matches[2]
                Description = $Matches[3]
            }
        }

        if ($line -match 'TOTAL:\s*(\d+)/(\d+)\s+PASS;\s*(\d+)/(\d+)\s+FAIL') {
            $summaryCount++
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
        Stop-Blocked "Docker /workspace source is not on '$ExpectedBranch'."
    }
    if ($remoteExitCode -eq 22) {
        Stop-Blocked "Expected database '$ExpectedDatabaseName'; backend container uses '$($metadata.Database)'."
    }
    if ($remoteExitCode -eq 23) {
        Stop-Blocked "Could not locate a valid Git working tree for the backend /workspace mount."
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
    $complete = $scenarioResults.Count -eq 10 -and $duplicates.Count -eq 0 -and $unexpected.Count -eq 0

    if (-not $complete -or $summaryCount -ne 1 -or $null -eq $summary) {
        $finalStatus = "INVALID"
        Write-RunLog -Level "FAIL" -Message "Expected ten unique scenario rows and exactly one TOTAL summary."
    }
    elseif (
        @($scenarioResults | Where-Object { $_.Status -ne "PASS" }).Count -ne 0 -or
        $summary.Passed -ne 10 -or
        $summary.TotalForPass -ne 10 -or
        $summary.Failed -ne 0 -or
        $summary.TotalForFail -ne 10 -or
        $remoteExitCode -ne 0
    ) {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message "One or more scenario rows or the suite summary failed (summary: $($summary.Passed)/10 PASS, $($summary.Failed)/10 FAIL; exit code $remoteExitCode)."
    }
    else {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "All ten AST-LIST scenarios passed."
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
Write-Host "ASSET LISTING SERVICE INTEGRATION TEST SUMMARY" -ForegroundColor Cyan
Write-Host "Status: $finalStatus"
Write-Host "Scenarios reported: $($scenarioResults.Count)/10"
Write-Host "Log: $logPath"

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
