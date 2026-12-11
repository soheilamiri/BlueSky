[CmdletBinding()]
param(
    [string]$BaseUrl = "http://localhost:8080",
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BuildingId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ContractId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConfirmContractId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ActingUserId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ParkingAssetId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConfirmParkingAssetCode,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$StorageAssetId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConfirmStorageAssetCode,
    [Parameter(Mandatory)][ValidateSet("DEVELOPMENT")][string]$ConfirmDevelopmentTarget,
    [Parameter(Mandatory)][ValidateSet("YES")][string]$ConfirmPersistentWrite,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$parsedBuildingId = [Guid]::Empty
$parsedContractId = [Guid]::Empty
$parsedActingUserId = [Guid]::Empty
$parsedParkingAssetId = [Guid]::Empty
$parsedStorageAssetId = [Guid]::Empty

$guidValues = @(
    @{ Name = "BuildingId"; Value = $BuildingId; Target = "Building" },
    @{ Name = "ContractId"; Value = $ContractId; Target = "Contract" },
    @{ Name = "ActingUserId"; Value = $ActingUserId; Target = "ActingUser" },
    @{ Name = "ParkingAssetId"; Value = $ParkingAssetId; Target = "ParkingAsset" },
    @{ Name = "StorageAssetId"; Value = $StorageAssetId; Target = "StorageAsset" }
)

foreach ($item in $guidValues) {
    $parsed = [Guid]::Empty
    if (-not [Guid]::TryParse([string]$item.Value, [ref]$parsed) -or $parsed -eq [Guid]::Empty) {
        throw "$($item.Name) must be a non-empty GUID."
    }
    switch ($item.Target) {
        "Building" { $parsedBuildingId = $parsed }
        "Contract" { $parsedContractId = $parsed }
        "ActingUser" { $parsedActingUserId = $parsed }
        "ParkingAsset" { $parsedParkingAssetId = $parsed }
        "StorageAsset" { $parsedStorageAssetId = $parsed }
    }
}

if ($parsedParkingAssetId -eq $parsedStorageAssetId) {
    throw "ParkingAssetId and StorageAssetId must be different assets."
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
$reportPath = Join-Path $OutputDirectory "runner-asset-assignment-api-user-$runId.log"
$base = $BaseUrl.TrimEnd("/")
$contractEndpoint = "$base/api/v1/buildings/$parsedBuildingId/contracts/$parsedContractId"
$assignmentEndpoint = "$contractEndpoint/asset-assignments"
$parkingEndpoint = "$base/api/v1/buildings/$parsedBuildingId/contracts/$parsedContractId/parking-assignments"
$storageEndpoint = "$base/api/v1/buildings/$parsedBuildingId/contracts/$parsedContractId/storage-assignments"
$nonAdminUserId = [Guid]::NewGuid()
$results = New-Object System.Collections.Generic.List[object]
$report = New-Object System.Collections.Generic.List[string]
$httpClient = [System.Net.Http.HttpClient]::new()
$httpClient.Timeout = [TimeSpan]::FromSeconds(30)
$parkingAssignmentId = [Guid]::Empty
$storageAssignmentId = [Guid]::Empty
$validFrom = $null
$validFromText = $null
$parkingOpen = $false
$storageOpen = $false
$cleanupSucceeded = $false
$finalStatus = "BLOCKED"

function Write-Report {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Message)
    $report.Add($Message)
    Write-Host $Message
}

function Send-Request {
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
        $location = if ($null -ne $response.Headers.Location) { $response.Headers.Location.OriginalString } else { $null }

        return [pscustomobject]@{
            StatusCode = [int]$response.StatusCode
            Body = $bodyText
            Location = $location
            TransportError = $null
        }
    }
    catch {
        return [pscustomobject]@{
            StatusCode = 0
            Body = ""
            Location = $null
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
        [Guid]$ExpectedAssetId = [Guid]::Empty,
        [string]$ExpectedAssetType,
        [switch]$RequireVersionedLocation,
        [ValidateSet("None", "Open", "Closed")][string]$ValidateList = "None"
    )

    $response = Send-Request -Method $Method -RequestEndpoint $RequestEndpoint -Body $Body -ActorMode $ActorMode
    $passed = $response.StatusCode -eq $ExpectedStatus
    $detail = ""

    if ($passed -and $RequireVersionedLocation) {
        if ([string]::IsNullOrWhiteSpace($response.Location) -or
            -not $response.Location.Contains("/api/v1/buildings/$parsedBuildingId/contracts/$parsedContractId/asset-assignments")) {
            $passed = $false
            $detail = "201 response Location header is missing or does not point to the versioned assignment collection."
        }
    }

    if ($passed -and $ExpectedAssetId -ne [Guid]::Empty) {
        try {
            $parsed = $response.Body | ConvertFrom-Json
            $expectedType = if ($null -ne $ExpectedAssetType) { $ExpectedAssetType } else { "unknown" }
            if ($null -eq $parsed.assignmentId -or [Guid]::Parse([string]$parsed.assignmentId) -eq [Guid]::Empty) {
                $passed = $false
                $detail = "Response does not contain a valid assignmentId."
            }
            elseif ([string]$parsed.assetId -cne [string]$ExpectedAssetId) {
                $passed = $false
                $detail = "Response assetId did not match $ExpectedAssetId."
            }
            elseif ($null -ne $ExpectedAssetType -and [string]$parsed.assetType -cne $ExpectedAssetType) {
                $passed = $false
                $detail = "Response assetType did not match $expectedType."
            }
            elseif ($null -ne $validFromText -and [string]$parsed.validFrom -cne $validFromText) {
                $passed = $false
                $detail = "Response validFrom did not match the confirmed contract start date."
            }
        }
        catch {
            $passed = $false
            $detail = "Response assignment body could not be validated: $($_.Exception.Message)"
        }
    }

    if ($passed -and $ValidateList -ne "None") {
        try {
            $items = @($response.Body | ConvertFrom-Json)
            $parkingItem = @($items | Where-Object { [string]$_.assignmentId -ceq [string]$parkingAssignmentId } | Select-Object -First 1)
            $storageItem = @($items | Where-Object { [string]$_.assignmentId -ceq [string]$storageAssignmentId } | Select-Object -First 1)
            if ($parkingItem.Count -ne 1 -or $storageItem.Count -ne 1) {
                $passed = $false
                $detail = "Both newly created assignments were not present in the returned history."
            }
            elseif ($ValidateList -eq "Open" -and
                    ($null -ne $parkingItem[0].validTo -or $null -ne $storageItem[0].validTo)) {
                $passed = $false
                $detail = "Newly created assignments were expected to remain open before the close operations."
            }
            elseif ($ValidateList -eq "Closed" -and
                    ([string]$parkingItem[0].validTo -cne $validFromText -or
                     [string]$storageItem[0].validTo -cne $validFromText)) {
                $passed = $false
                $detail = "Closed assignment history did not retain the inclusive closing date."
            }
        }
        catch {
            $passed = $false
            $detail = "Assignment list response could not be validated: $($_.Exception.Message)"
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
        Location = $response.Location
        Detail = $detail
        ResponseBody = $response.Body
    })

    Write-Report "============================================================"
    Write-Report "TEST ID: $TestId"
    Write-Report "TEST: $Description"
    Write-Report "Expected HTTP status: $ExpectedStatus"
    Write-Report "Actual HTTP status: $($response.StatusCode)"
    if ($null -ne $response.Location) { Write-Report "Location: $($response.Location)" }
    Write-Report "Result: $(if ($passed) { 'PASS' } else { 'FAIL' })"
    if (-not [string]::IsNullOrWhiteSpace($detail)) { Write-Report "Detail: $detail" }

    return $response
}

try {
    Write-Report "RUNNER: runner-asset-assignment-api-user"
    Write-Report "BlueSky Contract Asset Assignment HTTP API Validation Suite"
    Write-Report "Run ID: $runId"
    Write-Report "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    Write-Report "Base URL: $base"
    Write-Report "Building ID: $parsedBuildingId"
    Write-Report "Contract ID: $parsedContractId"
    Write-Report "Parking asset ID: $parsedParkingAssetId"
    Write-Report "Storage asset ID: $parsedStorageAssetId"
    Write-Report "Acting administrator ID: $parsedActingUserId"
    Write-Report "Persistent-write confirmation: $ConfirmPersistentWrite"
    Write-Report "Only dedicated ASTAPI-* or TEST-* assets are accepted. Created assignment rows are closed and retained as history; they are not deleted."

    $contractResponse = Send-Request -Method "GET" -RequestEndpoint $contractEndpoint -Body $null -ActorMode "Admin"
    if ($contractResponse.StatusCode -ne 200) {
        throw "Precondition failed: contract detail returned HTTP $($contractResponse.StatusCode). $($contractResponse.Body)"
    }
    $contract = $contractResponse.Body | ConvertFrom-Json

    if ([string]$contract.id -cne [string]$parsedContractId -or
        [string]$contract.buildingId -cne [string]$parsedBuildingId) {
        throw "Precondition failed: contract does not belong to the supplied building."
    }
    if ([string]$contract.contractId -cne $ConfirmContractId) {
        throw "Safety confirmation failed: ConfirmContractId does not match the contract returned by the API."
    }
    if ([string]$contract.status -in @("Expired", "Revoked")) {
        throw "Precondition failed: an Expired or Revoked contract cannot receive a new asset assignment."
    }

    $validFrom = [DateOnly]::ParseExact([string]$contract.validFrom, "yyyy-MM-dd")
    $validFromText = $validFrom.ToString("yyyy-MM-dd")

    $parkingAssetResponse = Send-Request -Method "GET" -RequestEndpoint "$base/api/v1/buildings/$parsedBuildingId/assets/$parsedParkingAssetId" -Body $null -ActorMode "Admin"
    if ($parkingAssetResponse.StatusCode -ne 200) {
        throw "Precondition failed: parking asset detail returned HTTP $($parkingAssetResponse.StatusCode)."
    }
    $parkingAsset = $parkingAssetResponse.Body | ConvertFrom-Json

    $storageAssetResponse = Send-Request -Method "GET" -RequestEndpoint "$base/api/v1/buildings/$parsedBuildingId/assets/$parsedStorageAssetId" -Body $null -ActorMode "Admin"
    if ($storageAssetResponse.StatusCode -ne 200) {
        throw "Precondition failed: storage asset detail returned HTTP $($storageAssetResponse.StatusCode)."
    }
    $storageAsset = $storageAssetResponse.Body | ConvertFrom-Json

    foreach ($asset in @($parkingAsset, $storageAsset)) {
        if ([string]$asset.buildingId -cne [string]$parsedBuildingId) {
            throw "Precondition failed: a test asset does not belong to the supplied building."
        }
    }
    if ([string]$parkingAsset.assetType -cne "ParkingSpace") {
        throw "Precondition failed: ParkingAssetId must reference a ParkingSpace asset."
    }
    if ([string]$storageAsset.assetType -cne "StorageUnit") {
        throw "Precondition failed: StorageAssetId must reference a StorageUnit asset."
    }
    if ([string]$parkingAsset.assetCode -cne $ConfirmParkingAssetCode) {
        throw "Safety confirmation failed: ConfirmParkingAssetCode does not match the selected parking asset."
    }
    if ([string]$storageAsset.assetCode -cne $ConfirmStorageAssetCode) {
        throw "Safety confirmation failed: ConfirmStorageAssetCode does not match the selected storage asset."
    }
    if (-not ([string]$parkingAsset.assetCode).StartsWith("ASTAPI-",[System.StringComparison]::OrdinalIgnoreCase) -and
        -not ([string]$parkingAsset.assetCode).StartsWith("TEST-",[System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Safety check failed: parking test asset code must start with ASTAPI- or TEST-."
    }
    if (-not ([string]$storageAsset.assetCode).StartsWith("ASTAPI-",[System.StringComparison]::OrdinalIgnoreCase) -and
        -not ([string]$storageAsset.assetCode).StartsWith("TEST-",[System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Safety check failed: storage test asset code must start with ASTAPI- or TEST-."
    }

    $preList = Send-Request -Method "GET" -RequestEndpoint $assignmentEndpoint -Body $null -ActorMode "Admin"
    if ($preList.StatusCode -ne 200) {
        throw "Precondition failed: assignment history returned HTTP $($preList.StatusCode)."
    }
    $existing = @($preList.Body | ConvertFrom-Json)
    $openConflict = @($existing | Where-Object {
        ([string]$_.assetId -ceq [string]$parsedParkingAssetId -or
         [string]$_.assetId -ceq [string]$parsedStorageAssetId) -and
        $null -eq $_.validTo
    })
    if ($openConflict.Count -gt 0) {
        throw "Precondition failed: one or more test assets already have an open assignment to this contract. Close or replace the fixtures before running."
    }

    $parkingRequest = @{
        assetId = [string]$parsedParkingAssetId
        validFrom = $validFromText
    }
    $storageRequest = @{
        assetId = [string]$parsedStorageAssetId
        validFrom = $validFromText
    }
    $closeRequest = @{
        validTo = $validFromText
    }

    $null = Add-ApiCase -TestId "AST-ASG-API-001" -Description "Reject assignment creation without a Development acting-user header" -Method "POST" -RequestEndpoint $parkingEndpoint -Body $parkingRequest -ExpectedStatus 401 -ActorMode "Missing"
    $null = Add-ApiCase -TestId "AST-ASG-API-002" -Description "Reject assignment creation by a user without an active Building Administrator assignment" -Method "POST" -RequestEndpoint $parkingEndpoint -Body $parkingRequest -ExpectedStatus 403 -ActorMode "NonAdmin"

    $parkingCreate = Add-ApiCase -TestId "AST-ASG-API-003" -Description "Create a parking assignment and return a versioned Location header" -Method "POST" -RequestEndpoint $parkingEndpoint -Body $parkingRequest -ExpectedStatus 201 -ActorMode "Admin" -ExpectedAssetId $parsedParkingAssetId -ExpectedAssetType "ParkingSpace" -RequireVersionedLocation
    if ($parkingCreate.StatusCode -ne 201) { throw "Parking assignment creation failed; dependent tests were stopped." }
    $parkingAssignmentId = [Guid]::Parse([string](($parkingCreate.Body | ConvertFrom-Json).assignmentId))
    if ($parkingAssignmentId -eq [Guid]::Empty) { throw "Parking assignment response did not contain a valid assignment ID." }
    $parkingOpen = $true

    $null = Add-ApiCase -TestId "AST-ASG-API-004" -Description "Reject a second open assignment of the same parking asset to the same contract" -Method "POST" -RequestEndpoint $parkingEndpoint -Body $parkingRequest -ExpectedStatus 409 -ActorMode "Admin"

    $storageCreate = Add-ApiCase -TestId "AST-ASG-API-005" -Description "Create a storage assignment and return a versioned Location header" -Method "POST" -RequestEndpoint $storageEndpoint -Body $storageRequest -ExpectedStatus 201 -ActorMode "Admin" -ExpectedAssetId $parsedStorageAssetId -ExpectedAssetType "StorageUnit" -RequireVersionedLocation
    if ($storageCreate.StatusCode -ne 201) { throw "Storage assignment creation failed; dependent tests were stopped." }
    $storageAssignmentId = [Guid]::Parse([string](($storageCreate.Body | ConvertFrom-Json).assignmentId))
    if ($storageAssignmentId -eq [Guid]::Empty) { throw "Storage assignment response did not contain a valid assignment ID." }
    $storageOpen = $true

    $null = Add-ApiCase -TestId "AST-ASG-API-006" -Description "List the newly created open parking and storage assignments" -Method "GET" -RequestEndpoint $assignmentEndpoint -Body $null -ExpectedStatus 200 -ActorMode "Admin" -ValidateList "Open"

    $parkingClose = Add-ApiCase -TestId "AST-ASG-API-007" -Description "Close the parking assignment without deleting its history" -Method "PATCH" -RequestEndpoint "$parkingEndpoint/$parkingAssignmentId" -Body $closeRequest -ExpectedStatus 200 -ActorMode "Admin" -ExpectedAssetId $parsedParkingAssetId -ExpectedAssetType "ParkingSpace"
    if ($parkingClose.StatusCode -eq 200) { $parkingOpen = $false }

    $storageClose = Add-ApiCase -TestId "AST-ASG-API-008" -Description "Close the storage assignment without deleting its history" -Method "PATCH" -RequestEndpoint "$storageEndpoint/$storageAssignmentId" -Body $closeRequest -ExpectedStatus 200 -ActorMode "Admin" -ExpectedAssetId $parsedStorageAssetId -ExpectedAssetType "StorageUnit"
    if ($storageClose.StatusCode -eq 200) { $storageOpen = $false }

    $null = Add-ApiCase -TestId "AST-ASG-API-009" -Description "List both closed assignments and preserve their historical validity dates" -Method "GET" -RequestEndpoint $assignmentEndpoint -Body $null -ExpectedStatus 200 -ActorMode "Admin" -ValidateList "Closed"

    $null = Add-ApiCase -TestId "AST-ASG-API-010" -Description "Reject closing the already-closed parking assignment a second time" -Method "PATCH" -RequestEndpoint "$parkingEndpoint/$parkingAssignmentId" -Body $closeRequest -ExpectedStatus 409 -ActorMode "Admin"
}
catch {
    Write-Report "RUNNER ERROR: $($_.Exception.GetBaseException().Message)"
}
finally {
    if ($null -ne $validFromText) {
        try {
            # Discover by asset ID, not only the first response ID. This also cleans up
            # any unexpected duplicate row if the duplicate-rejection test exposes a defect.
            $beforeCleanup = Send-Request -Method "GET" -RequestEndpoint $assignmentEndpoint -Body $null -ActorMode "Admin"
            if ($beforeCleanup.StatusCode -ne 200) {
                throw "Could not read assignment history during cleanup (HTTP $($beforeCleanup.StatusCode))."
            }

            $beforeItems = @($beforeCleanup.Body | ConvertFrom-Json)
            $testAssetIds = @([string]$parsedParkingAssetId, [string]$parsedStorageAssetId)
            $openItems = @($beforeItems | Where-Object {
                [string]$_.assetId -in $testAssetIds -and $null -eq $_.validTo
            })

            foreach ($item in $openItems) {
                $assignmentIdToClose = [Guid]::Parse([string]$item.assignmentId)
                $route = if ([string]$item.assetType -ceq "ParkingSpace") { $parkingEndpoint } else { $storageEndpoint }
                $cleanup = Send-Request -Method "PATCH" -RequestEndpoint "$route/$assignmentIdToClose" -Body @{ validTo = $validFromText } -ActorMode "Admin"
                if ($cleanup.StatusCode -ne 200) {
                    Write-Report "CLEANUP FAILED: assignment $assignmentIdToClose returned HTTP $($cleanup.StatusCode)."
                }
                else {
                    Write-Report "CLEANUP: assignment $assignmentIdToClose closed and retained."
                }
            }

            $afterCleanup = Send-Request -Method "GET" -RequestEndpoint $assignmentEndpoint -Body $null -ActorMode "Admin"
            if ($afterCleanup.StatusCode -ne 200) {
                throw "Could not verify assignment history after cleanup (HTTP $($afterCleanup.StatusCode))."
            }

            $afterItems = @($afterCleanup.Body | ConvertFrom-Json)
            $remainingOpen = @($afterItems | Where-Object {
                [string]$_.assetId -in $testAssetIds -and $null -eq $_.validTo
            })
            $cleanupSucceeded = $remainingOpen.Count -eq 0
            if (-not $cleanupSucceeded) {
                $remainingIds = @($remainingOpen | ForEach-Object { [string]$_.assignmentId })
                Write-Report "CRITICAL: open test assignments remain: $($remainingIds -join ', '). Inspect before rerunning."
            }
        }
        catch {
            $cleanupSucceeded = $false
            Write-Report "CRITICAL CLEANUP ERROR: $($_.Exception.GetBaseException().Message)"
        }
    }
    else {
        $cleanupSucceeded = $true
    }

    $httpClient.Dispose()
    Write-Report "Cleanup verified: $cleanupSucceeded"
    Write-Report "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    $report | Out-File -LiteralPath $reportPath -Encoding utf8
}

$passed = @($results | Where-Object { $_.Passed }).Count
$failed = $results.Count - $passed
$complete = $results.Count -eq 10
$allClosed = $cleanupSucceeded
$allPassed = $complete -and $failed -eq 0 -and $allClosed
$finalStatus = if ($allPassed) { "PASS" } elseif ($results.Count -eq 0) { "BLOCKED" } else { "FAIL" }

Write-Host ""
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "ASSET ASSIGNMENT API TEST SUMMARY" -ForegroundColor Cyan
Write-Host "Status: $finalStatus"
Write-Host "HTTP Results: $passed PASSED / $failed FAILED / $($results.Count) EXECUTED"
Write-Host "All created assignment rows closed: $allClosed"
Write-Host "Report: $reportPath"
Write-Host "==================================================" -ForegroundColor Cyan

if ($finalStatus -eq "PASS") { exit 0 }
if ($finalStatus -eq "BLOCKED") { exit 2 }
exit 1
