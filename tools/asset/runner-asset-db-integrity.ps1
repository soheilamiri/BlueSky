[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ContainerName = 'bluesky_backend',
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$RemoteRepoPath = '/workspace',
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$HarnessProject = 'tools/AssetDatabaseIntegrityCheck/AssetDatabaseIntegrityCheck.csproj',
    [string]$ExpectedDatabaseName = "bluesky", # Matches POSTGRES_DB in .env.example
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$ExpectedBranch = 'feature/mvp1-database-foundation'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$runnerId = 'runner-asset-db-integrity'
$expectedTestIds = @(
    'AST-DB-FK-001', 'AST-DB-CHK-001', 'AST-DB-CHK-002', 'AST-DB-CHK-003',
    'AST-DB-CHK-004', 'AST-DB-CHK-005', 'AST-DB-CHK-006', 'AST-DB-DEL-001'
)
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$resultsDirectory = Join-Path $PSScriptRoot 'results'
$logPath = Join-Path $resultsDirectory "$runnerId-$timestamp.log"
$startedAt = Get-Date
$finalStatus = 'BLOCKED'
$remoteExitCode = $null
$executionStarted = $false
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

function ConvertTo-RemoteBase64 {
    param([Parameter(Mandatory = $true)][string]$ScriptText)

    # PowerShell here-strings use Windows CRLF; normalize scripts before sending
    # them to the Linux container shell through stdin.
    $linuxScriptText = $ScriptText -replace "`r`n", "`n" -replace "`r", "`n"
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($linuxScriptText))
}

function Invoke-RemoteCommand {
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter(Mandatory = $true)][string]$Description
    )
    Write-RunLog "Remote operation: $Description"
    $sshArguments = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-p', "$SshPort", "$SshUser@$SshHost", $Command)
    $output = @(& $script:Ssh.Source @sshArguments 2>&1)
    $exitCode = $LASTEXITCODE
    foreach ($line in $output) {
        Add-Content -LiteralPath $logPath -Value $line.ToString() -Encoding UTF8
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
    Write-RunLog 'Purpose: PostgreSQL asset constraint and referential-integrity checks.'
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Expected scenarios: $($expectedTestIds.Count)"
    Write-RunLog "Evidence log: $logPath"

    if ([string]::IsNullOrWhiteSpace($SshHost)) { Stop-Blocked 'SSH host is empty; provide -SshHost.' }
    if ([string]::IsNullOrWhiteSpace($SshUser)) { Stop-Blocked 'SSH user is empty; provide -SshUser.' }
    if ([string]::IsNullOrWhiteSpace($ExpectedDatabaseName)) { Stop-Blocked 'Expected database name is empty; provide -ExpectedDatabaseName.' }

    $script:Ssh = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
    if (-not $script:Ssh) { $script:Ssh = Get-Command 'ssh' -ErrorAction SilentlyContinue }
    if (-not $script:Ssh) { Stop-Blocked 'OpenSSH client was not found on this Windows workstation.' }

    Write-RunLog ('SSH target: {0}@{1}:{2}' -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Container: $ContainerName"
    Write-RunLog "Remote repository: $RemoteRepoPath"
    Write-RunLog "Harness: $HarnessProject"
    Write-RunLog "Expected branch: $ExpectedBranch"

    $docker = Invoke-RemoteCommand -Command "docker version --format '{{.Server.Version}}'" -Description 'Check Docker Engine'
    if ($docker.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace(($docker.Output -join '').Trim())) {
        Stop-Blocked 'Docker Engine is unavailable on the remote host.'
    }
    $metadata.Docker = ($docker.Output -join ' ').Trim()
    Write-RunLog "Docker Engine: $($metadata.Docker)"

    $container = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$ContainerName'" -Description 'Check backend container'
    if ($container.ExitCode -ne 0 -or ($container.Output -join '').Trim() -ne 'true') {
        Stop-Blocked "Container '$ContainerName' is not running."
    }
    Write-RunLog -Level 'PASS' -Message 'Backend container is running.'

    # /workspace is a Docker bind mount. Git metadata belongs to the host checkout,
    # so verify its branch and commit on the remote host, not inside the container.
    $hostGitCommand = 'mount_source=$(docker inspect --format ''{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}'' "' + $ContainerName + '"); ' +
        'if [ -z "$mount_source" ]; then echo "No Docker mount found for /workspace."; exit 23; fi; ' +
        'if ! git -C "$mount_source" rev-parse --is-inside-work-tree >/dev/null 2>&1; then echo "Docker /workspace source is not a Git working tree."; exit 23; fi; ' +
        'branch=$(git -C "$mount_source" branch --show-current); commit=$(git -C "$mount_source" rev-parse HEAD); ' +
        'echo "__BRANCH__=$branch"; echo "__COMMIT__=$commit"; ' +
        '[ "$branch" = "' + $ExpectedBranch + '" ] || { echo "Unexpected branch."; exit 21; }'
    $hostGitResult = Invoke-RemoteCommand -Command $hostGitCommand -Description 'Validate Git branch and commit on the remote host'
    foreach ($line in $hostGitResult.Output) {
        if ($line -match '^__BRANCH__=(.*)$') { $metadata.Branch = $Matches[1].Trim() }
        elseif ($line -match '^__COMMIT__=(.*)$') { $metadata.Commit = $Matches[1].Trim() }
    }
    if ($hostGitResult.ExitCode -eq 21) { Stop-Blocked "Remote host branch does not match '$ExpectedBranch'." }
    if ($hostGitResult.ExitCode -ne 0) { Stop-Blocked "Could not verify the Git checkout mounted at '$RemoteRepoPath' (exit code $($hostGitResult.ExitCode))." }

    $preflight = @'
set -eu
cd __REPO__
echo "__DOTNET__=$(dotnet --version)"
echo "__DATABASE__=$(printenv DB_NAME 2>/dev/null || true)"
missing=0
for name in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do
    if [ -n "$(printenv "$name" 2>/dev/null || true)" ]; then
        echo "__ENV_"$name"__=SET"
    else
        echo "__ENV_"$name"__=MISSING"
        missing=1
    fi
done
[ "$missing" -eq 0 ] || exit 20
[ -f "__PROJECT__" ] || { echo "Harness project missing."; exit 22; }
echo "__PREFLIGHT_OK__=true"
'@
    $preflight = $preflight.Replace('__REPO__', $RemoteRepoPath).Replace('__PROJECT__', $HarnessProject)
    $preflightEncoded = ConvertTo-RemoteBase64 -ScriptText $preflight
    $preflightCommand = "printf '%s' '$preflightEncoded' | base64 -d | docker exec -i '$ContainerName' sh"
    $preflightResult = Invoke-RemoteCommand -Command $preflightCommand -Description 'Validate container SDK, database environment, and harness'

    foreach ($line in $preflightResult.Output) {
        if ($line -match '^__DOTNET__=(.*)$') { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -match '^__DATABASE__=(.*)$') { $metadata.Database = $Matches[1].Trim() }
    }

    if ($preflightResult.ExitCode -eq 20) { Stop-Blocked 'One or more DB_* environment variables are missing in the backend container.' }
    if ($preflightResult.ExitCode -eq 22) { Stop-Blocked "Harness project '$HarnessProject' was not found." }
    if ($preflightResult.ExitCode -ne 0 -or $preflightResult.Output -notcontains '__PREFLIGHT_OK__=true') {
        Stop-Blocked "Remote preflight failed (exit code $($preflightResult.ExitCode))."
    }

    Write-RunLog "Branch: $($metadata.Branch)"
    Write-RunLog "Commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Configured DB_NAME: $($metadata.Database)"

    if ([string]::IsNullOrWhiteSpace($metadata.Database)) { Stop-Blocked 'DB_NAME is empty; refusing to run.' }
    if ($metadata.Database -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database mismatch. Expected '$ExpectedDatabaseName', configured '$($metadata.Database)'. No tests were run."
    }

    Write-Host ''
    Write-Host "Database target: $($metadata.Database)" -ForegroundColor Yellow
    $confirmation = Read-Host 'Type the exact expected database name to continue'
    if ($confirmation -cne $ExpectedDatabaseName) { Stop-Blocked 'Database confirmation did not match. No tests were run.' }

    Write-RunLog -Level 'PASS' -Message "Database name confirmed: $($metadata.Database)."
    $runScript = @'
set -eu
cd __REPO__
echo "__TESTS_STARTED__=true"
dotnet run --project "__PROJECT__" --configuration Release
'@
    $runScript = $runScript.Replace('__REPO__', $RemoteRepoPath).Replace('__PROJECT__', $HarnessProject)
    $runEncoded = ConvertTo-RemoteBase64 -ScriptText $runScript
    $runCommand = "printf '%s' '$runEncoded' | base64 -d | docker exec -i '$ContainerName' sh"
    $testResult = Invoke-RemoteCommand -Command $runCommand -Description 'Run the eight asset database-integrity scenarios'
    $remoteExitCode = $testResult.ExitCode

    foreach ($line in $testResult.Output) {
        if ($line -eq '__TESTS_STARTED__=true') { $executionStarted = $true }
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
        $rows = @($scenarioResults | Where-Object { $_.Id -eq $testId })
        if ($rows.Count -eq 1) {
            $row = $rows[0]
            $level = if ($row.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $row.Id, $row.Status, $row.Description)
        } elseif ($rows.Count -eq 0) {
            Write-RunLog -Level 'WARN' -Message "$testId produced no result row."
        } else {
            Write-RunLog -Level 'FAIL' -Message "$testId produced duplicate result rows."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object Id | Where-Object Count -gt 1 | ForEach-Object Name)
    $reportedIds = @($scenarioResults | ForEach-Object Id)
    $missingIds = @($expectedTestIds | Where-Object { $_ -notin $reportedIds })
    $unexpectedIds = @($scenarioResults | Where-Object { $_.Id -notin $expectedTestIds } | ForEach-Object Id | Select-Object -Unique)
    $failedIds = @($scenarioResults | Where-Object Status -eq 'FAIL' | ForEach-Object Id)

    if (-not $executionStarted) {
        $finalStatus = 'BLOCKED'
        Write-RunLog -Level 'BLOCKED' -Message 'The harness did not confirm that scenario execution started.'
    }
    elseif ($remoteExitCode -ne 0 -or $failedIds.Count -gt 0 -or ($null -ne $summary -and $summary.Failed -gt 0)) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness failed. Remote exit code: {0}; failed scenarios reported: {1}." -f $remoteExitCode, $failedIds.Count)
        if ($failedIds.Count -gt 0) { Write-RunLog -Level 'FAIL' -Message "Failed IDs: $($failedIds -join ', ')" }
    }
    elseif ($null -eq $summary -or $scenarioResults.Count -ne 8 -or $duplicateIds.Count -gt 0 -or
        $missingIds.Count -gt 0 -or $unexpectedIds.Count -gt 0 -or $summary.Passed -ne 8 -or
        $summary.PassTotal -ne 8 -or $summary.Failed -ne 0 -or $summary.FailTotal -ne 8) {
        $finalStatus = 'INVALID'
        if ($missingIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Missing IDs: $($missingIds -join ', ')" }
        if ($duplicateIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Duplicate IDs: $($duplicateIds -join ', ')" }
        if ($unexpectedIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Unexpected IDs: $($unexpectedIds -join ', ')" }
        Write-RunLog -Level 'WARN' -Message 'Successful process exit did not produce eight unique expected results and a valid TOTAL summary.'
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All eight asset database-integrity scenarios passed.'
    }
}
catch {
    if ($finalStatus -notin @('FAIL', 'INVALID')) {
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
        Write-RunLog "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
        Write-RunLog "Evidence log: $logPath"
    }
    Write-Host ''
    Write-Host 'ASSET DATABASE INTEGRITY TEST SUMMARY' -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -in @('FAIL', 'INVALID')) { 'Red' } else { 'Yellow' }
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
) { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -match '^__DATABASE__=(.*)$') { $metadata.Database = $Matches[1].Trim() }
    }

    if ($preflightResult.ExitCode -eq 20) { Stop-Blocked 'One or more DB_* environment variables are missing in the backend container.' }
    if ($preflightResult.ExitCode -eq 21) { Stop-Blocked "Remote branch does not match '$ExpectedBranch'." }
    if ($preflightResult.ExitCode -eq 22) { Stop-Blocked "Harness project '$HarnessProject' was not found." }
    if ($preflightResult.ExitCode -ne 0 -or $preflightResult.Output -notcontains '__PREFLIGHT_OK__=true') {
        Stop-Blocked "Remote preflight failed (exit code $($preflightResult.ExitCode))."
    }

    Write-RunLog "Branch: $($metadata.Branch)"
    Write-RunLog "Commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Configured DB_NAME: $($metadata.Database)"

    if ([string]::IsNullOrWhiteSpace($metadata.Database)) { Stop-Blocked 'DB_NAME is empty; refusing to run.' }
    if ($metadata.Database -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database mismatch. Expected '$ExpectedDatabaseName', configured '$($metadata.Database)'. No tests were run."
    }

    Write-Host ''
    Write-Host "Database target: $($metadata.Database)" -ForegroundColor Yellow
    $confirmation = Read-Host 'Type the exact expected database name to continue'
    if ($confirmation -cne $ExpectedDatabaseName) { Stop-Blocked 'Database confirmation did not match. No tests were run.' }

    Write-RunLog -Level 'PASS' -Message "Database name confirmed: $($metadata.Database)."
    $runScript = @'
set -eu
cd __REPO__
echo "__TESTS_STARTED__=true"
dotnet run --project "__PROJECT__" --configuration Release
'@
    $runScript = $runScript.Replace('__REPO__', $RemoteRepoPath).Replace('__PROJECT__', $HarnessProject)
    $runEncoded = ConvertTo-RemoteBase64 -ScriptText $runScript
    $runCommand = "printf '%s' '$runEncoded' | base64 -d | docker exec -i '$ContainerName' sh"
    $testResult = Invoke-RemoteCommand -Command $runCommand -Description 'Run the eight asset database-integrity scenarios'
    $remoteExitCode = $testResult.ExitCode

    foreach ($line in $testResult.Output) {
        if ($line -eq '__TESTS_STARTED__=true') { $executionStarted = $true }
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
        $rows = @($scenarioResults | Where-Object { $_.Id -eq $testId })
        if ($rows.Count -eq 1) {
            $row = $rows[0]
            $level = if ($row.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $row.Id, $row.Status, $row.Description)
        } elseif ($rows.Count -eq 0) {
            Write-RunLog -Level 'WARN' -Message "$testId produced no result row."
        } else {
            Write-RunLog -Level 'FAIL' -Message "$testId produced duplicate result rows."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object Id | Where-Object Count -gt 1 | ForEach-Object Name)
    $reportedIds = @($scenarioResults | ForEach-Object Id)
    $missingIds = @($expectedTestIds | Where-Object { $_ -notin $reportedIds })
    $unexpectedIds = @($scenarioResults | Where-Object { $_.Id -notin $expectedTestIds } | ForEach-Object Id | Select-Object -Unique)
    $failedIds = @($scenarioResults | Where-Object Status -eq 'FAIL' | ForEach-Object Id)

    if (-not $executionStarted) {
        $finalStatus = 'BLOCKED'
        Write-RunLog -Level 'BLOCKED' -Message 'The harness did not confirm that scenario execution started.'
    }
    elseif ($remoteExitCode -ne 0 -or $failedIds.Count -gt 0 -or ($null -ne $summary -and $summary.Failed -gt 0)) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness failed. Remote exit code: {0}; failed scenarios reported: {1}." -f $remoteExitCode, $failedIds.Count)
        if ($failedIds.Count -gt 0) { Write-RunLog -Level 'FAIL' -Message "Failed IDs: $($failedIds -join ', ')" }
    }
    elseif ($null -eq $summary -or $scenarioResults.Count -ne 8 -or $duplicateIds.Count -gt 0 -or
        $missingIds.Count -gt 0 -or $unexpectedIds.Count -gt 0 -or $summary.Passed -ne 8 -or
        $summary.PassTotal -ne 8 -or $summary.Failed -ne 0 -or $summary.FailTotal -ne 8) {
        $finalStatus = 'INVALID'
        if ($missingIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Missing IDs: $($missingIds -join ', ')" }
        if ($duplicateIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Duplicate IDs: $($duplicateIds -join ', ')" }
        if ($unexpectedIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Unexpected IDs: $($unexpectedIds -join ', ')" }
        Write-RunLog -Level 'WARN' -Message 'Successful process exit did not produce eight unique expected results and a valid TOTAL summary.'
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All eight asset database-integrity scenarios passed.'
    }
}
catch {
    if ($finalStatus -notin @('FAIL', 'INVALID')) {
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
        Write-RunLog "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
        Write-RunLog "Evidence log: $logPath"
    }
    Write-Host ''
    Write-Host 'ASSET DATABASE INTEGRITY TEST SUMMARY' -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -in @('FAIL', 'INVALID')) { 'Red' } else { 'Yellow' }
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
) { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -match '^__DATABASE__=(.*)    if ($preflightResult.ExitCode -eq 22) { Stop-Blocked "Harness project '$HarnessProject' was not found." }
    if ($preflightResult.ExitCode -ne 0 -or $preflightResult.Output -notcontains '__PREFLIGHT_OK__=true') {
        Stop-Blocked "Remote preflight failed (exit code $($preflightResult.ExitCode))."
    }

    Write-RunLog "Branch: $($metadata.Branch)"
    Write-RunLog "Commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Configured DB_NAME: $($metadata.Database)"

    if ([string]::IsNullOrWhiteSpace($metadata.Database)) { Stop-Blocked 'DB_NAME is empty; refusing to run.' }
    if ($metadata.Database -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database mismatch. Expected '$ExpectedDatabaseName', configured '$($metadata.Database)'. No tests were run."
    }

    Write-Host ''
    Write-Host "Database target: $($metadata.Database)" -ForegroundColor Yellow
    $confirmation = Read-Host 'Type the exact expected database name to continue'
    if ($confirmation -cne $ExpectedDatabaseName) { Stop-Blocked 'Database confirmation did not match. No tests were run.' }

    Write-RunLog -Level 'PASS' -Message "Database name confirmed: $($metadata.Database)."
    $runScript = @'
set -eu
cd __REPO__
echo "__TESTS_STARTED__=true"
dotnet run --project "__PROJECT__" --configuration Release
'@
    $runScript = $runScript.Replace('__REPO__', $RemoteRepoPath).Replace('__PROJECT__', $HarnessProject)
    $runEncoded = ConvertTo-RemoteBase64 -ScriptText $runScript
    $runCommand = "printf '%s' '$runEncoded' | base64 -d | docker exec -i '$ContainerName' sh"
    $testResult = Invoke-RemoteCommand -Command $runCommand -Description 'Run the eight asset database-integrity scenarios'
    $remoteExitCode = $testResult.ExitCode

    foreach ($line in $testResult.Output) {
        if ($line -eq '__TESTS_STARTED__=true') { $executionStarted = $true }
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
        $rows = @($scenarioResults | Where-Object { $_.Id -eq $testId })
        if ($rows.Count -eq 1) {
            $row = $rows[0]
            $level = if ($row.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $row.Id, $row.Status, $row.Description)
        } elseif ($rows.Count -eq 0) {
            Write-RunLog -Level 'WARN' -Message "$testId produced no result row."
        } else {
            Write-RunLog -Level 'FAIL' -Message "$testId produced duplicate result rows."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object Id | Where-Object Count -gt 1 | ForEach-Object Name)
    $reportedIds = @($scenarioResults | ForEach-Object Id)
    $missingIds = @($expectedTestIds | Where-Object { $_ -notin $reportedIds })
    $unexpectedIds = @($scenarioResults | Where-Object { $_.Id -notin $expectedTestIds } | ForEach-Object Id | Select-Object -Unique)
    $failedIds = @($scenarioResults | Where-Object Status -eq 'FAIL' | ForEach-Object Id)

    if (-not $executionStarted) {
        $finalStatus = 'BLOCKED'
        Write-RunLog -Level 'BLOCKED' -Message 'The harness did not confirm that scenario execution started.'
    }
    elseif ($remoteExitCode -ne 0 -or $failedIds.Count -gt 0 -or ($null -ne $summary -and $summary.Failed -gt 0)) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness failed. Remote exit code: {0}; failed scenarios reported: {1}." -f $remoteExitCode, $failedIds.Count)
        if ($failedIds.Count -gt 0) { Write-RunLog -Level 'FAIL' -Message "Failed IDs: $($failedIds -join ', ')" }
    }
    elseif ($null -eq $summary -or $scenarioResults.Count -ne 8 -or $duplicateIds.Count -gt 0 -or
        $missingIds.Count -gt 0 -or $unexpectedIds.Count -gt 0 -or $summary.Passed -ne 8 -or
        $summary.PassTotal -ne 8 -or $summary.Failed -ne 0 -or $summary.FailTotal -ne 8) {
        $finalStatus = 'INVALID'
        if ($missingIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Missing IDs: $($missingIds -join ', ')" }
        if ($duplicateIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Duplicate IDs: $($duplicateIds -join ', ')" }
        if ($unexpectedIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Unexpected IDs: $($unexpectedIds -join ', ')" }
        Write-RunLog -Level 'WARN' -Message 'Successful process exit did not produce eight unique expected results and a valid TOTAL summary.'
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All eight asset database-integrity scenarios passed.'
    }
}
catch {
    if ($finalStatus -notin @('FAIL', 'INVALID')) {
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
        Write-RunLog "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
        Write-RunLog "Evidence log: $logPath"
    }
    Write-Host ''
    Write-Host 'ASSET DATABASE INTEGRITY TEST SUMMARY' -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -in @('FAIL', 'INVALID')) { 'Red' } else { 'Yellow' }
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
) { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -match '^__DATABASE__=(.*)$') { $metadata.Database = $Matches[1].Trim() }
    }

    if ($preflightResult.ExitCode -eq 20) { Stop-Blocked 'One or more DB_* environment variables are missing in the backend container.' }
    if ($preflightResult.ExitCode -eq 21) { Stop-Blocked "Remote branch does not match '$ExpectedBranch'." }
    if ($preflightResult.ExitCode -eq 22) { Stop-Blocked "Harness project '$HarnessProject' was not found." }
    if ($preflightResult.ExitCode -ne 0 -or $preflightResult.Output -notcontains '__PREFLIGHT_OK__=true') {
        Stop-Blocked "Remote preflight failed (exit code $($preflightResult.ExitCode))."
    }

    Write-RunLog "Branch: $($metadata.Branch)"
    Write-RunLog "Commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Configured DB_NAME: $($metadata.Database)"

    if ([string]::IsNullOrWhiteSpace($metadata.Database)) { Stop-Blocked 'DB_NAME is empty; refusing to run.' }
    if ($metadata.Database -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database mismatch. Expected '$ExpectedDatabaseName', configured '$($metadata.Database)'. No tests were run."
    }

    Write-Host ''
    Write-Host "Database target: $($metadata.Database)" -ForegroundColor Yellow
    $confirmation = Read-Host 'Type the exact expected database name to continue'
    if ($confirmation -cne $ExpectedDatabaseName) { Stop-Blocked 'Database confirmation did not match. No tests were run.' }

    Write-RunLog -Level 'PASS' -Message "Database name confirmed: $($metadata.Database)."
    $runScript = @'
set -eu
cd __REPO__
echo "__TESTS_STARTED__=true"
dotnet run --project "__PROJECT__" --configuration Release
'@
    $runScript = $runScript.Replace('__REPO__', $RemoteRepoPath).Replace('__PROJECT__', $HarnessProject)
    $runEncoded = ConvertTo-RemoteBase64 -ScriptText $runScript
    $runCommand = "printf '%s' '$runEncoded' | base64 -d | docker exec -i '$ContainerName' sh"
    $testResult = Invoke-RemoteCommand -Command $runCommand -Description 'Run the eight asset database-integrity scenarios'
    $remoteExitCode = $testResult.ExitCode

    foreach ($line in $testResult.Output) {
        if ($line -eq '__TESTS_STARTED__=true') { $executionStarted = $true }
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
        $rows = @($scenarioResults | Where-Object { $_.Id -eq $testId })
        if ($rows.Count -eq 1) {
            $row = $rows[0]
            $level = if ($row.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $row.Id, $row.Status, $row.Description)
        } elseif ($rows.Count -eq 0) {
            Write-RunLog -Level 'WARN' -Message "$testId produced no result row."
        } else {
            Write-RunLog -Level 'FAIL' -Message "$testId produced duplicate result rows."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object Id | Where-Object Count -gt 1 | ForEach-Object Name)
    $reportedIds = @($scenarioResults | ForEach-Object Id)
    $missingIds = @($expectedTestIds | Where-Object { $_ -notin $reportedIds })
    $unexpectedIds = @($scenarioResults | Where-Object { $_.Id -notin $expectedTestIds } | ForEach-Object Id | Select-Object -Unique)
    $failedIds = @($scenarioResults | Where-Object Status -eq 'FAIL' | ForEach-Object Id)

    if (-not $executionStarted) {
        $finalStatus = 'BLOCKED'
        Write-RunLog -Level 'BLOCKED' -Message 'The harness did not confirm that scenario execution started.'
    }
    elseif ($remoteExitCode -ne 0 -or $failedIds.Count -gt 0 -or ($null -ne $summary -and $summary.Failed -gt 0)) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness failed. Remote exit code: {0}; failed scenarios reported: {1}." -f $remoteExitCode, $failedIds.Count)
        if ($failedIds.Count -gt 0) { Write-RunLog -Level 'FAIL' -Message "Failed IDs: $($failedIds -join ', ')" }
    }
    elseif ($null -eq $summary -or $scenarioResults.Count -ne 8 -or $duplicateIds.Count -gt 0 -or
        $missingIds.Count -gt 0 -or $unexpectedIds.Count -gt 0 -or $summary.Passed -ne 8 -or
        $summary.PassTotal -ne 8 -or $summary.Failed -ne 0 -or $summary.FailTotal -ne 8) {
        $finalStatus = 'INVALID'
        if ($missingIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Missing IDs: $($missingIds -join ', ')" }
        if ($duplicateIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Duplicate IDs: $($duplicateIds -join ', ')" }
        if ($unexpectedIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Unexpected IDs: $($unexpectedIds -join ', ')" }
        Write-RunLog -Level 'WARN' -Message 'Successful process exit did not produce eight unique expected results and a valid TOTAL summary.'
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All eight asset database-integrity scenarios passed.'
    }
}
catch {
    if ($finalStatus -notin @('FAIL', 'INVALID')) {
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
        Write-RunLog "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
        Write-RunLog "Evidence log: $logPath"
    }
    Write-Host ''
    Write-Host 'ASSET DATABASE INTEGRITY TEST SUMMARY' -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -in @('FAIL', 'INVALID')) { 'Red' } else { 'Yellow' }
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
) { $metadata.Database = $Matches[1].Trim() }
    }

    if ($preflightResult.ExitCode -eq 20) { Stop-Blocked 'One or more DB_* environment variables are missing in the backend container.' }
    if ($preflightResult.ExitCode -eq 22) { Stop-Blocked "Harness project '$HarnessProject' was not found." }
    if ($preflightResult.ExitCode -ne 0 -or $preflightResult.Output -notcontains '__PREFLIGHT_OK__=true') {
        Stop-Blocked "Remote preflight failed (exit code $($preflightResult.ExitCode))."
    }

    Write-RunLog "Branch: $($metadata.Branch)"
    Write-RunLog "Commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Configured DB_NAME: $($metadata.Database)"

    if ([string]::IsNullOrWhiteSpace($metadata.Database)) { Stop-Blocked 'DB_NAME is empty; refusing to run.' }
    if ($metadata.Database -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database mismatch. Expected '$ExpectedDatabaseName', configured '$($metadata.Database)'. No tests were run."
    }

    Write-Host ''
    Write-Host "Database target: $($metadata.Database)" -ForegroundColor Yellow
    $confirmation = Read-Host 'Type the exact expected database name to continue'
    if ($confirmation -cne $ExpectedDatabaseName) { Stop-Blocked 'Database confirmation did not match. No tests were run.' }

    Write-RunLog -Level 'PASS' -Message "Database name confirmed: $($metadata.Database)."
    $runScript = @'
set -eu
cd __REPO__
echo "__TESTS_STARTED__=true"
dotnet run --project "__PROJECT__" --configuration Release
'@
    $runScript = $runScript.Replace('__REPO__', $RemoteRepoPath).Replace('__PROJECT__', $HarnessProject)
    $runEncoded = ConvertTo-RemoteBase64 -ScriptText $runScript
    $runCommand = "printf '%s' '$runEncoded' | base64 -d | docker exec -i '$ContainerName' sh"
    $testResult = Invoke-RemoteCommand -Command $runCommand -Description 'Run the eight asset database-integrity scenarios'
    $remoteExitCode = $testResult.ExitCode

    foreach ($line in $testResult.Output) {
        if ($line -eq '__TESTS_STARTED__=true') { $executionStarted = $true }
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
        $rows = @($scenarioResults | Where-Object { $_.Id -eq $testId })
        if ($rows.Count -eq 1) {
            $row = $rows[0]
            $level = if ($row.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $row.Id, $row.Status, $row.Description)
        } elseif ($rows.Count -eq 0) {
            Write-RunLog -Level 'WARN' -Message "$testId produced no result row."
        } else {
            Write-RunLog -Level 'FAIL' -Message "$testId produced duplicate result rows."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object Id | Where-Object Count -gt 1 | ForEach-Object Name)
    $reportedIds = @($scenarioResults | ForEach-Object Id)
    $missingIds = @($expectedTestIds | Where-Object { $_ -notin $reportedIds })
    $unexpectedIds = @($scenarioResults | Where-Object { $_.Id -notin $expectedTestIds } | ForEach-Object Id | Select-Object -Unique)
    $failedIds = @($scenarioResults | Where-Object Status -eq 'FAIL' | ForEach-Object Id)

    if (-not $executionStarted) {
        $finalStatus = 'BLOCKED'
        Write-RunLog -Level 'BLOCKED' -Message 'The harness did not confirm that scenario execution started.'
    }
    elseif ($remoteExitCode -ne 0 -or $failedIds.Count -gt 0 -or ($null -ne $summary -and $summary.Failed -gt 0)) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness failed. Remote exit code: {0}; failed scenarios reported: {1}." -f $remoteExitCode, $failedIds.Count)
        if ($failedIds.Count -gt 0) { Write-RunLog -Level 'FAIL' -Message "Failed IDs: $($failedIds -join ', ')" }
    }
    elseif ($null -eq $summary -or $scenarioResults.Count -ne 8 -or $duplicateIds.Count -gt 0 -or
        $missingIds.Count -gt 0 -or $unexpectedIds.Count -gt 0 -or $summary.Passed -ne 8 -or
        $summary.PassTotal -ne 8 -or $summary.Failed -ne 0 -or $summary.FailTotal -ne 8) {
        $finalStatus = 'INVALID'
        if ($missingIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Missing IDs: $($missingIds -join ', ')" }
        if ($duplicateIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Duplicate IDs: $($duplicateIds -join ', ')" }
        if ($unexpectedIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Unexpected IDs: $($unexpectedIds -join ', ')" }
        Write-RunLog -Level 'WARN' -Message 'Successful process exit did not produce eight unique expected results and a valid TOTAL summary.'
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All eight asset database-integrity scenarios passed.'
    }
}
catch {
    if ($finalStatus -notin @('FAIL', 'INVALID')) {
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
        Write-RunLog "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
        Write-RunLog "Evidence log: $logPath"
    }
    Write-Host ''
    Write-Host 'ASSET DATABASE INTEGRITY TEST SUMMARY' -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -in @('FAIL', 'INVALID')) { 'Red' } else { 'Yellow' }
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
) { $metadata.DotNet = $Matches[1].Trim() }
        elseif ($line -match '^__DATABASE__=(.*)$') { $metadata.Database = $Matches[1].Trim() }
    }

    if ($preflightResult.ExitCode -eq 20) { Stop-Blocked 'One or more DB_* environment variables are missing in the backend container.' }
    if ($preflightResult.ExitCode -eq 21) { Stop-Blocked "Remote branch does not match '$ExpectedBranch'." }
    if ($preflightResult.ExitCode -eq 22) { Stop-Blocked "Harness project '$HarnessProject' was not found." }
    if ($preflightResult.ExitCode -ne 0 -or $preflightResult.Output -notcontains '__PREFLIGHT_OK__=true') {
        Stop-Blocked "Remote preflight failed (exit code $($preflightResult.ExitCode))."
    }

    Write-RunLog "Branch: $($metadata.Branch)"
    Write-RunLog "Commit: $($metadata.Commit)"
    Write-RunLog ".NET SDK: $($metadata.DotNet)"
    Write-RunLog "Configured DB_NAME: $($metadata.Database)"

    if ([string]::IsNullOrWhiteSpace($metadata.Database)) { Stop-Blocked 'DB_NAME is empty; refusing to run.' }
    if ($metadata.Database -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database mismatch. Expected '$ExpectedDatabaseName', configured '$($metadata.Database)'. No tests were run."
    }

    Write-Host ''
    Write-Host "Database target: $($metadata.Database)" -ForegroundColor Yellow
    $confirmation = Read-Host 'Type the exact expected database name to continue'
    if ($confirmation -cne $ExpectedDatabaseName) { Stop-Blocked 'Database confirmation did not match. No tests were run.' }

    Write-RunLog -Level 'PASS' -Message "Database name confirmed: $($metadata.Database)."
    $runScript = @'
set -eu
cd __REPO__
echo "__TESTS_STARTED__=true"
dotnet run --project "__PROJECT__" --configuration Release
'@
    $runScript = $runScript.Replace('__REPO__', $RemoteRepoPath).Replace('__PROJECT__', $HarnessProject)
    $runEncoded = ConvertTo-RemoteBase64 -ScriptText $runScript
    $runCommand = "printf '%s' '$runEncoded' | base64 -d | docker exec -i '$ContainerName' sh"
    $testResult = Invoke-RemoteCommand -Command $runCommand -Description 'Run the eight asset database-integrity scenarios'
    $remoteExitCode = $testResult.ExitCode

    foreach ($line in $testResult.Output) {
        if ($line -eq '__TESTS_STARTED__=true') { $executionStarted = $true }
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
        $rows = @($scenarioResults | Where-Object { $_.Id -eq $testId })
        if ($rows.Count -eq 1) {
            $row = $rows[0]
            $level = if ($row.Status -eq 'PASS') { 'PASS' } else { 'FAIL' }
            Write-RunLog -Level $level -Message ("{0}  {1}  {2}" -f $row.Id, $row.Status, $row.Description)
        } elseif ($rows.Count -eq 0) {
            Write-RunLog -Level 'WARN' -Message "$testId produced no result row."
        } else {
            Write-RunLog -Level 'FAIL' -Message "$testId produced duplicate result rows."
        }
    }

    $duplicateIds = @($scenarioResults | Group-Object Id | Where-Object Count -gt 1 | ForEach-Object Name)
    $reportedIds = @($scenarioResults | ForEach-Object Id)
    $missingIds = @($expectedTestIds | Where-Object { $_ -notin $reportedIds })
    $unexpectedIds = @($scenarioResults | Where-Object { $_.Id -notin $expectedTestIds } | ForEach-Object Id | Select-Object -Unique)
    $failedIds = @($scenarioResults | Where-Object Status -eq 'FAIL' | ForEach-Object Id)

    if (-not $executionStarted) {
        $finalStatus = 'BLOCKED'
        Write-RunLog -Level 'BLOCKED' -Message 'The harness did not confirm that scenario execution started.'
    }
    elseif ($remoteExitCode -ne 0 -or $failedIds.Count -gt 0 -or ($null -ne $summary -and $summary.Failed -gt 0)) {
        $finalStatus = 'FAIL'
        Write-RunLog -Level 'FAIL' -Message ("Harness failed. Remote exit code: {0}; failed scenarios reported: {1}." -f $remoteExitCode, $failedIds.Count)
        if ($failedIds.Count -gt 0) { Write-RunLog -Level 'FAIL' -Message "Failed IDs: $($failedIds -join ', ')" }
    }
    elseif ($null -eq $summary -or $scenarioResults.Count -ne 8 -or $duplicateIds.Count -gt 0 -or
        $missingIds.Count -gt 0 -or $unexpectedIds.Count -gt 0 -or $summary.Passed -ne 8 -or
        $summary.PassTotal -ne 8 -or $summary.Failed -ne 0 -or $summary.FailTotal -ne 8) {
        $finalStatus = 'INVALID'
        if ($missingIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Missing IDs: $($missingIds -join ', ')" }
        if ($duplicateIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Duplicate IDs: $($duplicateIds -join ', ')" }
        if ($unexpectedIds.Count -gt 0) { Write-RunLog -Level 'WARN' -Message "Unexpected IDs: $($unexpectedIds -join ', ')" }
        Write-RunLog -Level 'WARN' -Message 'Successful process exit did not produce eight unique expected results and a valid TOTAL summary.'
    } else {
        $finalStatus = 'PASS'
        Write-RunLog -Level 'PASS' -Message 'All eight asset database-integrity scenarios passed.'
    }
}
catch {
    if ($finalStatus -notin @('FAIL', 'INVALID')) {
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
        Write-RunLog "Remote exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
        Write-RunLog "Evidence log: $logPath"
    }
    Write-Host ''
    Write-Host 'ASSET DATABASE INTEGRITY TEST SUMMARY' -ForegroundColor Cyan
    Write-Host "Runner: $runnerId"
    $statusColor = if ($finalStatus -eq 'PASS') { 'Green' } elseif ($finalStatus -in @('FAIL', 'INVALID')) { 'Red' } else { 'Yellow' }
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
