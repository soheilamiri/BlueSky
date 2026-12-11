[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [int]$SshPort = 22,
    [string]$ApiContainerName = "bluesky_backend",
    [string]$DatabaseContainerName = "bluesky_postgres",
    [string]$ExpectedDatabaseName = "bluesky",
    [string]$ExpectedBranch = "feature/mvp1-database-foundation",
    [int]$LocalPort = 0,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest
$script:Results = [System.Collections.Generic.List[object]]::new()
$script:TunnelProcess = $null
$script:BaseUrl = $null
$script:RunLogPath = $null
$script:FinalStatus = "BLOCKED"
$script:RemoteCommit = "unknown"
$startedAt = Get-Date
$runId = Get-Date -Format "yyyyMMdd-HHmmss"

function Write-RunLog {
    param([string]$Message, [ValidateSet("INFO","PASS","WARN","FAIL")][string]$Level = "INFO")
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [$Level] $Message"
    Add-Content -LiteralPath $script:RunLogPath -Value $line -Encoding utf8
    $color = switch ($Level) { "PASS" {"Green"} "WARN" {"Yellow"} "FAIL" {"Red"} default {"Gray"} }
    Write-Host $line -ForegroundColor $color
}

function Stop-Blocked {
    param([string]$Message)
    throw "BLOCKED: $Message"
}

function Invoke-RemoteCommand {
    param([string]$Command)
    $output = & ssh -p $SshPort -o BatchMode=yes -o ConnectTimeout=15 "$SshUser@$SshHost" $Command 2>&1
    $code = $LASTEXITCODE
    return [pscustomobject]@{ ExitCode = $code; Output = @($output | ForEach-Object { [string]$_ }) }
}

function ConvertTo-RemoteBase64 {
    param([string]$Text)
    $cr = [string][char]13
    $lf = [string][char]10
    $normalized = $Text.Replace($cr + $lf, $lf).Replace($cr, $lf)
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($normalized))
}

function Add-TestResult {
    param(
        [string]$TestId, [string]$Description, [int]$ExpectedStatus,
        [int]$ActualStatus, [bool]$Passed, [string]$Detail
    )
    $script:Results.Add([pscustomobject]@{
        TestId = $TestId
        Description = $Description
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $ActualStatus
        Passed = $Passed
        Detail = $Detail
    })
    $level = if ($Passed) { "PASS" } else { "FAIL" }
    Write-RunLog "$TestId - $Description - expected HTTP $ExpectedStatus; actual HTTP $ActualStatus; $Detail" $level
}

function Invoke-AssetGet {
    param(
        [Guid]$BuildingId, [Guid]$AssetId, [string]$UserId,
        [ValidateSet("Valid","Missing","Malformed")][string]$HeaderMode = "Valid"
    )
    $uri = "$($script:BaseUrl)/api/v1/buildings/$BuildingId/assets/$AssetId"
    $client = [System.Net.Http.HttpClient]::new()
    $client.Timeout = [TimeSpan]::FromSeconds(30)
    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $uri)
    $response = $null
    try {
        if ($HeaderMode -eq "Valid") {
            [void]$request.Headers.TryAddWithoutValidation("X-Development-Acting-User-Id", $UserId)
        }
        elseif ($HeaderMode -eq "Malformed") {
            [void]$request.Headers.TryAddWithoutValidation("X-Development-Acting-User-Id", "not-a-guid")
        }
        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        return [pscustomobject]@{
            Uri = $uri
            StatusCode = [int]$response.StatusCode
            Body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            TransportError = $null
        }
    }
    catch {
        return [pscustomobject]@{
            Uri = $uri
            StatusCode = 0
            Body = ""
            TransportError = $_.Exception.GetBaseException().Message
        }
    }
    finally {
        if ($null -ne $response) { $response.Dispose() }
        $request.Dispose()
        $client.Dispose()
    }
}

function Get-JsonErrorCode {
    param([string]$Body)
    try {
        $json = ConvertFrom-Json -InputObject $Body -AsHashtable -Depth 20 -ErrorAction Stop
        return [string]$json["error"]
    }
    catch { return $null }
}

function Start-ApiTunnel {
    if ($script:LocalPort -eq 0) {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $script:LocalPort = [int]$listener.LocalEndpoint.Port
        $listener.Stop()
    }

    $stdoutPath = Join-Path $OutputDirectory "asset-detail-ssh-$runId.out"
    $stderrPath = Join-Path $OutputDirectory "asset-detail-ssh-$runId.err"
    $sshArgs = @(
        "-N", "-L", "127.0.0.1:$($script:LocalPort):127.0.0.1:8080",
        "-p", [string]$SshPort, "-o", "BatchMode=yes",
        "-o", "ExitOnForwardFailure=yes", "-o", "ServerAliveInterval=30",
        "$SshUser@$SshHost"
    )
    $script:TunnelProcess = Start-Process -FilePath "ssh" -ArgumentList $sshArgs -PassThru -WindowStyle Hidden -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
    $script:BaseUrl = "http://127.0.0.1:$($script:LocalPort)"
    $deadline = (Get-Date).AddSeconds(20)
    $connected = $false

    while ((Get-Date) -lt $deadline) {
        if ($script:TunnelProcess.HasExited) {
            $errorText = if (Test-Path -LiteralPath $stderrPath) { Get-Content -LiteralPath $stderrPath -Raw } else { "" }
            Stop-Blocked "SSH tunnel exited before it became ready. $errorText"
        }
        $tcp = [System.Net.Sockets.TcpClient]::new()
        try {
            $tcp.Connect("127.0.0.1", $script:LocalPort)
            $connected = $true
            break
        }
        catch { Start-Sleep -Milliseconds 250 }
        finally { $tcp.Dispose() }
    }

    if (-not $connected) { Stop-Blocked "SSH tunnel did not become ready on local port $($script:LocalPort)." }
    Write-RunLog "SSH tunnel established on local port $($script:LocalPort)." "PASS"
}

try {
    if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
        Stop-Blocked "OpenSSH client was not found. Install or enable the Windows OpenSSH Client."
    }
    if ($SshPort -lt 1 -or $SshPort -gt 65535) { Stop-Blocked "SshPort must be between 1 and 65535." }
    if (-not (Test-Path -LiteralPath $OutputDirectory)) {
        New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    }
    $script:RunLogPath = Join-Path $OutputDirectory "runner-asset-detail-api-$runId.log"
    New-Item -ItemType File -Path $script:RunLogPath -Force | Out-Null

    Write-RunLog "Starting read-only asset detail API verification."
    Write-RunLog "Target SSH host: $SshUser@$SshHost port $SshPort."
    Write-RunLog "Expected branch: $ExpectedBranch."
    Write-RunLog "Expected database: $ExpectedDatabaseName."

    $apiState = Invoke-RemoteCommand "docker inspect --format '{{.State.Running}}' '$ApiContainerName'"
    if ($apiState.ExitCode -ne 0 -or ($apiState.Output -join "").Trim() -ne "true") {
        Stop-Blocked "API container '$ApiContainerName' is not running."
    }
    $dbState = Invoke-RemoteCommand "docker inspect --format '{{.State.Running}}' '$DatabaseContainerName'"
    if ($dbState.ExitCode -ne 0 -or ($dbState.Output -join "").Trim() -ne "true") {
        Stop-Blocked "PostgreSQL container '$DatabaseContainerName' is not running."
    }

    $gitCommand = 'mount_source=$(docker inspect --format ''{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}'' "' + $ApiContainerName + '"); ' +
        'if [ -z "$mount_source" ]; then echo "No Docker /workspace mount found."; exit 23; fi; ' +
        'branch=$(git -C "$mount_source" branch --show-current); commit=$(git -C "$mount_source" rev-parse HEAD); ' +
        'echo "__BRANCH__=$branch"; echo "__COMMIT__=$commit"; ' +
        '[ "$branch" = "' + $ExpectedBranch + '" ] || { echo "Unexpected branch."; exit 21; }'
    $gitResult = Invoke-RemoteCommand $gitCommand
    if ($gitResult.ExitCode -eq 21) { Stop-Blocked "Remote source checkout is not on '$ExpectedBranch'." }
    if ($gitResult.ExitCode -ne 0) { Stop-Blocked "Could not verify the remote Git checkout: $($gitResult.Output -join ' ')" }
    foreach ($line in $gitResult.Output) {
        if ($line -match '^__COMMIT__=(.*)$') { $script:RemoteCommit = $Matches[1].Trim() }
    }
    Write-RunLog "Remote source commit: $($script:RemoteCommit)."

    $discoverySql = @'
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
WITH active_assignments AS MATERIALIZED (
    SELECT assignment.building_id, assignment.user_id
    FROM public.building_admin_assignments AS assignment
    INNER JOIN public.users AS app_user ON app_user.id = assignment.user_id
    WHERE lower(app_user.status) = 'active'
      AND assignment.effective_from <= transaction_timestamp()
      AND (assignment.effective_to IS NULL OR assignment.effective_to > transaction_timestamp())
),
target AS MATERIALIZED (
    SELECT building.id AS building_id, assignment.user_id
    FROM public.buildings AS building
    INNER JOIN active_assignments AS assignment ON assignment.building_id = building.id
    WHERE EXISTS (SELECT 1 FROM public.assets AS asset WHERE asset.building_id = building.id)
    ORDER BY building.created_at, building.id
    LIMIT 1
),
non_admin AS MATERIALIZED (
    SELECT app_user.id AS user_id
    FROM public.users AS app_user
    CROSS JOIN target
    WHERE lower(app_user.status) = 'active'
      AND NOT EXISTS (
          SELECT 1
          FROM public.building_admin_assignments AS assignment
          WHERE assignment.building_id = target.building_id
            AND assignment.user_id = app_user.id
            AND assignment.effective_from <= transaction_timestamp()
            AND (assignment.effective_to IS NULL OR assignment.effective_to > transaction_timestamp())
      )
    ORDER BY app_user.created_at, app_user.id
    LIMIT 1
)
SELECT json_build_object(
    'databaseName', current_database(),
    'buildingId', target.building_id,
    'actingUserId', target.user_id,
    'asset', json_build_object(
        'id', asset.id,
        'buildingId', asset.building_id,
        'assetCode', asset.asset_code,
        'name', asset.name,
        'assetType', asset.asset_type,
        'category', asset.category,
        'description', asset.description,
        'status', asset.status,
        'createdAt', asset.created_at,
        'updatedAt', asset.updated_at
    ),
    'nonAdminUserId', (SELECT user_id FROM non_admin),
    'otherBuildingAssetId', (
        SELECT other_asset.id
        FROM public.assets AS other_asset
        WHERE other_asset.building_id <> target.building_id
        ORDER BY other_asset.building_id, other_asset.asset_code, other_asset.id
        LIMIT 1
    )
)::text
FROM target
INNER JOIN public.assets AS asset ON asset.building_id = target.building_id
ORDER BY asset.asset_code, asset.id
LIMIT 1;
COMMIT;
'@

    $sql64 = ConvertTo-RemoteBase64 $discoverySql
    $psql = 'docker exec -i ' + $DatabaseContainerName + ' sh -lc ''exec psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'''
    $sqlCommand = "printf '%s' '$sql64' | base64 -d | $psql"
    $sqlResult = Invoke-RemoteCommand $sqlCommand
    if ($sqlResult.ExitCode -ne 0) { Stop-Blocked "Read-only fixture query failed: $($sqlResult.Output -join ' ')" }

    $jsonLine = $sqlResult.Output | Where-Object { $_.TrimStart().StartsWith("{") } | Select-Object -Last 1
    if ([string]::IsNullOrWhiteSpace($jsonLine)) {
        Stop-Blocked "No building with an asset and a currently active Building Administrator was found."
    }
    $fixture = ConvertFrom-Json -InputObject $jsonLine -AsHashtable -Depth 20 -ErrorAction Stop
    if ([string]$fixture["databaseName"] -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database safety check failed. Expected '$ExpectedDatabaseName'; connected to '$($fixture["databaseName"])'."
    }

    $buildingId = [Guid]::Empty
    $actingUserId = [Guid]::Empty
    $assetId = [Guid]::Empty
    if (-not [Guid]::TryParse([string]$fixture["buildingId"], [ref]$buildingId) -or $buildingId -eq [Guid]::Empty) { Stop-Blocked "Fixture building ID is invalid." }
    if (-not [Guid]::TryParse([string]$fixture["actingUserId"], [ref]$actingUserId) -or $actingUserId -eq [Guid]::Empty) { Stop-Blocked "Fixture administrator ID is invalid." }
    $asset = $fixture["asset"]
    if ($asset -isnot [System.Collections.IDictionary]) { Stop-Blocked "No asset fixture was returned." }
    if (-not [Guid]::TryParse([string]$asset["id"], [ref]$assetId) -or $assetId -eq [Guid]::Empty) { Stop-Blocked "Fixture asset ID is invalid." }

    $nonAdminUserId = [Guid]::NewGuid()
    if ($null -ne $fixture["nonAdminUserId"]) {
        $id = [Guid]::Empty
        if ([Guid]::TryParse([string]$fixture["nonAdminUserId"], [ref]$id) -and $id -ne [Guid]::Empty) { $nonAdminUserId = $id }
    }
    $otherBuildingAssetId = $null
    if ($null -ne $fixture["otherBuildingAssetId"]) {
        $id = [Guid]::Empty
        if ([Guid]::TryParse([string]$fixture["otherBuildingAssetId"], [ref]$id) -and $id -ne [Guid]::Empty) { $otherBuildingAssetId = $id }
    }

    Write-RunLog "Database safety check passed: $ExpectedDatabaseName." "PASS"
    Write-RunLog "Selected building $buildingId and administrator $actingUserId."
    Write-RunLog "Selected asset $assetId ($($asset["assetCode"]))."
    if ($null -eq $fixture["nonAdminUserId"]) { Write-RunLog "No active non-admin fixture; generated a non-persisted GUID." "WARN" }
    if ($null -eq $otherBuildingAssetId) { Write-RunLog "No asset from a second building; cross-building scenario will be skipped." "WARN" }

    Start-ApiTunnel
    Invoke-RestMethod -Uri "$($script:BaseUrl)/health/live" -Method Get -TimeoutSec 15 -ErrorAction Stop | Out-Null
    Write-RunLog "API liveness endpoint responded successfully." "PASS"

    $detail = Invoke-AssetGet $buildingId $assetId ([string]$actingUserId)
    $detailPassed = $detail.StatusCode -eq 200
    $detailText = "GET $($detail.Uri)"
    if ($null -ne $detail.TransportError) {
        $detailPassed = $false
        $detailText = $detail.TransportError
    }
    elseif ($detail.StatusCode -eq 200) {
        try {
            $actual = ConvertFrom-Json -InputObject $detail.Body -AsHashtable -Depth 20 -ErrorAction Stop
            $keys = @("id","buildingId","assetCode","name","assetType","category","description","status","createdAt","updatedAt")
            foreach ($key in $keys) {
                if ($actual.Keys -notcontains $key) {
                    $detailPassed = $false
                    $detailText = "Response is missing '$key'."
                    break
                }
            }
            if ($detailPassed) {
                foreach ($key in @("id","buildingId","assetCode","name","assetType","category","description","status")) {
                    if ([string]$actual[$key] -cne [string]$asset[$key]) {
                        $detailPassed = $false
                        $detailText = "Response property '$key' does not match PostgreSQL."
                        break
                    }
                }
            }
            if ($detailPassed) {
                $c1 = [DateTimeOffset]::Parse([string]$asset["createdAt"]).UtcDateTime.Ticks
                $c2 = [DateTimeOffset]::Parse([string]$actual["createdAt"]).UtcDateTime.Ticks
                $u1 = [DateTimeOffset]::Parse([string]$asset["updatedAt"]).UtcDateTime.Ticks
                $u2 = [DateTimeOffset]::Parse([string]$actual["updatedAt"]).UtcDateTime.Ticks
                if ($c1 -ne $c2 -or $u1 -ne $u2) {
                    $detailPassed = $false
                    $detailText = "Response timestamps do not match PostgreSQL."
                }
                else { $detailText = "Every response field and timestamp matches the read-only PostgreSQL fixture." }
            }
        }
        catch {
            $detailPassed = $false
            $detailText = "Could not validate JSON response: $($_.Exception.Message)"
        }
    }
    else {
        $detailPassed = $false
        $detailText = "Expected HTTP 200; received HTTP $($detail.StatusCode)."
    }
    Add-TestResult "AST-API-DETAIL-001" "Active building administrator retrieves the exact asset in the requested building" 200 $detail.StatusCode $detailPassed $detailText

    $missing = Invoke-AssetGet $buildingId $assetId $null "Missing"
    Add-TestResult "AST-API-AUTH-DETAIL-001" "Missing acting-user header is rejected" 401 $missing.StatusCode ($missing.StatusCode -eq 401 -and $null -eq $missing.TransportError) "Missing development identity header."

    $malformed = Invoke-AssetGet $buildingId $assetId $null "Malformed"
    Add-TestResult "AST-API-AUTH-DETAIL-002" "Malformed acting-user header is rejected" 401 $malformed.StatusCode ($malformed.StatusCode -eq 401 -and $null -eq $malformed.TransportError) "Malformed development identity header."

    $forbidden = Invoke-AssetGet $buildingId $assetId ([string]$nonAdminUserId)
    $forbiddenCode = Get-JsonErrorCode $forbidden.Body
    Add-TestResult "AST-API-DETAIL-002" "User without an active building administrator assignment is forbidden" 403 $forbidden.StatusCode ($forbidden.StatusCode -eq 403 -and $forbiddenCode -ceq "forbidden") "Expected error code 'forbidden'; received '$forbiddenCode'."

    $missingAssetId = [Guid]::NewGuid()
    $missingAsset = Invoke-AssetGet $buildingId $missingAssetId ([string]$actingUserId)
    $missingCode = Get-JsonErrorCode $missingAsset.Body
    Add-TestResult "AST-API-DETAIL-003" "Unknown asset ID returns asset_not_found" 404 $missingAsset.StatusCode ($missingAsset.StatusCode -eq 404 -and $missingCode -ceq "asset_not_found") "Expected error code 'asset_not_found'; received '$missingCode'."

    if ($null -ne $otherBuildingAssetId) {
        $cross = Invoke-AssetGet $buildingId $otherBuildingAssetId ([string]$actingUserId)
        $crossCode = Get-JsonErrorCode $cross.Body
        Add-TestResult "AST-API-DETAIL-004" "Asset belonging to another building is not disclosed" 404 $cross.StatusCode ($cross.StatusCode -eq 404 -and $crossCode -ceq "asset_not_found") "Expected error code 'asset_not_found'; received '$crossCode'."
    }

    $failed = @($script:Results | Where-Object { -not $_.Passed }).Count
    $script:FinalStatus = if ($failed -eq 0) { "PASS" } else { "FAIL" }
    Write-RunLog "Scenarios executed: $($script:Results.Count); passed: $($script:Results.Count - $failed); failed: $failed."
}
catch {
    $message = $_.Exception.GetBaseException().Message
    if ($message.StartsWith("BLOCKED: ")) {
        $script:FinalStatus = "BLOCKED"
        $message = $message.Substring(9)
    }
    else { $script:FinalStatus = "FAIL" }

    if ($null -ne $script:RunLogPath -and (Test-Path -LiteralPath $script:RunLogPath)) {
        $level = if ($script:FinalStatus -eq "BLOCKED") { "WARN" } else { "FAIL" }
        Write-RunLog $message $level
    }
    else { Write-Host $message -ForegroundColor Red }
}
finally {
    if ($null -ne $script:TunnelProcess -and -not $script:TunnelProcess.HasExited) {
        Stop-Process -Id $script:TunnelProcess.Id -Force -ErrorAction SilentlyContinue
        Write-Host "SSH tunnel closed."
    }

    if ($null -ne $script:RunLogPath -and (Test-Path -LiteralPath $script:RunLogPath)) {
        $duration = (Get-Date) - $startedAt
        Write-RunLog "Completed: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz'))."
        Write-RunLog ("Duration: {0:hh\:mm\:ss}" -f $duration)
        Write-RunLog "Remote source commit: $($script:RemoteCommit)."
        Write-RunLog "Final status: $($script:FinalStatus)."
        Write-RunLog "Evidence log: $($script:RunLogPath)."
        Write-Host ""
        Write-Host "ASSET DETAIL API TEST SUMMARY" -ForegroundColor Cyan
        $statusColor = if ($script:FinalStatus -eq "PASS") { "Green" } elseif ($script:FinalStatus -eq "FAIL") { "Red" } else { "Yellow" }
        Write-Host "Status: $($script:FinalStatus)" -ForegroundColor $statusColor
        Write-Host "Scenarios executed: $($script:Results.Count)"
        Write-Host "Scenarios passed: $(@($script:Results | Where-Object { $_.Passed }).Count)"
        Write-Host "Scenarios failed: $(@($script:Results | Where-Object { -not $_.Passed }).Count)"
        Write-Host "Log: $($script:RunLogPath)"
    }
}

switch ($script:FinalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    default { exit 3 }
}
