[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1,65535)][int]$SshPort = 22,
    [string]$ApiContainerName = "bluesky_backend",
    [string]$DatabaseContainerName = "bluesky_postgres",
    [string]$ExpectedDatabaseName = "bluesky",
    [string]$ExpectedBranch = "feature/mvp1-database-foundation",
    [ValidateRange(1,65535)][int]$LocalPort = 8080,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results"),
    [Parameter(Mandatory)][ValidateSet("YES")][string]$ConfirmTemporaryAssetWrite
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$script:Results = [System.Collections.Generic.List[object]]::new()
$script:TunnelProcess = $null
$script:BaseUrl = $null
$script:RunLogPath = $null
$script:RemoteCommit = "unknown"
$script:FinalStatus = "BLOCKED"
$script:RestoreRequired = $false
$script:RestoreSucceeded = $true
$script:HadUnhandledFailure = $false
$script:OriginalAsset = $null
$script:BuildingId = [Guid]::Empty
$script:ActingUserId = [Guid]::Empty
$script:AssetId = [Guid]::Empty
$startedAt = Get-Date
$runId = Get-Date -Format "yyyyMMdd-HHmmss"

function Write-RunLog {
    param([string]$Message,[ValidateSet("INFO","PASS","WARN","FAIL","SKIP")][string]$Level="INFO")
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')] [$Level] $Message"
    if ($null -ne $script:RunLogPath) {
        Add-Content -LiteralPath $script:RunLogPath -Value $line -Encoding utf8
    }
    $color = switch ($Level) { "PASS" {"Green"} "WARN" {"Yellow"} "FAIL" {"Red"} "SKIP" {"DarkYellow"} default {"Gray"} }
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
    return [pscustomobject]@{ ExitCode=$code; Output=@($output | ForEach-Object { [string]$_ }) }
}

function ConvertTo-RemoteBase64 {
    param([string]$Text)
    $cr = [string][char]13
    $lf = [string][char]10
    $normalized = $Text.Replace($cr+$lf,$lf).Replace($cr,$lf)
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($normalized))
}

function Add-TestResult {
    param(
        [string]$TestId,[string]$Description,[int]$ExpectedStatus,
        [int]$ActualStatus,[ValidateSet("PASS","FAIL","SKIP")][string]$Status,
        [string]$Detail
    )
    $script:Results.Add([pscustomobject]@{
        TestId=$TestId; Description=$Description; ExpectedStatus=$ExpectedStatus
        ActualStatus=$ActualStatus; Status=$Status; Passed=($Status -eq "PASS"); Detail=$Detail
    })
    Write-RunLog "$TestId - $Description - expected HTTP $ExpectedStatus; actual HTTP $ActualStatus; $Detail" $Status
}

function Invoke-AssetPut {
    param(
        [Guid]$RequestBuildingId,[Guid]$RequestAssetId,
        [string]$RequestUserId,[System.Collections.IDictionary]$Payload,
        [ValidateSet("Valid","Missing","Malformed")][string]$HeaderMode="Valid"
    )
    $uri = "$($script:BaseUrl)/api/v1/buildings/$RequestBuildingId/assets/$RequestAssetId"
    $client = [System.Net.Http.HttpClient]::new()
    $client.Timeout = [TimeSpan]::FromSeconds(30)
    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Put,$uri)
    $response = $null
    try {
        if ($HeaderMode -eq "Valid") {
            [void]$request.Headers.TryAddWithoutValidation("X-Development-Acting-User-Id",$RequestUserId)
        }
        elseif ($HeaderMode -eq "Malformed") {
            [void]$request.Headers.TryAddWithoutValidation("X-Development-Acting-User-Id","not-a-guid")
        }
        $json = ConvertTo-Json -InputObject $Payload -Depth 10 -Compress
        $request.Content = [System.Net.Http.StringContent]::new(
            $json,[System.Text.Encoding]::UTF8,"application/json")
        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        return [pscustomobject]@{
            Uri=$uri
            StatusCode=[int]$response.StatusCode
            Body=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            TransportError=$null
        }
    }
    catch {
        return [pscustomobject]@{
            Uri=$uri; StatusCode=0; Body=""
            TransportError=$_.Exception.GetBaseException().Message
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
    if ($LocalPort -eq 8080) {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback,0)
        $listener.Start()
        $script:LocalPort = [int]$listener.LocalEndpoint.Port
        $listener.Stop()
    }
    else { $script:LocalPort = $LocalPort }

    $stdoutPath = Join-Path $OutputDirectory "asset-update-ssh-$runId.out"
    $stderrPath = Join-Path $OutputDirectory "asset-update-ssh-$runId.err"
    $sshArgs = @(
        "-N","-L","127.0.0.1:$($script:LocalPort):127.0.0.1:8080",
        "-p",[string]$SshPort,"-o","BatchMode=yes",
        "-o","ExitOnForwardFailure=yes","-o","ServerAliveInterval=30",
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
            $tcp.Connect("127.0.0.1",$script:LocalPort)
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
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    $script:RunLogPath = Join-Path $OutputDirectory "runner-asset-update-api-$runId.log"
    New-Item -ItemType File -Path $script:RunLogPath -Force | Out-Null

    Write-RunLog "Starting guarded asset PUT API verification."
    Write-RunLog "A single dedicated test asset (ASTAPI-* or TEST- code) will be temporarily modified and restored; lifecycle status and asset type will not be changed."
    Write-RunLog "Explicit write confirmation: $ConfirmTemporaryAssetWrite."
    Write-RunLog "Target SSH: ${SshUser}@${SshHost}:$SshPort; expected branch: $ExpectedBranch; database: $ExpectedDatabaseName."

    if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
        Stop-Blocked "OpenSSH client was not found. Install or enable Windows OpenSSH Client."
    }

    foreach ($container in @($ApiContainerName,$DatabaseContainerName)) {
        $state = Invoke-RemoteCommand "docker inspect --format '{{.State.Running}}' '$container'"
        if ($state.ExitCode -ne 0 -or ($state.Output -join "").Trim() -ne "true") {
            Stop-Blocked "Required container '$container' is not running."
        }
    }

    $gitCommand = 'mount_source=$(docker inspect --format ''{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}'' "'+$ApiContainerName+'"); '+
        'if [ -z "$mount_source" ]; then echo "No Docker /workspace mount found."; exit 23; fi; '+
        'branch=$(git -C "$mount_source" branch --show-current); commit=$(git -C "$mount_source" rev-parse HEAD); '+
        'echo "__BRANCH__=$branch"; echo "__COMMIT__=$commit"; '+
        '[ "$branch" = "'+$ExpectedBranch+'" ] || { echo "Unexpected branch."; exit 21; }'
    $gitResult = Invoke-RemoteCommand $gitCommand
    if ($gitResult.ExitCode -eq 21) { Stop-Blocked "Remote source checkout is not on '$ExpectedBranch'." }
    if ($gitResult.ExitCode -ne 0) { Stop-Blocked "Could not verify remote source checkout: $($gitResult.Output -join ' ')" }
    foreach ($line in $gitResult.Output) {
        if ($line -match '^__COMMIT__=(.*)$') { $script:RemoteCommit = $Matches[1].Trim() }
    }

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
    SELECT building.id AS building_id, assignment.user_id,
           asset.id AS asset_id, asset.asset_code, asset.name, asset.asset_type,
           asset.category, asset.description, asset.status,
           asset.created_at, asset.updated_at
    FROM public.buildings AS building
    INNER JOIN active_assignments AS assignment ON assignment.building_id = building.id
    INNER JOIN public.assets AS asset
        ON asset.building_id = building.id
       AND (asset.asset_code ILIKE 'ASTAPI-%' OR asset.asset_code ILIKE 'TEST-%')
    ORDER BY building.created_at, building.id, asset.asset_code, asset.id
    LIMIT 1
)
SELECT json_build_object(
    'databaseName', current_database(),
    'buildingId', target.building_id,
    'actingUserId', target.user_id,
    'asset', json_build_object(
        'id', target.asset_id, 'assetCode', target.asset_code, 'name', target.name,
        'assetType', target.asset_type, 'category', target.category,
        'description', target.description, 'status', target.status,
        'createdAt', target.created_at, 'updatedAt', target.updated_at
    ),
    'duplicateAssetCode', (
        SELECT other.asset_code FROM public.assets AS other
        WHERE other.building_id = target.building_id AND other.id <> target.asset_id
        ORDER BY other.asset_code, other.id LIMIT 1
    )
)::text
FROM target;
COMMIT;
'@
    $sql64 = ConvertTo-RemoteBase64 $discoverySql
    $psql = 'docker exec -i '+$DatabaseContainerName+' sh -lc ''exec psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'''
    $sqlCommand = "printf '%s' '$sql64' | base64 -d | $psql"
    $sqlResult = Invoke-RemoteCommand $sqlCommand
    if ($sqlResult.ExitCode -ne 0) { Stop-Blocked "Read-only fixture query failed: $($sqlResult.Output -join ' ')" }
    $jsonLine = $sqlResult.Output | Where-Object { $_.TrimStart().StartsWith("{") } | Select-Object -Last 1
    if ([string]::IsNullOrWhiteSpace($jsonLine)) {
        Stop-Blocked "No asset with an active Building Administrator was found."
    }
    $fixture = ConvertFrom-Json -InputObject $jsonLine -AsHashtable -Depth 20 -ErrorAction Stop
    if ([string]$fixture["databaseName"] -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database safety check failed. Expected '$ExpectedDatabaseName'; found '$($fixture["databaseName"])'."
    }

    if (-not [Guid]::TryParse([string]$fixture["buildingId"],[ref]$script:BuildingId) -or $script:BuildingId -eq [Guid]::Empty) {
        Stop-Blocked "Fixture building ID is invalid."
    }
    if (-not [Guid]::TryParse([string]$fixture["actingUserId"],[ref]$script:ActingUserId) -or $script:ActingUserId -eq [Guid]::Empty) {
        Stop-Blocked "Fixture administrator ID is invalid."
    }
    $script:OriginalAsset = $fixture["asset"]
    if ($script:OriginalAsset -isnot [System.Collections.IDictionary]) { Stop-Blocked "Asset fixture was not returned." }
    if (-not [Guid]::TryParse([string]$script:OriginalAsset["id"],[ref]$script:AssetId) -or $script:AssetId -eq [Guid]::Empty) {
        Stop-Blocked "Fixture asset ID is invalid."
    }

    Start-ApiTunnel
    Invoke-RestMethod -Uri "$($script:BaseUrl)/health/live" -Method Get -TimeoutSec 15 -ErrorAction Stop | Out-Null
    Write-RunLog "API liveness check passed." "PASS"
    Write-RunLog "Selected building $($script:BuildingId), administrator $($script:ActingUserId), asset $($script:AssetId)."

    $validCurrentPayload = @{
        AssetCode=[string]$script:OriginalAsset["assetCode"]
        Name=[string]$script:OriginalAsset["name"]
        AssetType=[string]$script:OriginalAsset["assetType"]
        Category=[string]$script:OriginalAsset["category"]
        Description=$script:OriginalAsset["description"]
        Status=[string]$script:OriginalAsset["status"]
    }
    $invalidPayload = $validCurrentPayload.Clone()
    $invalidPayload["Status"] = "NotAStatus"
    $invalid = Invoke-AssetPut $script:BuildingId $script:AssetId ([string]$script:ActingUserId) $invalidPayload
    $invalidCode = Get-JsonErrorCode $invalid.Body
    Add-TestResult "AST-API-UPD-001" "Unsupported lifecycle status is rejected without changing the asset" 400 $invalid.StatusCode $(if ($invalid.StatusCode -eq 400 -and $invalidCode -eq "invalid_asset_status") {"PASS"} else {"FAIL"}) "Expected invalid_asset_status; received '$invalidCode'."

    $missingHeader = Invoke-AssetPut $script:BuildingId $script:AssetId "" $validCurrentPayload "Missing"
    Add-TestResult "AST-API-UPD-002" "Missing Development acting-user header is rejected" 401 $missingHeader.StatusCode $(if ($missingHeader.StatusCode -eq 401) {"PASS"} else {"FAIL"}) "Missing identity header."

    $malformedHeader = Invoke-AssetPut $script:BuildingId $script:AssetId "" $validCurrentPayload "Malformed"
    Add-TestResult "AST-API-UPD-003" "Malformed Development acting-user header is rejected" 401 $malformedHeader.StatusCode $(if ($malformedHeader.StatusCode -eq 401) {"PASS"} else {"FAIL"}) "Malformed identity header."

    $nonAdminId = [Guid]::NewGuid()
    $forbidden = Invoke-AssetPut $script:BuildingId $script:AssetId ([string]$nonAdminId) $validCurrentPayload
    $forbiddenCode = Get-JsonErrorCode $forbidden.Body
    Add-TestResult "AST-API-UPD-004" "User without a Building Administrator assignment cannot update the asset" 403 $forbidden.StatusCode $(if ($forbidden.StatusCode -eq 403 -and $forbiddenCode -eq "forbidden") {"PASS"} else {"FAIL"}) "Expected forbidden; received '$forbiddenCode'."

    $missingAsset = Invoke-AssetPut $script:BuildingId ([Guid]::NewGuid()) ([string]$script:ActingUserId) $validCurrentPayload
    $missingCode = Get-JsonErrorCode $missingAsset.Body
    Add-TestResult "AST-API-UPD-005" "Unknown asset ID returns asset_not_found" 404 $missingAsset.StatusCode $(if ($missingAsset.StatusCode -eq 404 -and $missingCode -eq "asset_not_found") {"PASS"} else {"FAIL"}) "Expected asset_not_found; received '$missingCode'."

    if (-not [string]::IsNullOrWhiteSpace([string]$fixture["duplicateAssetCode"])) {
        $duplicatePayload = @{
            AssetCode=[string]$fixture["duplicateAssetCode"]
            Name=[string]$script:OriginalAsset["name"]
            AssetType=[string]$script:OriginalAsset["assetType"]
            Category=[string]$script:OriginalAsset["category"]
            Description=$script:OriginalAsset["description"]
            Status=[string]$script:OriginalAsset["status"]
        }
        $duplicate = Invoke-AssetPut $script:BuildingId $script:AssetId ([string]$script:ActingUserId) $duplicatePayload
        $duplicateCode = Get-JsonErrorCode $duplicate.Body
        Add-TestResult "AST-API-UPD-006" "Duplicate asset code in the same building returns conflict" 409 $duplicate.StatusCode $(if ($duplicate.StatusCode -eq 409 -and $duplicateCode -eq "duplicate_asset_code") {"PASS"} else {"FAIL"}) "Expected duplicate_asset_code; received '$duplicateCode'."
    }
    else {
        Add-TestResult "AST-API-UPD-006" "Duplicate asset code in the same building returns conflict" 409 0 "SKIP" "No second asset exists in the selected building."
    }

    $temporaryCode = "TMP-UPD-" + [Guid]::NewGuid().ToString("N").Substring(0,8).ToUpperInvariant()
    $temporaryPayload = @{
        AssetCode=$temporaryCode
        Name="Temporary API update verification"
        AssetType=[string]$script:OriginalAsset["assetType"]
        Category="Other"
        Description="Temporary value written by runner-asset-update-api; restored in finally."
        Status=[string]$script:OriginalAsset["status"]
    }
    $script:RestoreRequired = $true
    $updated = Invoke-AssetPut $script:BuildingId $script:AssetId ([string]$script:ActingUserId) $temporaryPayload
    $updatePassed = $updated.StatusCode -eq 200
    $updateDetail = "PUT $($updated.Uri)"
    if ($null -ne $updated.TransportError) {
        $updatePassed = $false
        $updateDetail = $updated.TransportError
    }
    elseif ($updated.StatusCode -eq 200) {
        try {
            $body = ConvertFrom-Json -InputObject $updated.Body -AsHashtable -Depth 20 -ErrorAction Stop
            foreach ($key in @("id","assetCode","name","assetType","category","description","status")) {
                if ([string]$body[$key] -cne [string]$temporaryPayload[$key]) {
                    $updatePassed = $false
                    $updateDetail = "Response field '$key' did not match the temporary update payload."
                    break
                }
            }
        }
        catch {
            $updatePassed = $false
            $updateDetail = "Could not parse update response: $($_.Exception.Message)"
        }
    }
    else {
        $updatePassed = $false
        $updateDetail = "Expected HTTP 200; received $($updated.StatusCode)."
    }
    Add-TestResult "AST-API-UPD-007" "Active Building Administrator can update mutable asset fields through PUT" 200 $updated.StatusCode $(if ($updatePassed) {"PASS"} else {"FAIL"}) $updateDetail
}
catch {
    $message = $_.Exception.GetBaseException().Message
    if ($message.StartsWith("BLOCKED: ")) {
        $script:FinalStatus = "BLOCKED"
        $message = $message.Substring(9)
    }
    else {
        $script:FinalStatus = "FAIL"
        $script:HadUnhandledFailure = $true
    }
    Write-RunLog $message $(if ($script:FinalStatus -eq "BLOCKED") {"WARN"} else {"FAIL"})
}
finally {
    if ($script:RestoreRequired -and $null -ne $script:OriginalAsset) {
        try {
            if ($null -ne $script:BaseUrl -and [string]$script:OriginalAsset["id"]) {
                $restorePayload = @{
                    AssetCode=[string]$script:OriginalAsset["assetCode"]
                    Name=[string]$script:OriginalAsset["name"]
                    AssetType=[string]$script:OriginalAsset["assetType"]
                    Category=[string]$script:OriginalAsset["category"]
                    Description=$script:OriginalAsset["description"]
                    Status=[string]$script:OriginalAsset["status"]
                }
                $restored = Invoke-AssetPut $script:BuildingId $script:AssetId ([string]$script:ActingUserId) $restorePayload
                $restoreOk = $restored.StatusCode -eq 200 -and $null -eq $restored.TransportError
                $script:RestoreSucceeded = $restoreOk
                Add-TestResult "AST-API-UPD-008" "Original non-lifecycle asset fields are restored" 200 $restored.StatusCode $(if ($restoreOk) {"PASS"} else {"FAIL"}) "The original AssetCode, Name, Type, Category, Description and Status were resubmitted."
            }
            else {
                $script:RestoreSucceeded = $false
                Write-RunLog "RESTORE FAILED: API tunnel was unavailable; inspect asset $($script:AssetId) manually and restore original values." "FAIL"
            }
        }
        catch {
            $script:RestoreSucceeded = $false
            Write-RunLog "RESTORE FAILED: $($_.Exception.GetBaseException().Message). Manually inspect asset $($script:AssetId)." "FAIL"
        }
    }

    if ($null -ne $script:TunnelProcess -and -not $script:TunnelProcess.HasExited) {
        Stop-Process -Id $script:TunnelProcess.Id -Force -ErrorAction SilentlyContinue
        Write-RunLog "SSH tunnel closed."
    }

    if ($null -ne $script:RunLogPath -and (Test-Path -LiteralPath $script:RunLogPath)) {
        $failed = @($script:Results | Where-Object { $_.Status -eq "FAIL" }).Count
        if ($script:FinalStatus -ne "BLOCKED") {
            $script:FinalStatus = if (-not $script:HadUnhandledFailure -and $failed -eq 0 -and $script:RestoreSucceeded) {"PASS"} else {"FAIL"}
        }
        $passed = @($script:Results | Where-Object { $_.Status -eq "PASS" }).Count
        $skipped = @($script:Results | Where-Object { $_.Status -eq "SKIP" }).Count
        Write-RunLog "Completed: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz'))."
        Write-RunLog "Remote source commit: $($script:RemoteCommit)."
        Write-RunLog "Results: $passed PASS; $failed FAIL; $skipped SKIP."
        Write-RunLog "Final status: $($script:FinalStatus)."
        Write-RunLog "Evidence log: $($script:RunLogPath)."
        Write-Host ""
        Write-Host "ASSET UPDATE API TEST SUMMARY" -ForegroundColor Cyan
        Write-Host "Status: $($script:FinalStatus)"
        Write-Host "Scenarios: $($script:Results.Count) ($passed PASS, $failed FAIL, $skipped SKIP)"
        Write-Host "Log: $($script:RunLogPath)"
    }
}

switch ($script:FinalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    default { exit 3 }
}
