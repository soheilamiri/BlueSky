[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet("DEVELOPMENT")][string]$ConfirmDevelopmentTarget,
    [Parameter(Mandatory)][ValidateSet("YES")][string]$ConfirmPersistentWrite,
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ApiContainerName = "bluesky_backend",
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$DatabaseContainerName = "bluesky_postgres",
    [string]$ExpectedDatabaseName = "bluesky",
    [string]$ExpectedBranch = "feature/mvp1-database-foundation",
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-registration-api"
$runId = Get-Date -Format "yyyyMMdd-HHmmss"
$startedAt = Get-Date
$logPath = Join-Path $OutputDirectory "$runnerId-$runId.log"
$sshOut = Join-Path $OutputDirectory "$runnerId-$runId-ssh.out"
$sshErr = Join-Path $OutputDirectory "$runnerId-$runId-ssh.err"
$script:SshCommand = $null
$script:TunnelProcess = $null
$script:LocalPort = 0
$remoteCommit = "unknown"
$finalStatus = "BLOCKED"
$remoteExitCode = $null

function Write-RunLog {
    param([Parameter(Mandatory)][string]$Message, [ValidateSet("INFO", "PASS", "FAIL", "WARN", "BLOCKED")][string]$Level = "INFO")
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz"), $Level, $Message
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
    $color = switch ($Level) {
        "PASS" { "Green" }
        "FAIL" { "Red" }
        "WARN" { "Yellow" }
        "BLOCKED" { "DarkYellow" }
        default { "Gray" }
    }
    Write-Host $line -ForegroundColor $color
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
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($linuxText))
}

function Invoke-RemoteCommand {
    param([Parameter(Mandatory)][string]$Command, [string]$Description = "remote command")
    Write-RunLog "Remote operation: $Description"
    $output = @(& $script:SshCommand.Source -o BatchMode=yes -o ConnectTimeout=10 -p "$SshPort" "$SshUser@$SshHost" $Command 2>&1)
    $code = $LASTEXITCODE
    foreach ($item in $output) { Add-Content -LiteralPath $logPath -Value $item.ToString() -Encoding UTF8 }
    [pscustomobject]@{ Output = @($output | ForEach-Object { $_.ToString() }); ExitCode = $code }
}

function Invoke-RemoteReadOnlySql {
    param([Parameter(Mandatory)][string]$Sql)
    $encoded = ConvertTo-RemoteBase64 -Text $Sql
    $psql = 'docker exec -i ' + $DatabaseContainerName + ' sh -lc ''exec psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'''
    $command = "printf '%s' '$encoded' | base64 -d | $psql"
    $result = Invoke-RemoteCommand -Command $command -Description "read-only API test fixture discovery"
    if ($result.ExitCode -ne 0) { Stop-Blocked "Read-only fixture discovery failed: $($result.Output -join ' ')" }
    $jsonLine = $result.Output | Where-Object { $_.TrimStart().StartsWith("{") } | Select-Object -Last 1
    if ([string]::IsNullOrWhiteSpace($jsonLine)) { Stop-Blocked "No active building administrator fixture was returned." }
    ConvertFrom-Json -InputObject $jsonLine -AsHashtable -NoEnumerate -Depth 10 -ErrorAction Stop
}

function Start-ApiTunnel {
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $script:LocalPort = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    $listener.Stop()

    $arguments = @("-N", "-L", "$($script:LocalPort):127.0.0.1:8080", "-p", "$SshPort", "-o", "BatchMode=yes", "-o", "ExitOnForwardFailure=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=30", "$SshUser@$SshHost")
    $script:TunnelProcess = Start-Process -FilePath $script:SshCommand.Source -ArgumentList $arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput $sshOut -RedirectStandardError $sshErr

    $ready = $false
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if ($script:TunnelProcess.HasExited) {
            $details = if (Test-Path -LiteralPath $sshErr) { (Get-Content -LiteralPath $sshErr -Raw).Trim() } else { "SSH tunnel exited." }
            Stop-Blocked "SSH tunnel failed: $details"
        }
        $client = [System.Net.Sockets.TcpClient]::new()
        try {
            $task = $client.ConnectAsync("127.0.0.1", $script:LocalPort)
            if ($task.Wait(500) -and $client.Connected) { $ready = $true; break }
        }
        catch { }
        finally { $client.Dispose() }
        Start-Sleep -Milliseconds 500
    }
    if (-not $ready) { Stop-Blocked "SSH tunnel did not listen on local port $($script:LocalPort)." }
    "http://127.0.0.1:$($script:LocalPort)"
}

try {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Target confirmation: $ConfirmDevelopmentTarget"
    Write-RunLog "Persistent-write confirmation: $ConfirmPersistentWrite"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "Expected database: $ExpectedDatabaseName"
    Write-RunLog "Expected branch: $ExpectedBranch"
    Write-RunLog "The successful registration case deliberately leaves one persistent asset in the development database."

    $script:SshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $script:SshCommand) { $script:SshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $script:SshCommand) { Stop-Blocked "OpenSSH client was not found." }

    foreach ($container in @($ApiContainerName, $DatabaseContainerName)) {
        $state = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$container'" -Description "check container $container"
        if ($state.ExitCode -ne 0 -or ($state.Output -join "").Trim() -ne "true") {
            Stop-Blocked "Required container '$container' is not running."
        }
    }

    $gitCommand = 'mount_source=$(docker inspect --format ''{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}'' "' + $ApiContainerName + '"); ' +
        'if [ -z "$mount_source" ]; then echo "No Docker /workspace mount found."; exit 23; fi; ' +
        'branch=$(git -C "$mount_source" branch --show-current); commit=$(git -C "$mount_source" rev-parse HEAD); ' +
        'echo "__BRANCH__=$branch"; echo "__COMMIT__=$commit"; ' +
        '[ "$branch" = "' + $ExpectedBranch + '" ] || { echo "Unexpected source branch."; exit 21; }'
    $gitResult = Invoke-RemoteCommand -Command $gitCommand -Description "verify remote source branch and commit"
    if ($gitResult.ExitCode -eq 21) { Stop-Blocked "Remote source is not on '$ExpectedBranch'." }
    if ($gitResult.ExitCode -ne 0) { Stop-Blocked "Could not verify the remote source checkout." }
    foreach ($line in $gitResult.Output) {
        if ($line -match '^__COMMIT__=(.*)$') { $remoteCommit = $Matches[1].Trim() }
    }
    Write-RunLog "Remote commit: $remoteCommit"

    $discoverySql = @'
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
WITH active_admins AS MATERIALIZED (
    SELECT assignment.building_id, assignment.user_id
    FROM public.building_admin_assignments AS assignment
    INNER JOIN public.users AS app_user ON app_user.id = assignment.user_id
    WHERE lower(app_user.status) = 'active'
      AND assignment.effective_from <= transaction_timestamp()
      AND (assignment.effective_to IS NULL OR assignment.effective_to > transaction_timestamp())
)
SELECT json_build_object(
    'databaseName', current_database(),
    'buildingId', fixture.building_id,
    'actingUserId', fixture.user_id
)::text
FROM (
    SELECT admin.building_id, admin.user_id,
           count(asset.id) AS asset_count
    FROM active_admins AS admin
    LEFT JOIN public.assets AS asset ON asset.building_id = admin.building_id
    GROUP BY admin.building_id, admin.user_id
    ORDER BY count(asset.id) DESC, admin.building_id, admin.user_id
    LIMIT 1
) AS fixture;
COMMIT;
'@
    $fixture = Invoke-RemoteReadOnlySql -Sql $discoverySql
    if ([string]$fixture["databaseName"] -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database safety check failed. Expected '$ExpectedDatabaseName'; connected to '$($fixture["databaseName"])'."
    }

    $buildingId = [Guid]::Empty
    $actingUserId = [Guid]::Empty
    if (-not [Guid]::TryParse([string]$fixture["buildingId"], [ref]$buildingId) -or $buildingId -eq [Guid]::Empty) {
        Stop-Blocked "Discovered building ID is invalid."
    }
    if (-not [Guid]::TryParse([string]$fixture["actingUserId"], [ref]$actingUserId) -or $actingUserId -eq [Guid]::Empty) {
        Stop-Blocked "Discovered Building Administrator ID is invalid."
    }
    $nonAdminUserId = [Guid]::NewGuid()

    Write-RunLog -Level "PASS" -Message "Database safety check passed: $ExpectedDatabaseName."
    Write-RunLog "Discovered building: $buildingId"
    Write-RunLog "Discovered active administrator: $actingUserId"
    Write-RunLog "Generated non-admin test identity: $nonAdminUserId"

    $baseUrl = Start-ApiTunnel
    Invoke-RestMethod -Uri "$baseUrl/health/live" -Method Get -TimeoutSec 15 -ErrorAction Stop | Out-Null
    Write-RunLog -Level "PASS" -Message "API liveness endpoint responded."

    $runnerScript = Join-Path $PSScriptRoot "runner-asset-api-user.ps1"
    if (-not (Test-Path -LiteralPath $runnerScript)) { Stop-Blocked "Existing nine-scenario runner was not found: $runnerScript" }
    $pwsh = Get-Command "pwsh.exe" -ErrorAction SilentlyContinue
    if (-not $pwsh) { $pwsh = Get-Command "pwsh" -ErrorAction SilentlyContinue }
    if (-not $pwsh) { Stop-Blocked "PowerShell 7 (pwsh) is required to launch the existing asset API runner." }

    Write-RunLog "Executing the existing nine-scenario asset registration API suite."
    $childArgs = @("-NoProfile", "-File", $runnerScript, "-BaseUrl", $baseUrl, "-BuildingId", $buildingId.ToString("D"), "-ActingUserId", $actingUserId.ToString("D"), "-NonAdminUserId", $nonAdminUserId.ToString("D"), "-ConfirmDevelopmentTarget", "DEVELOPMENT", "-ConfirmPersistentWrite", "YES", "-OutputDirectory", $OutputDirectory)
    $childOutput = @(& $pwsh.Source @childArgs 2>&1)
    $remoteExitCode = $LASTEXITCODE
    foreach ($line in $childOutput) {
        Add-Content -LiteralPath $logPath -Value $line.ToString() -Encoding UTF8
        Write-Host $line
    }

    if ($remoteExitCode -eq 0) {
        $finalStatus = "PASS"
        Write-RunLog -Level "PASS" -Message "The nine-scenario registration API runner exited successfully."
    }
    else {
        $finalStatus = "FAIL"
        Write-RunLog -Level "FAIL" -Message "Registration API runner exited with code $remoteExitCode."
    }
}
catch {
    if ($finalStatus -notin @("FAIL", "PASS")) { $finalStatus = "BLOCKED" }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    } else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
}
finally {
    if ($null -ne $script:TunnelProcess -and -not $script:TunnelProcess.HasExited) {
        Stop-Process -Id $script:TunnelProcess.Id -Force -ErrorAction SilentlyContinue
        Write-RunLog "SSH tunnel closed."
    }
    if (Test-Path -LiteralPath $logPath) {
        $completed = Get-Date
        Write-RunLog "Completed: $($completed.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
        Write-RunLog "Final status: $finalStatus"
        Write-RunLog "Remote commit: $remoteCommit"
        Write-RunLog "Child runner exit code: $(if ($null -eq $remoteExitCode) { 'not available' } else { $remoteExitCode })"
        Write-RunLog "Evidence log: $logPath"
    }
}

Write-Host ""
Write-Host "ASSET REGISTRATION API TEST SUMMARY" -ForegroundColor Cyan
Write-Host "Status: $finalStatus"
Write-Host "Remote commit: $remoteCommit"
Write-Host "Log: $logPath"
switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    default { exit 2 }
}
