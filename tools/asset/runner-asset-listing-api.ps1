[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$ApiContainerName = "bluesky_backend",
    [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$DatabaseContainerName = "bluesky_postgres",
    [string]$ExpectedDatabaseName = "bluesky",
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$ExpectedBranch = "feature/mvp1-database-foundation",
    [ValidateRange(0, 65535)][int]$LocalPort = 0,
    [switch]$CreateTemporaryFixtures,
    [ValidateSet("YES")][string]$ConfirmTemporaryFixtureWrites,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-listing-api"
$startedAt = Get-Date
$runId = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $OutputDirectory "$runnerId-$runId.log"
$sshStdoutPath = Join-Path $OutputDirectory "$runnerId-$runId-ssh.out"
$sshStderrPath = Join-Path $OutputDirectory "$runnerId-$runId-ssh.err"
$script:LocalPort = $LocalPort
$script:sshStdoutPath = $sshStdoutPath
$script:sshStderrPath = $sshStderrPath
$script:BaseUrl = $null
$script:SshCommand = $null
$script:TunnelProcess = $null
$script:results = [System.Collections.Generic.List[object]]::new()
$script:TemporaryFixture = $null
$executionStarted = $false
$finalStatus = "BLOCKED"
$remoteCommit = "unknown"

function Write-RunLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet("INFO", "PASS", "FAIL", "WARN", "BLOCKED")][string]$Level = "INFO"
    )
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    $color = switch ($Level) {
        "PASS" { "Green" }
        "FAIL" { "Red" }
        "WARN" { "Yellow" }
        "BLOCKED" { "DarkYellow" }
        default { "Gray" }
    }
    Write-Host $line -ForegroundColor $color
    Add-Content -LiteralPath $script:logPath -Value $line -Encoding UTF8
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
    $output = @(& $script:SshCommand.Source -o BatchMode=yes -o ConnectTimeout=10 -p "$SshPort" "$SshUser@$SshHost" $Command 2>&1)
    $exitCode = $LASTEXITCODE
    foreach ($item in $output) {
        Add-Content -LiteralPath $script:logPath -Value $item.ToString() -Encoding UTF8
    }
    return [pscustomobject]@{
        Output = @($output | ForEach-Object { $_.ToString() })
        ExitCode = $exitCode
    }
}

function Invoke-RemoteSql {
    param(
        [Parameter(Mandatory)][string]$Sql,
        [Parameter(Mandatory)][string]$Description
    )

    $encoded = ConvertTo-RemoteBase64 -Text $Sql
    $psql = 'docker exec -i ' + $DatabaseContainerName + ' sh -lc ''exec psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'''
    $command = "printf '%s' '$encoded' | base64 -d | $psql"
    $result = Invoke-RemoteCommand -Command $command -Description $Description
    if ($result.ExitCode -ne 0) {
        throw "Remote SQL operation '$Description' failed: $($result.Output -join ' ')"
    }

    $jsonLine = $result.Output | Where-Object { $_.TrimStart().StartsWith("{") } | Select-Object -Last 1
    return [string]$jsonLine
}

function New-TemporaryEmptyBuildingFixture {
    if (-not $CreateTemporaryFixtures) {
        return $null
    }

    if ($ConfirmTemporaryFixtureWrites -cne "YES") {
        Stop-Blocked "Temporary fixture creation writes and removes test rows. Re-run with -CreateTemporaryFixtures -ConfirmTemporaryFixtureWrites YES."
    }

    $suffix = [Guid]::NewGuid().ToString("N")
    $street = "BlueSky API temporary empty fixture $suffix"
    $plate = "AST-EMPTY-$suffix"
    $email = "asset-api-empty-$suffix@example.invalid"

    $sql = @"
BEGIN;
WITH address_row AS (
    INSERT INTO public.physical_addresses
        (country_code, postal_code, city, street_address)
    VALUES ('FI', '00100', 'Helsinki', '$street')
    RETURNING id
),
building_row AS (
    INSERT INTO public.buildings
        (physical_address_id, building_plate_number, name, status, timezone)
    SELECT
        id,
        '$plate',
        'Temporary asset API empty fixture',
        'active',
        'Europe/Helsinki'
    FROM address_row
    RETURNING id, physical_address_id
),
user_row AS (
    INSERT INTO public.users (email, status)
    VALUES ('$email', 'active')
    RETURNING id
),
admin_row AS (
    INSERT INTO public.building_admin_assignments
        (building_id, user_id, effective_from, effective_to)
    SELECT
        building_row.id,
        user_row.id,
        NOW() - INTERVAL '5 minutes',
        NULL
    FROM building_row
    CROSS JOIN user_row
    RETURNING building_id, user_id
)
SELECT json_build_object(
    'buildingId', admin_row.building_id,
    'adminUserId', admin_row.user_id,
    'addressId', building_row.physical_address_id
)::text
FROM admin_row
INNER JOIN building_row ON building_row.id = admin_row.building_id;
COMMIT;
"@

    $jsonLine = Invoke-RemoteSql -Sql $sql -Description "Create temporary empty-building/API authorization fixture"
    if ([string]::IsNullOrWhiteSpace($jsonLine)) {
        Stop-Blocked "Temporary fixture creation did not return a JSON record."
    }

    $fixture = ConvertFrom-Json -InputObject $jsonLine -AsHashtable -NoEnumerate -Depth 10 -ErrorAction Stop
    $script:TemporaryFixture = [pscustomobject]@{
        BuildingId = ConvertTo-RequiredGuid -Name "temporary empty building ID" -Value $fixture["buildingId"]
        AdminUserId = ConvertTo-RequiredGuid -Name "temporary empty building admin ID" -Value $fixture["adminUserId"]
        AddressId = ConvertTo-RequiredGuid -Name "temporary fixture address ID" -Value $fixture["addressId"]
    }

    Write-RunLog -Level "PASS" -Message "Created temporary empty-building fixture $($script:TemporaryFixture.BuildingId) for both optional API scenarios."
    return $script:TemporaryFixture
}

function Remove-TemporaryEmptyBuildingFixture {
    if ($null -eq $script:TemporaryFixture) {
        return
    }

    $building = $script:TemporaryFixture.BuildingId.ToString("D")
    $user = $script:TemporaryFixture.AdminUserId.ToString("D")
    $address = $script:TemporaryFixture.AddressId.ToString("D")

    $sql = @"
BEGIN;
DELETE FROM public.building_admin_assignments
WHERE building_id = '$building' AND user_id = '$user';
DELETE FROM public.users WHERE id = '$user';
DELETE FROM public.buildings WHERE id = '$building';
DELETE FROM public.physical_addresses WHERE id = '$address';
COMMIT;
SELECT 'TEMPORARY_FIXTURE_CLEANUP_COMPLETE';
"@

    $result = Invoke-RemoteCommand -Command (
        "printf '%s' '" + (ConvertTo-RemoteBase64 -Text $sql) +
        "' | base64 -d | docker exec -i " + $DatabaseContainerName +
        ' sh -lc ''exec psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'''
    ) -Description "Remove temporary empty-building/API fixture"

    if ($result.ExitCode -eq 0 -and
        @($result.Output | Where-Object { $_ -eq "TEMPORARY_FIXTURE_CLEANUP_COMPLETE" }).Count -eq 1) {
        Write-RunLog -Level "PASS" -Message "Removed temporary building, admin assignment, user, and address fixture."
        $script:TemporaryFixture = $null
    }
    else {
        Write-RunLog -Level "WARN" -Message "Could not remove temporary fixture automatically. Keep these IDs for manual cleanup: building=$building user=$user address=$address. Remote output: $($result.Output -join ' ')"
    }
}

function ConvertTo-RequiredGuid {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][object]$Value)
    $parsed = [Guid]::Empty
    if (-not [Guid]::TryParse([string]$Value, [ref]$parsed) -or $parsed -eq [Guid]::Empty) {
        Stop-Blocked "Database discovery returned an invalid $Name."
    }
    return $parsed
}

function Start-ApiTunnel {
    if ($script:LocalPort -eq 0) {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $script:LocalPort = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
        $listener.Stop()
    }

    $forward = "{0}:127.0.0.1:8080" -f $script:LocalPort
    $tunnelArguments = @(
        "-N", "-L", $forward, "-p", "$SshPort",
        "-o", "BatchMode=yes",
        "-o", "ExitOnForwardFailure=yes",
        "-o", "ConnectTimeout=10",
        "-o", "ServerAliveInterval=30",
        "$SshUser@$SshHost"
    )

    Write-RunLog ("Starting SSH port forward: 127.0.0.1:{0} -> remote 127.0.0.1:8080" -f $script:LocalPort)
    $startParameters = @{
        FilePath = $script:SshCommand.Source
        ArgumentList = $tunnelArguments
        PassThru = $true
        WindowStyle = "Hidden"
        RedirectStandardOutput = $script:sshStdoutPath
        RedirectStandardError = $script:sshStderrPath
    }
    $script:TunnelProcess = Start-Process @startParameters

    $ready = $false
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if ($script:TunnelProcess.HasExited) {
            $sshError = if (Test-Path -LiteralPath $script:sshStderrPath) {
                (Get-Content -LiteralPath $script:sshStderrPath -Raw).Trim()
            } else {
                "SSH tunnel process exited."
            }
            Stop-Blocked "SSH tunnel could not be established. $sshError"
        }

        $tcpClient = [System.Net.Sockets.TcpClient]::new()
        try {
            $connectTask = $tcpClient.ConnectAsync("127.0.0.1", $script:LocalPort)
            if ($connectTask.Wait(500) -and $tcpClient.Connected) {
                $ready = $true
                break
            }
        }
        catch {
            # The tunnel may still be starting.
        }
        finally {
            $tcpClient.Dispose()
        }
        Start-Sleep -Milliseconds 500
    }

    if (-not $ready) { Stop-Blocked "SSH tunnel did not listen on local port $script:LocalPort." }
    $script:BaseUrl = "http://127.0.0.1:$script:LocalPort"
    Write-RunLog "API tunnel is listening. Base URL: $script:BaseUrl"
}

function Invoke-AssetGet {
    param(
        [Parameter(Mandatory)][Guid]$RequestBuildingId,
        [string]$RequestActingUserId,
        [ValidateSet("Valid", "Missing", "Malformed")][string]$HeaderMode = "Valid",
        [string]$QueryString = ""
    )

    $uri = "$script:BaseUrl/api/v1/buildings/$RequestBuildingId/assets"
    if (-not [string]::IsNullOrWhiteSpace($QueryString)) {
        $uri += "?$QueryString"
    }
    $client = $null
    $request = $null
    $response = $null
    $statusCode = 0
    $responseBody = ""
    $transportError = $null
    $totalCountHeader = $null
    $pageHeader = $null
    $pageSizeHeader = $null

    try {
        $client = [System.Net.Http.HttpClient]::new()
        $client.Timeout = [TimeSpan]::FromSeconds(30)
        $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $uri)
        [void]$request.Headers.Accept.ParseAdd("application/json")

        switch ($HeaderMode) {
            "Valid" {
                if ([string]::IsNullOrWhiteSpace($RequestActingUserId)) { throw "A valid acting-user ID is required." }
                [void]$request.Headers.TryAddWithoutValidation("X-Development-Acting-User-Id", $RequestActingUserId)
            }
            "Malformed" {
                [void]$request.Headers.TryAddWithoutValidation("X-Development-Acting-User-Id", "not-a-guid")
            }
            "Missing" {
                # Intentionally omit the development acting-user header.
            }
        }

        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        $statusCode = [int]$response.StatusCode
        $responseBody = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        try { $totalCountHeader = [string](($response.Headers.GetValues("X-Total-Count") | Select-Object -First 1)) } catch {}
        try { $pageHeader = [string](($response.Headers.GetValues("X-Page") | Select-Object -First 1)) } catch {}
        try { $pageSizeHeader = [string](($response.Headers.GetValues("X-Page-Size") | Select-Object -First 1)) } catch {}
    }
    catch {
        $transportError = $_.Exception.GetBaseException().Message
    }
    finally {
        if ($null -ne $response) { $response.Dispose() }
        if ($null -ne $request) { $request.Dispose() }
        if ($null -ne $client) { $client.Dispose() }
    }

    return [pscustomobject]@{
        Uri = $uri
        StatusCode = $statusCode
        Body = $responseBody
        TotalCount = $totalCountHeader
        Page = $pageHeader
        PageSize = $pageSizeHeader
        TransportError = $transportError
    }
}

function Add-TestResult {
    param(
        [Parameter(Mandatory)][string]$TestId,
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][int]$ExpectedStatus,
        [Parameter(Mandatory)][int]$ActualStatus,
        [Parameter(Mandatory)][bool]$Passed,
        [string]$Detail = ""
    )

    [void]$script:results.Add([pscustomobject]@{
        TestId = $TestId
        Description = $Description
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $ActualStatus
        Passed = $Passed
        Detail = $Detail
    })

    $statusText = if ($Passed) { "PASS" } else { "FAIL" }
    $message = "$TestId  $statusText  $Description (expected HTTP $ExpectedStatus, received HTTP $ActualStatus)"
    if (-not [string]::IsNullOrWhiteSpace($Detail)) { $message += " - $Detail" }
    Write-RunLog -Level $statusText -Message $message
}

function Invoke-StatusScenario {
    param(
        [Parameter(Mandatory)][string]$TestId,
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][Guid]$RequestBuildingId,
        [Parameter(Mandatory)][int]$ExpectedStatus,
        [ValidateSet("Valid", "Missing", "Malformed")][string]$HeaderMode = "Valid",
        [string]$RequestActingUserId
    )

    $response = Invoke-AssetGet -RequestBuildingId $RequestBuildingId -RequestActingUserId $RequestActingUserId -HeaderMode $HeaderMode
    $passed = $response.StatusCode -eq $ExpectedStatus
    $detail = if ($null -ne $response.TransportError) { $response.TransportError } else { "GET $($response.Uri)" }

    if ($passed -and $ExpectedStatus -in @(403, 404)) {
        try {
            $errorPayload = ConvertFrom-Json -InputObject $response.Body -AsHashtable -NoEnumerate -Depth 10 -ErrorAction Stop
            $expectedError = if ($ExpectedStatus -eq 403) { "forbidden" } else { "building_not_found" }
            if ($errorPayload -isnot [System.Collections.IDictionary] -or $errorPayload["error"] -ne $expectedError) {
                $passed = $false
                $detail += "; expected JSON error '$expectedError'"
            }
            else {
                $detail += "; API error code '$expectedError' confirmed"
            }
        }
        catch {
            $passed = $false
            $detail += "; expected a JSON error response: $($_.Exception.Message)"
        }
    }

    Add-TestResult -TestId $TestId -Description $Description -ExpectedStatus $ExpectedStatus -ActualStatus $response.StatusCode -Passed $passed -Detail $detail
}

try {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog ("SSH target: {0}@{1}:{2}" -f $SshUser, $SshHost, $SshPort)
    Write-RunLog "API container: $ApiContainerName"
    Write-RunLog "PostgreSQL container: $DatabaseContainerName"
    Write-RunLog "Expected branch: $ExpectedBranch"
    Write-RunLog "Expected database: $ExpectedDatabaseName"
    Write-RunLog "Mode: read-only fixture discovery and HTTP GET requests."
    if ($CreateTemporaryFixtures) {
        Write-RunLog "Temporary fixture creation enabled; confirmation supplied: $($ConfirmTemporaryFixtureWrites -ceq 'YES')."
    } else {
        Write-RunLog "Temporary fixture creation disabled; optional scenarios may be skipped if fixtures are unavailable."
    }

    $script:SshCommand = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
    if (-not $script:SshCommand) { $script:SshCommand = Get-Command "ssh" -ErrorAction SilentlyContinue }
    if (-not $script:SshCommand) { Stop-Blocked "OpenSSH client was not found on this Windows workstation." }

    $apiState = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$ApiContainerName'" -Description "Check API container"
    if ($apiState.ExitCode -ne 0 -or ($apiState.Output -join "").Trim() -ne "true") {
        Stop-Blocked "API container '$ApiContainerName' is not running."
    }

    $databaseState = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$DatabaseContainerName'" -Description "Check PostgreSQL container"
    if ($databaseState.ExitCode -ne 0 -or ($databaseState.Output -join "").Trim() -ne "true") {
        Stop-Blocked "PostgreSQL container '$DatabaseContainerName' is not running."
    }

    $hostGitCommand = 'mount_source=$(docker inspect --format ''{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}'' "' + $ApiContainerName + '"); ' +
        'if [ -z "$mount_source" ]; then echo "No Docker /workspace mount found."; exit 23; fi; ' +
        'if ! git -C "$mount_source" rev-parse --is-inside-work-tree >/dev/null 2>&1; then echo "Docker /workspace source is not a Git working tree."; exit 23; fi; ' +
        'branch=$(git -C "$mount_source" branch --show-current); commit=$(git -C "$mount_source" rev-parse HEAD); ' +
        'echo "__BRANCH__=$branch"; echo "__COMMIT__=$commit"; ' +
        '[ "$branch" = "' + $ExpectedBranch + '" ] || { echo "Unexpected branch."; exit 21; }'

    $gitResult = Invoke-RemoteCommand -Command $hostGitCommand -Description "Verify remote branch and commit"
    if ($gitResult.ExitCode -eq 21) { Stop-Blocked "Remote checkout is not on '$ExpectedBranch'." }
    if ($gitResult.ExitCode -ne 0) { Stop-Blocked "Could not verify the remote Git checkout (exit code $($gitResult.ExitCode))." }
    foreach ($line in $gitResult.Output) {
        if ($line -match '^__COMMIT__=(.*)$') { $remoteCommit = $Matches[1].Trim() }
    }
    Write-RunLog "Remote commit: $remoteCommit"

    # All fixture discovery is read-only and uses the PostgreSQL container's own credentials.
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
listing_fixture AS MATERIALIZED (
    SELECT
        building.id AS building_id,
        active_assignment.user_id AS admin_user_id,
        count(asset.id)::integer AS asset_count,
        array_agg(asset.id::text ORDER BY asset.asset_code, asset.id) AS asset_ids
    FROM public.buildings AS building
    INNER JOIN active_assignments AS active_assignment ON active_assignment.building_id = building.id
    INNER JOIN public.assets AS asset ON asset.building_id = building.id
    GROUP BY building.id, building.created_at, active_assignment.user_id
    ORDER BY count(asset.id) DESC, building.created_at, building.id
    LIMIT 1
),
non_admin_fixture AS MATERIALIZED (
    SELECT app_user.id AS user_id
    FROM public.users AS app_user
    CROSS JOIN listing_fixture AS fixture
    WHERE lower(app_user.status) = 'active'
      AND NOT EXISTS (
          SELECT 1
          FROM public.building_admin_assignments AS assignment
          WHERE assignment.building_id = fixture.building_id
            AND assignment.user_id = app_user.id
            AND assignment.effective_from <= transaction_timestamp()
            AND (assignment.effective_to IS NULL OR assignment.effective_to > transaction_timestamp())
      )
    ORDER BY app_user.created_at, app_user.id
    LIMIT 1
),
other_building_admin_fixture AS MATERIALIZED (
    SELECT active_assignment.user_id
    FROM active_assignments AS active_assignment
    CROSS JOIN listing_fixture AS fixture
    WHERE active_assignment.building_id <> fixture.building_id
      AND NOT EXISTS (
          SELECT 1
          FROM active_assignments AS target_assignment
          WHERE target_assignment.building_id = fixture.building_id
            AND target_assignment.user_id = active_assignment.user_id
      )
    ORDER BY active_assignment.building_id, active_assignment.user_id
    LIMIT 1
),
empty_building_fixture AS MATERIALIZED (
    SELECT building.id AS building_id, active_assignment.user_id AS admin_user_id
    FROM public.buildings AS building
    INNER JOIN active_assignments AS active_assignment ON active_assignment.building_id = building.id
    LEFT JOIN public.assets AS asset ON asset.building_id = building.id
    WHERE asset.id IS NULL
      AND building.id <> (SELECT building_id FROM listing_fixture)
    ORDER BY building.created_at, building.id
    LIMIT 1
)
SELECT json_build_object(
    'databaseName', current_database(),
    'listingFixture', (
        SELECT json_build_object(
            'buildingId', building_id,
            'actingUserId', admin_user_id,
            'assetCount', asset_count,
            'assetIds', asset_ids
        )
        FROM listing_fixture
    ),
    'nonAdminUserId', (SELECT user_id FROM non_admin_fixture),
    'otherBuildingAdminUserId', (SELECT user_id FROM other_building_admin_fixture),
    'emptyBuildingFixture', (
        SELECT json_build_object('buildingId', building_id, 'actingUserId', admin_user_id)
        FROM empty_building_fixture
    )
)::text;

COMMIT;
'@

    $sqlEncoded = ConvertTo-RemoteBase64 -Text $discoverySql
    $psqlCommand = 'docker exec -i ' + $DatabaseContainerName + ' sh -lc ''exec psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'''
    $sqlCommand = "printf '%s' '$sqlEncoded' | base64 -d | $psqlCommand"
    $sqlResult = Invoke-RemoteCommand -Command $sqlCommand -Description "Discover listing fixtures with read-only PostgreSQL query"

    if ($sqlResult.ExitCode -ne 0) {
        Stop-Blocked "Read-only PostgreSQL fixture discovery failed (exit code $($sqlResult.ExitCode)). Check the PostgreSQL container and database schema."
    }

    $jsonLine = $sqlResult.Output | Where-Object { $_.TrimStart().StartsWith("{") } | Select-Object -Last 1
    if ([string]::IsNullOrWhiteSpace($jsonLine)) {
        Stop-Blocked "PostgreSQL did not return the expected JSON fixture-discovery record."
    }

    try {
        $discovery = ConvertFrom-Json -InputObject $jsonLine -AsHashtable -NoEnumerate -Depth 20 -ErrorAction Stop
    }
    catch {
        Stop-Blocked "Could not parse PostgreSQL fixture-discovery JSON: $($_.Exception.Message)"
    }

    if ($discovery["databaseName"] -cne $ExpectedDatabaseName) {
        Stop-Blocked "Database safety check failed. Expected '$ExpectedDatabaseName', connected to '$($discovery["databaseName"])'."
    }

    $listingFixture = $discovery["listingFixture"]
    if ($listingFixture -isnot [System.Collections.IDictionary]) {
        Stop-Blocked "No building with at least one asset and a currently active Building Administrator was found."
    }

    $buildingId = ConvertTo-RequiredGuid -Name "listing building ID" -Value $listingFixture["buildingId"]
    $actingUserId = ConvertTo-RequiredGuid -Name "listing administrator ID" -Value $listingFixture["actingUserId"]
    $expectedAssetCount = [int]$listingFixture["assetCount"]
    $expectedAssetIds = @($listingFixture["assetIds"] | ForEach-Object { ([Guid]::Parse([string]$_)).ToString("D") })

    if ($expectedAssetCount -lt 1 -or $expectedAssetIds.Count -ne $expectedAssetCount) {
        Stop-Blocked "The selected listing fixture returned an inconsistent asset count."
    }

    $nonAdminUserId = $null
    if ($null -ne $discovery["nonAdminUserId"]) {
        $nonAdminUserId = ConvertTo-RequiredGuid -Name "non-administrator user ID" -Value $discovery["nonAdminUserId"]
    }
    else {
        $nonAdminUserId = [Guid]::NewGuid()
        Write-RunLog -Level "WARN" -Message "No active unassigned user was found; using a generated, non-persisted identity for the forbidden-access test."
    }

    $temporaryFixture = $null
    if ($CreateTemporaryFixtures -and
        ($null -eq $discovery["otherBuildingAdminUserId"] -or
         $null -eq $discovery["emptyBuildingFixture"])) {
        $temporaryFixture = New-TemporaryEmptyBuildingFixture
        if ($null -ne $temporaryFixture) {
            if ($null -eq $discovery["otherBuildingAdminUserId"]) {
                $discovery["otherBuildingAdminUserId"] = $temporaryFixture.AdminUserId.ToString("D")
            }
            if ($null -eq $discovery["emptyBuildingFixture"]) {
                $discovery["emptyBuildingFixture"] = @{
                    buildingId = $temporaryFixture.BuildingId.ToString("D")
                    actingUserId = $temporaryFixture.AdminUserId.ToString("D")
                }
            }
        }
    }

    $otherBuildingAdminUserId = $null
    if ($null -ne $discovery["otherBuildingAdminUserId"]) {
        $otherBuildingAdminUserId = ConvertTo-RequiredGuid -Name "other-building administrator ID" -Value $discovery["otherBuildingAdminUserId"]
    }

    $emptyBuildingId = $null
    $emptyBuildingAdminUserId = $null
    $emptyFixture = $discovery["emptyBuildingFixture"]
    if ($emptyFixture -is [System.Collections.IDictionary]) {
        $emptyBuildingId = ConvertTo-RequiredGuid -Name "empty building ID" -Value $emptyFixture["buildingId"]
        $emptyBuildingAdminUserId = ConvertTo-RequiredGuid -Name "empty building administrator ID" -Value $emptyFixture["actingUserId"]
    }

    Write-RunLog -Level "PASS" -Message "Database safety check passed: $ExpectedDatabaseName."
    Write-RunLog "Discovered building with assets: $buildingId"
    Write-RunLog "Discovered active building administrator: $actingUserId"
    Write-RunLog "Discovered assets: $expectedAssetCount"
    Write-RunLog "Discovered unassigned user: $nonAdminUserId"
    if ($null -ne $otherBuildingAdminUserId) { Write-RunLog "Discovered administrator of another building: $otherBuildingAdminUserId" }
    else { Write-RunLog -Level "WARN" -Message "No cross-building administrator fixture found; that optional scenario will be skipped." }
    if ($null -ne $emptyBuildingId) { Write-RunLog "Discovered asset-free building: $emptyBuildingId" }
    else { Write-RunLog -Level "WARN" -Message "No asset-free building with an active administrator found; that optional scenario will be skipped." }

    Start-ApiTunnel

    $healthUri = "$script:BaseUrl/health/live"
    try {
        Invoke-RestMethod -Uri $healthUri -Method Get -TimeoutSec 15 -ErrorAction Stop | Out-Null
    }
    catch {
        Stop-Blocked "API liveness check failed at '$healthUri': $($_.Exception.GetBaseException().Message)"
    }

    Write-RunLog -Level "PASS" -Message "API liveness endpoint responded successfully."
    $executionStarted = $true

    $listResponse = Invoke-AssetGet -RequestBuildingId $buildingId -RequestActingUserId ([string]$actingUserId) -HeaderMode "Valid"
    $listPassed = $listResponse.StatusCode -eq 200
    $listDetail = "GET $($listResponse.Uri)"

    if ($null -ne $listResponse.TransportError) {
        $listPassed = $false
        $listDetail = $listResponse.TransportError
    }
    elseif ($listResponse.StatusCode -ne 200) {
        $listPassed = $false
        if ($listResponse.StatusCode -eq 404) {
            $listDetail += "; route may not be mapped because ASPNETCORE_ENVIRONMENT is not Development"
        }
        elseif ($listResponse.StatusCode -eq 401 -or $listResponse.StatusCode -eq 403) {
            $listDetail += "; verify the discovered administrator assignment is still active"
        }
    }
    else {
        $assets = $null
        try {
            $assets = ConvertFrom-Json -InputObject $listResponse.Body -AsHashtable -NoEnumerate -Depth 20 -ErrorAction Stop
        }
        catch {
            $listPassed = $false
            $listDetail = "HTTP 200 response was not valid JSON: $($_.Exception.Message)"
        }

        if ($listPassed -and $assets -isnot [System.Array]) {
            $listPassed = $false
            $listDetail = "HTTP 200 response must be a JSON array."
        }
        elseif ($listPassed -and $assets.Count -ne $expectedAssetCount) {
            $listPassed = $false
            $listDetail = "Database discovery expected $expectedAssetCount assets, API returned $($assets.Count)."
        }
        elseif ($listPassed) {
            $requiredProperties = @("id", "buildingId", "assetCode", "name", "assetType", "category", "description", "status", "createdAt", "updatedAt")
            $actualAssetIds = [System.Collections.Generic.List[string]]::new()

            for ($index = 0; $index -lt $assets.Count; $index++) {
                $asset = $assets[$index]
                if ($asset -isnot [System.Collections.IDictionary]) {
                    $listPassed = $false
                    $listDetail = "Asset at index $index is not a JSON object."
                    break
                }

                foreach ($property in $requiredProperties) {
                    if ($asset.Keys -notcontains $property) {
                        $listPassed = $false
                        $listDetail = "Asset at index $index is missing response property '$property'."
                        break
                    }
                }
                if (-not $listPassed) { break }

                $assetId = [Guid]::Empty
                $assetBuildingId = [Guid]::Empty
                if (-not [Guid]::TryParse([string]$asset["id"], [ref]$assetId) -or $assetId -eq [Guid]::Empty) {
                    $listPassed = $false
                    $listDetail = "Asset at index $index has an invalid id."
                    break
                }
                if (-not [Guid]::TryParse([string]$asset["buildingId"], [ref]$assetBuildingId) -or $assetBuildingId -ne $buildingId) {
                    $listPassed = $false
                    $listDetail = "Asset at index $index does not belong to the requested building."
                    break
                }

                foreach ($property in @("assetCode", "name", "assetType", "category", "status")) {
                    if ([string]::IsNullOrWhiteSpace([string]$asset[$property])) {
                        $listPassed = $false
                        $listDetail = "Asset at index $index has an empty '$property' value."
                        break
                    }
                }
                if (-not $listPassed) { break }

                $createdAt = [DateTimeOffset]::MinValue
                $updatedAt = [DateTimeOffset]::MinValue
                if (-not [DateTimeOffset]::TryParse([string]$asset["createdAt"], [ref]$createdAt) -or
                    -not [DateTimeOffset]::TryParse([string]$asset["updatedAt"], [ref]$updatedAt)) {
                    $listPassed = $false
                    $listDetail = "Asset at index $index has an invalid createdAt or updatedAt timestamp."
                    break
                }

                [void]$actualAssetIds.Add($assetId.ToString("D"))
            }

            if ($listPassed -and (($actualAssetIds -join ",") -cne ($expectedAssetIds -join ","))) {
                $listPassed = $false
                $listDetail = "Returned asset IDs or ordering differ from PostgreSQL ORDER BY asset_code, id."
            }
            elseif ($listPassed) {
                $listDetail = "Returned $($assets.Count) assets; response fields, building scope, timestamps, exact database membership, and database ordering are valid."
            }
        }
    }

    Add-TestResult -TestId "AST-API-LIST-001" -Description "Active building administrator lists all and only the requested building's assets in database order" -ExpectedStatus 200 -ActualStatus $listResponse.StatusCode -Passed $listPassed -Detail $listDetail

    # Filter/search contract: an exact asset-code search combined with the
    # returned asset's type/status must match exactly one record, regardless
    # of the casing supplied by the caller.
    if ($listPassed -and $assets.Count -gt 0) {
        $sampleAsset = $assets[0]
        $assetTypeFilter = [uri]::EscapeDataString(([string]$sampleAsset["assetType"]).ToLowerInvariant())
        $statusFilter = [uri]::EscapeDataString(([string]$sampleAsset["status"]).ToLowerInvariant())
        $assetCodeSearch = [uri]::EscapeDataString(([string]$sampleAsset["assetCode"]).ToLowerInvariant())
        $filterQuery = "assetType=$assetTypeFilter&status=$statusFilter&search=$assetCodeSearch"
        $filteredResponse = Invoke-AssetGet -RequestBuildingId $buildingId -RequestActingUserId ([string]$actingUserId) -QueryString $filterQuery
        $filteredPassed = $filteredResponse.StatusCode -eq 200
        $filteredDetail = "GET $($filteredResponse.Uri)"
        if ($null -ne $filteredResponse.TransportError) {
            $filteredPassed = $false
            $filteredDetail = $filteredResponse.TransportError
        }
        elseif ($filteredResponse.StatusCode -eq 200) {
            try {
                $filteredAssets = ConvertFrom-Json -InputObject $filteredResponse.Body -AsHashtable -NoEnumerate -Depth 20 -ErrorAction Stop
                if ($filteredAssets -isnot [System.Array] -or $filteredAssets.Count -ne 1 -or
                    [string]$filteredAssets[0]['id'] -cne [string]$sampleAsset['id'] -or
                    [string]$filteredResponse.TotalCount -cne "1") {
                    $filteredPassed = $false
                    $filteredDetail = "Combined filters/search did not return exactly the selected asset with X-Total-Count=1."
                }
                else {
                    $filteredDetail += "; case-insensitive type/status/code filters returned the selected asset."
                }
            }
            catch {
                $filteredPassed = $false
                $filteredDetail = "Invalid filtered response: $($_.Exception.Message)"
            }
        }
        Add-TestResult -TestId "AST-API-LIST-006" -Description "Apply case-insensitive type/status filters and asset-code search together" -ExpectedStatus 200 -ActualStatus $filteredResponse.StatusCode -Passed $filteredPassed -Detail $filteredDetail
    }
    else {
        Add-TestResult -TestId "AST-API-LIST-006" -Description "Apply case-insensitive type/status filters and asset-code search together" -ExpectedStatus 200 -ActualStatus 0 -Passed $false -Detail "The primary listing fixture did not produce a usable sample asset."
    }

    $pageOne = Invoke-AssetGet -RequestBuildingId $buildingId -RequestActingUserId ([string]$actingUserId) -QueryString "page=1&pageSize=1"
    $pageOnePassed = $pageOne.StatusCode -eq 200 -and
        [string]$pageOne.TotalCount -ceq [string]$expectedAssetCount -and
        [string]$pageOne.Page -ceq "1" -and
        [string]$pageOne.PageSize -ceq "1"
    $pageOneDetail = "GET $($pageOne.Uri)"
    if ($null -ne $pageOne.TransportError) {
        $pageOnePassed = $false
        $pageOneDetail = $pageOne.TransportError
    }
    elseif ($pageOnePassed) {
        try {
            $pagePayload = ConvertFrom-Json -InputObject $pageOne.Body -AsHashtable -NoEnumerate -Depth 20 -ErrorAction Stop
            $pageOnePassed = $pagePayload -is [System.Array] -and $pagePayload.Count -eq 1 -and
                [string]$pagePayload[0]['id'] -ceq $expectedAssetIds[0]
            if (-not $pageOnePassed) { $pageOneDetail += "; page 1 item or total-count metadata was incorrect." }
        }
        catch {
            $pageOnePassed = $false
            $pageOneDetail += "; response JSON invalid: $($_.Exception.Message)"
        }
    }
    else {
        $pageOnePassed = $false
        $pageOneDetail += "; expected HTTP 200 and correct X-Total-Count/X-Page/X-Page-Size headers."
    }

    Add-TestResult -TestId "AST-API-LIST-007" -Description "Return the first page with stable order and total-count headers" -ExpectedStatus 200 -ActualStatus $pageOne.StatusCode -Passed $pageOnePassed -Detail $pageOneDetail

    $invalidQueries = @(
        @{ Id = "AST-API-LIST-008"; Query = "page=0"; Description = "Reject page numbers below one" },
        @{ Id = "AST-API-LIST-009"; Query = "pageSize=101"; Description = "Reject page sizes above 100" },
        @{ Id = "AST-API-LIST-010"; Query = "search=$([uri]::EscapeDataString(('x' * 101)))"; Description = "Reject search strings longer than 100 characters" }
    )
    foreach ($invalidQuery in $invalidQueries) {
        $invalidResponse = Invoke-AssetGet -RequestBuildingId $buildingId -RequestActingUserId ([string]$actingUserId) -QueryString $invalidQuery.Query
        $invalidPassed = $invalidResponse.StatusCode -eq 400
        $invalidDetail = "GET $($invalidResponse.Uri)"
        if ($null -ne $invalidResponse.TransportError) {
            $invalidPassed = $false
            $invalidDetail = $invalidResponse.TransportError
        }
        Add-TestResult -TestId $invalidQuery.Id -Description $invalidQuery.Description -ExpectedStatus 400 -ActualStatus $invalidResponse.StatusCode -Passed $invalidPassed -Detail $invalidDetail
    }

    Invoke-StatusScenario -TestId "AST-API-AUTH-001" -Description "Reject GET request with missing acting-user header" -RequestBuildingId $buildingId -ExpectedStatus 401 -HeaderMode "Missing"
    Invoke-StatusScenario -TestId "AST-API-AUTH-002" -Description "Reject GET request with malformed acting-user header" -RequestBuildingId $buildingId -ExpectedStatus 401 -HeaderMode "Malformed"
    Invoke-StatusScenario -TestId "AST-API-LIST-002" -Description "Reject a user without an active administrator assignment for this building" -RequestBuildingId $buildingId -RequestActingUserId ([string]$nonAdminUserId) -ExpectedStatus 403

    if ($null -ne $otherBuildingAdminUserId) {
        Invoke-StatusScenario -TestId "AST-API-LIST-003" -Description "Reject administrator assigned only to another building" -RequestBuildingId $buildingId -RequestActingUserId ([string]$otherBuildingAdminUserId) -ExpectedStatus 403
    }

    $nonexistentBuildingId = [Guid]::NewGuid()
    Invoke-StatusScenario -TestId "AST-API-LIST-004" -Description "Return building_not_found for a nonexistent building" -RequestBuildingId $nonexistentBuildingId -RequestActingUserId ([string]$actingUserId) -ExpectedStatus 404

    if ($null -ne $emptyBuildingId) {
        $emptyResponse = Invoke-AssetGet -RequestBuildingId $emptyBuildingId -RequestActingUserId ([string]$emptyBuildingAdminUserId) -HeaderMode "Valid"
        $emptyPassed = $emptyResponse.StatusCode -eq 200
        $emptyDetail = "GET $($emptyResponse.Uri)"

        if ($null -ne $emptyResponse.TransportError) {
            $emptyPassed = $false
            $emptyDetail = $emptyResponse.TransportError
        }
        elseif ($emptyResponse.StatusCode -eq 200) {
            try {
                $emptyPayload = ConvertFrom-Json -InputObject $emptyResponse.Body -AsHashtable -NoEnumerate -Depth 20 -ErrorAction Stop
                if ($emptyPayload -isnot [System.Array] -or $emptyPayload.Count -ne 0) {
                    $emptyPassed = $false
                    $emptyDetail = "Expected an empty JSON array."
                }
                else {
                    $emptyDetail = "Received an empty JSON array as expected."
                }
            }
            catch {
                $emptyPassed = $false
                $emptyDetail = "HTTP 200 response was not valid JSON: $($_.Exception.Message)"
            }
        }

        Add-TestResult -TestId "AST-API-LIST-005" -Description "Return an empty array for a building with no assets" -ExpectedStatus 200 -ActualStatus $emptyResponse.StatusCode -Passed $emptyPassed -Detail $emptyDetail
    }

    $failedCount = @($script:results | Where-Object { -not $_.Passed }).Count
    $passedCount = $script:results.Count - $failedCount
    $finalStatus = if ($failedCount -eq 0) { "PASS" } else { "FAIL" }

    Write-RunLog "Scenarios executed: $($script:results.Count)"
    Write-RunLog "Scenarios passed: $passedCount"
    Write-RunLog "Scenarios failed: $failedCount"
    Write-RunLog "Optional cross-building-admin scenario: $(if ($null -ne $otherBuildingAdminUserId) { 'executed' } else { 'not available in database; skipped' })"
    Write-RunLog "Optional empty-building scenario: $(if ($null -ne $emptyBuildingId) { 'executed' } else { 'not available in database; skipped' })"
}
catch {
    if ($executionStarted -and $finalStatus -eq "BLOCKED") { $finalStatus = "FAIL" }
    if (Test-Path -LiteralPath $logPath) {
        Write-RunLog -Level "WARN" -Message $_.Exception.GetBaseException().Message
    }
    else {
        Write-Host $_.Exception.GetBaseException().Message -ForegroundColor Red
    }
}
finally {
    try {
        Remove-TemporaryEmptyBuildingFixture
    }
    catch {
        if (Test-Path -LiteralPath $logPath) {
            Write-RunLog -Level "WARN" -Message "Temporary fixture cleanup failed: $($_.Exception.GetBaseException().Message)"
        }
    }

    if ($null -ne $script:TunnelProcess -and -not $script:TunnelProcess.HasExited) {
        Stop-Process -Id $script:TunnelProcess.Id -Force -ErrorAction SilentlyContinue
        Write-Host "SSH tunnel closed."
    }

    if (Test-Path -LiteralPath $logPath) {
        $completedAt = Get-Date
        $duration = $completedAt - $startedAt
        Write-RunLog "Completed: $($completedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
        Write-RunLog ("Duration: {0:hh\:mm\:ss}" -f $duration)
        Write-RunLog "Final status: $finalStatus"
        Write-RunLog "Remote commit: $remoteCommit"
        Write-RunLog "Evidence log: $logPath"

        Write-Host ""
        Write-Host "ASSET LISTING API TEST SUMMARY" -ForegroundColor Cyan
        $statusColor = if ($finalStatus -eq "PASS") { "Green" } elseif ($finalStatus -eq "FAIL" -or $finalStatus -eq "INVALID") { "Red" } else { "Yellow" }
        Write-Host "Runner: $runnerId"
        Write-Host "Status: $finalStatus" -ForegroundColor $statusColor
        Write-Host "Scenarios executed: $($script:results.Count)"
        Write-Host "Scenarios passed: $(@($script:results | Where-Object { $_.Passed }).Count)"
        Write-Host "Scenarios failed: $(@($script:results | Where-Object { -not $_.Passed }).Count)"
        Write-Host "Log: $logPath"
    }
}

switch ($finalStatus) {
    "PASS" { exit 0 }
    "FAIL" { exit 1 }
    "BLOCKED" { exit 2 }
    "INVALID" { exit 3 }
    default { exit 3 }
}
