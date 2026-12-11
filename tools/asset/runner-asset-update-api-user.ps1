[CmdletBinding()]
param(
    [string]$BaseUrl = "http://localhost:8080",
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BuildingId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ActingUserId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TestAssetId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConfirmTestAssetId,
    [Parameter(Mandatory)][ValidateSet("DEVELOPMENT")][string]$ConfirmDevelopmentTarget,
    [Parameter(Mandatory)][ValidateSet("YES")][string]$ConfirmPersistentWrite,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$parsedBuildingId = [Guid]::Empty
$parsedActingUserId = [Guid]::Empty
$parsedAssetId = [Guid]::Empty
$parsedConfirmedAssetId = [Guid]::Empty

if (-not [Guid]::TryParse($BuildingId, [ref]$parsedBuildingId) -or $parsedBuildingId -eq [Guid]::Empty) {
    throw "BuildingId must be a non-empty GUID."
}
if (-not [Guid]::TryParse($ActingUserId, [ref]$parsedActingUserId) -or $parsedActingUserId -eq [Guid]::Empty) {
    throw "ActingUserId must be a non-empty GUID."
}
if (-not [Guid]::TryParse($TestAssetId, [ref]$parsedAssetId) -or $parsedAssetId -eq [Guid]::Empty) {
    throw "TestAssetId must be a non-empty GUID."
}
if (-not [Guid]::TryParse($ConfirmTestAssetId, [ref]$parsedConfirmedAssetId) -or $parsedConfirmedAssetId -ne $parsedAssetId) {
    throw "ConfirmTestAssetId must exactly match TestAssetId."
}

$baseUri = $null
if (-not [System.Uri]::TryCreate($BaseUrl, [System.UriKind]::Absolute, [ref]$baseUri) -or
    $baseUri.Scheme -notin @("http", "https")) {
    throw "BaseUrl must be an absolute HTTP or HTTPS URL."
}

$loopbackAddress = $null
if ($baseUri.Host -ne "localhost" -and
    (-not [System.Net.IPAddress]::TryParse($baseUri.Host, [ref]$loopbackAddress) -or
     -not [System.Net.IPAddress]::IsLoopback($loopbackAddress))) {
    throw "BaseUrl must target localhost or a loopback address. Use an SSH tunnel to the Development API; do not point this write-capable runner at production or staging."
}

if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

$runId = Get-Date -Format "yyyyMMdd-HHmmss"
$reportPath = Join-Path $OutputDirectory "runner-asset-update-api-user-$runId.log"
$endpoint = "$($BaseUrl.TrimEnd('/'))/api/v1/buildings/$parsedBuildingId/assets/$parsedAssetId"
$nonAdminUserId = [Guid]::NewGuid()
$results = New-Object System.Collections.Generic.List[object]
$report = New-Object System.Collections.Generic.List[string]
$httpClient = [System.Net.Http.HttpClient]::new()
$httpClient.Timeout = [TimeSpan]::FromSeconds(30)
$originalAsset = $null
$updateWasApplied = $false
$restoreSucceeded = $false
$finalStatus = "BLOCKED"

function Write-Report {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Message)
    $report.Add($Message)
    Write-Host $Message
}

function Send-AssetRequest {
    param(
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$RequestEndpoint,
        [AllowNull()][object]$Body,
        [ValidateSet("Admin", "NonAdmin", "Missing", "Malformed")][string]$ActorMode = "Admin"
    )

    $request = $null
    $response = $null
    try {
        $request = [System.Net.Http.HttpRequestMessage]::new(
            [System.Net.Http.HttpMethod]::new($Method),
            $RequestEndpoint
        )

        if ($null -ne $Body) {
            $json = $Body | ConvertTo-Json -Depth 10 -Compress
            $request.Content = [System.Net.Http.StringContent]::new(
                $json,
                [System.Text.Encoding]::UTF8,
                "application/json"
            )
        }

        switch ($ActorMode) {
            "Admin" { $request.Headers.Add("X-Development-Acting-User-Id", [string]$parsedActingUserId) }
            "NonAdmin" { $request.Headers.Add("X-Development-Acting-User-Id", [string]$nonAdminUserId) }
            "Malformed" { $request.Headers.Add("X-Development-Acting-User-Id", "not-a-guid") }
        }

        $response = $httpClient.SendAsync($request).GetAwaiter().GetResult()
        $bodyText = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()

        return [pscustomobject]@{
            StatusCode = [int]$response.StatusCode
            Body = $bodyText
            TransportError = $null
        }
    }
    catch {
        return [pscustomobject]@{
            StatusCode = 0
            Body = ""
            TransportError = $_.Exception.GetBaseException().Message
        }
    }
    finally {
        if ($null -ne $response) { $response.Dispose() }
        if ($null -ne $request) { $request.Dispose() }
    }
}

function Add-ApiCase {
    param(
        [Parameter(Mandatory)][string]$TestId,
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$RequestEndpoint,
        [AllowNull()][object]$Body,
        [Parameter(Mandatory)][int]$ExpectedStatus,
        [ValidateSet("Admin", "NonAdmin", "Missing", "Malformed")][string]$ActorMode = "Admin",
        [string]$ExpectedAssetName,
        [string]$ExpectedAssetStatus
    )

    $response = Send-AssetRequest -Method $Method -RequestEndpoint $RequestEndpoint -Body $Body -ActorMode $ActorMode
    $passed = $response.StatusCode -eq $ExpectedStatus
    $detail = ""

    if ($passed -and ($null -ne $ExpectedAssetName -or $null -ne $ExpectedAssetStatus)) {
        try {
            $parsed = $response.Body | ConvertFrom-Json
            if ($null -ne $ExpectedAssetName -and $parsed.name -cne $ExpectedAssetName) {
                $passed = $false
                $detail = "Response name did not match the requested value."
            }
            if ($null -ne $ExpectedAssetStatus -and $parsed.status -cne $ExpectedAssetStatus) {
                $passed = $false
                $detail = "Response status did not match the requested value."
            }
            if ($null -ne $parsed -and $parsed.id -cne [string]$parsedAssetId) {
                $passed = $false
                $detail = "Response asset ID did not match the test asset."
            }
        }
        catch {
            $passed = $false
            $detail = "Successful response was not valid JSON: $($_.Exception.Message)"
        }
    }

    if ($null -ne $response.TransportError) {
        $detail = $response.TransportError
    }

    $results.Add([pscustomobject]@{
        TestId = $TestId
        Description = $Description
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $response.StatusCode
        Passed = $passed
        Detail = $detail
        ResponseBody = $response.Body
    })

    Write-Report "============================================================"
    Write-Report "TEST ID: $TestId"
    Write-Report "TEST: $Description"
    Write-Report "Expected HTTP status: $ExpectedStatus"
    Write-Report "Actual HTTP status: $($response.StatusCode)"
    Write-Report "Result: $(if ($passed) { 'PASS' } else { 'FAIL' })"
    if (-not [string]::IsNullOrWhiteSpace($detail)) { Write-Report "Detail: $detail" }

    return $response
}

try {
    Write-Report "RUNNER: runner-asset-update-api-user"
    Write-Report "BlueSky Asset Update HTTP API Validation Suite"
    Write-Report "Run ID: $runId"
    Write-Report "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    Write-Report "Base URL: $($BaseUrl.TrimEnd('/'))"
    Write-Report "Endpoint: PUT $endpoint"
    Write-Report "Building ID: $parsedBuildingId"
    Write-Report "Acting administrator ID: $parsedActingUserId"
    Write-Report "Confirmed dedicated test asset ID: $parsedAssetId"
    Write-Report "Persistent-write confirmation: $ConfirmPersistentWrite"
    Write-Report "The asset is temporarily changed and restored. Append-only asset status history rows created by this run remain in the database."

    $initialResponse = Send-AssetRequest -Method "GET" -RequestEndpoint $endpoint -Body $null -ActorMode "Admin"
    if ($initialResponse.StatusCode -ne 200) {
        throw "Precondition failed: GET test asset returned HTTP $($initialResponse.StatusCode). $($initialResponse.Body)"
    }

    $originalAsset = $initialResponse.Body | ConvertFrom-Json
    if ([string]$originalAsset.id -cne [string]$parsedAssetId -or
        [string]$originalAsset.buildingId -cne [string]$parsedBuildingId) {
        throw "Precondition failed: the asset response did not match the supplied asset/building IDs."
    }

    $code = [string]$originalAsset.assetCode
    if (-not ($code.StartsWith("ASTAPI-", [System.StringComparison]::OrdinalIgnoreCase) -or
              $code.StartsWith("TEST-", [System.StringComparison]::OrdinalIgnoreCase))) {
        throw "Safety check failed: test asset code must start with ASTAPI- or TEST-. Found '$code'."
    }

    $changedStatus = if ([string]$originalAsset.status -ceq "UnderMaintenance") { "Inactive" } else { "UnderMaintenance" }
    $changedName = "Asset update API verification $runId"
    $changedDescription = "Temporary update API validation. Run $runId."
    $changedBody = @{
        assetCode = [string]$originalAsset.assetCode
        name = $changedName
        assetType = [string]$originalAsset.assetType
        category = [string]$originalAsset.category
        description = $changedDescription
        status = $changedStatus
    }

    $invalidBody = @{
        assetCode = [string]$originalAsset.assetCode
        name = [string]$originalAsset.name
        assetType = [string]$originalAsset.assetType
        category = [string]$originalAsset.category
        description = [string]$originalAsset.description
        status = "NotAStatus"
    }

    $null = Add-ApiCase -TestId "AST-API-UPD-001" -Description "Reject PUT without the Development acting-user header" -Method "PUT" -RequestEndpoint $endpoint -Body $changedBody -ExpectedStatus 401 -ActorMode "Missing"
    $null = Add-ApiCase -TestId "AST-API-UPD-002" -Description "Reject malformed Development acting-user header" -Method "PUT" -RequestEndpoint $endpoint -Body $changedBody -ExpectedStatus 401 -ActorMode "Malformed"
    $null = Add-ApiCase -TestId "AST-API-UPD-003" -Description "Reject a user without an active Building Administrator assignment" -Method "PUT" -RequestEndpoint $endpoint -Body $changedBody -ExpectedStatus 403 -ActorMode "NonAdmin"
    $null = Add-ApiCase -TestId "AST-API-UPD-004" -Description "Reject an unsupported asset lifecycle status" -Method "PUT" -RequestEndpoint $endpoint -Body $invalidBody -ExpectedStatus 400 -ActorMode "Admin"

    $missingAssetEndpoint = "$($BaseUrl.TrimEnd('/'))/api/v1/buildings/$parsedBuildingId/assets/$([Guid]::NewGuid())"
    $null = Add-ApiCase -TestId "AST-API-UPD-005" -Description "Return not found for an asset ID that does not exist in this building" -Method "PUT" -RequestEndpoint $missingAssetEndpoint -Body $changedBody -ExpectedStatus 404 -ActorMode "Admin"

    $updateResponse = Add-ApiCase -TestId "AST-API-UPD-006" -Description "Active Building Administrator updates mutable asset fields and lifecycle status" -Method "PUT" -RequestEndpoint $endpoint -Body $changedBody -ExpectedStatus 200 -ActorMode "Admin" -ExpectedAssetName $changedName -ExpectedAssetStatus $changedStatus
    if ($updateResponse.StatusCode -eq 200) {
        $updateWasApplied = $true
    }

    $verifyResponse = Add-ApiCase -TestId "AST-API-UPD-007" -Description "GET detail returns the updated values after the PUT operation" -Method "GET" -RequestEndpoint $endpoint -Body $null -ExpectedStatus 200 -ActorMode "Admin" -ExpectedAssetName $changedName -ExpectedAssetStatus $changedStatus
}
catch {
    Write-Report "RUNNER ERROR: $($_.Exception.GetBaseException().Message)"
}
finally {
    if ($updateWasApplied -and $null -ne $originalAsset) {
        $restoreBody = @{
            assetCode = [string]$originalAsset.assetCode
            name = [string]$originalAsset.name
            assetType = [string]$originalAsset.assetType
            category = [string]$originalAsset.category
            description = $originalAsset.description
            status = [string]$originalAsset.status
        }

        $restore = Send-AssetRequest -Method "PUT" -RequestEndpoint $endpoint -Body $restoreBody -ActorMode "Admin"
        if ($restore.StatusCode -eq 200) {
            $verifyRestore = Send-AssetRequest -Method "GET" -RequestEndpoint $endpoint -Body $null -ActorMode "Admin"
            if ($verifyRestore.StatusCode -eq 200) {
                try {
                    $restoredAsset = $verifyRestore.Body | ConvertFrom-Json
                    $restoreSucceeded =
                        $restoredAsset.assetCode -ceq $originalAsset.assetCode -and
                        $restoredAsset.name -ceq $originalAsset.name -and
                        $restoredAsset.assetType -ceq $originalAsset.assetType -and
                        $restoredAsset.category -ceq $originalAsset.category -and
                        $restoredAsset.status -ceq $originalAsset.status -and
                        $restoredAsset.description -ceq $originalAsset.description
                }
                catch {
                    $restoreSucceeded = $false
                }
            }
        }

        Write-Report "RESTORE: $(if ($restoreSucceeded) { 'PASS' } else { 'FAIL' })"
        if (-not $restoreSucceeded) {
            Write-Report "CRITICAL: test asset restoration could not be verified. Inspect asset $parsedAssetId in building $parsedBuildingId before any rerun."
        }
    }
    elseif ($null -ne $originalAsset) {
        $restoreSucceeded = $true
        Write-Report "RESTORE: NOT REQUIRED (no successful PUT was recorded)."
    }

    $httpClient.Dispose()
    Write-Report "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    $report | Out-File -LiteralPath $reportPath -Encoding utf8
}

$passed = @($results | Where-Object { $_.Passed }).Count
$failed = $results.Count - $passed
$complete = $results.Count -eq 7
$allPassed = $complete -and $failed -eq 0 -and $restoreSucceeded

$finalStatus = if ($allPassed) { "PASS" } elseif ($results.Count -eq 0) { "BLOCKED" } else { "FAIL" }

Write-Host ""
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "ASSET UPDATE API TEST SUMMARY" -ForegroundColor Cyan
Write-Host "Status: $finalStatus"
Write-Host "HTTP Results: $passed PASSED / $failed FAILED / $($results.Count) EXECUTED"
Write-Host "Restoration verified: $restoreSucceeded"
Write-Host "Report: $reportPath"
Write-Host "==================================================" -ForegroundColor Cyan

if ($finalStatus -eq "PASS") { exit 0 }
if ($finalStatus -eq "BLOCKED") { exit 2 }
exit 1
