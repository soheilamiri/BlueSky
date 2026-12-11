[CmdletBinding()]
param(
    [string]$BaseUrl = "http://localhost:8080",
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BuildingId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ActingUserId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$NonAdminUserId,
    [Parameter(Mandatory)][ValidateSet("DEVELOPMENT")][string]$ConfirmDevelopmentTarget,
    [Parameter(Mandatory)][ValidateSet("YES")][string]$ConfirmPersistentWrite,
    [string]$BearerToken,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

$ErrorActionPreference = "Stop"
$BaseUrl = $BaseUrl.TrimEnd("/")
$parsedBuildingId = [Guid]::Empty
$parsedActingUserId = [Guid]::Empty
$parsedNonAdminUserId = [Guid]::Empty

if (-not [Guid]::TryParse($BuildingId, [ref]$parsedBuildingId) -or $parsedBuildingId -eq [Guid]::Empty) {
    throw "BuildingId must be a non-empty GUID."
}
if (-not [Guid]::TryParse($ActingUserId, [ref]$parsedActingUserId) -or $parsedActingUserId -eq [Guid]::Empty) {
    throw "ActingUserId must be a non-empty GUID."
}
if (-not [Guid]::TryParse($NonAdminUserId, [ref]$parsedNonAdminUserId) -or $parsedNonAdminUserId -eq [Guid]::Empty) {
    throw "NonAdminUserId must be a non-empty GUID."
}
if ($parsedActingUserId -eq $parsedNonAdminUserId) {
    throw "NonAdminUserId must differ from ActingUserId."
}

$baseUri = $null
if (-not [System.Uri]::TryCreate($BaseUrl, [System.UriKind]::Absolute, [ref]$baseUri) -or
    $baseUri.Scheme -notin @("http", "https")) {
    throw "BaseUrl must be an absolute HTTP or HTTPS URL."
}

if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

$runId = (Get-Date -Format "yyyyMMddHHmmss") + (Get-Random -Minimum 1000 -Maximum 9999)
$prefix = "ASTAPI-$runId"
$endpoint = "$BaseUrl/api/v1/buildings/$parsedBuildingId/assets"
$reportPath = Join-Path $OutputDirectory "runner-asset-api-user-$runId.txt"
$results = New-Object System.Collections.Generic.List[object]
$report = New-Object System.Collections.Generic.List[string]

function Invoke-AssetApiTest {
    param(
        [Parameter(Mandatory)][string]$TestId,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][hashtable]$Body,
        [Parameter(Mandatory)][int]$ExpectedStatus,
        [string]$RequestEndpoint = $endpoint,
        [string]$RequestActingUserId = $ActingUserId,
        [switch]$OmitActingUserHeader,
        [switch]$UseInvalidActingUserHeader,
        [switch]$ValidateSuccessResponse
    )

    $json = $Body | ConvertTo-Json -Depth 10
    $actualStatus = 0
    $responseBody = ""
    $responseLocation = $null
    $transportError = $null
    $client = $null
    $request = $null
    $response = $null

    try {
        $client = [System.Net.Http.HttpClient]::new()
        $client.Timeout = [TimeSpan]::FromSeconds(30)
        $request = [System.Net.Http.HttpRequestMessage]::new(
            [System.Net.Http.HttpMethod]::Post,
            $RequestEndpoint
        )
        $request.Content = [System.Net.Http.StringContent]::new(
            $json,
            [System.Text.Encoding]::UTF8,
            "application/json"
        )

        if (-not [string]::IsNullOrWhiteSpace($BearerToken)) {
            $request.Headers.Authorization =
                [System.Net.Http.Headers.AuthenticationHeaderValue]::new("Bearer", $BearerToken)
        }

        if ($UseInvalidActingUserHeader) {
            $request.Headers.Add("X-Development-Acting-User-Id", "not-a-guid")
        }
        elseif (-not $OmitActingUserHeader) {
            $request.Headers.Add("X-Development-Acting-User-Id", $RequestActingUserId)
        }

        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        $actualStatus = [int]$response.StatusCode
        $responseBody = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $responseLocation = if ($null -ne $response.Headers.Location) { $response.Headers.Location.OriginalString } else { $null }
    }
    catch {
        $transportError = $_.Exception.GetBaseException().Message
    }
    finally {
        if ($null -ne $response) { $response.Dispose() }
        if ($null -ne $request) { $request.Dispose() }
        if ($null -ne $client) { $client.Dispose() }
    }

    $passed = ($actualStatus -eq $ExpectedStatus)
    $parsed = $null
    if (-not [string]::IsNullOrWhiteSpace($responseBody)) {
        try { $parsed = $responseBody | ConvertFrom-Json } catch {}
    }

    if ($ValidateSuccessResponse -and $passed) {
        foreach ($property in @("id", "buildingId", "assetCode", "name", "assetType", "category", "status")) {
            if ($null -eq $parsed -or
                -not ($parsed.PSObject.Properties.Name -contains $property) -or
                [string]::IsNullOrWhiteSpace([string]$parsed.$property)) {
                $passed = $false
                break
            }
        }

        if ($null -ne $parsed) {
            if ($parsed.assetCode -ne $Body.assetCode -or
                $parsed.buildingId -ne [string]$parsedBuildingId) {
                $passed = $false
            }

            $expectedLocation = "/api/v1/buildings/$parsedBuildingId/assets/$($parsed.id)"
            $actualLocationPath = $responseLocation
            if ($responseLocation -match "^https?://") {
                $actualLocationPath = ([System.Uri]$responseLocation).AbsolutePath
            }
            if ([string]$actualLocationPath -cne $expectedLocation) {
                $passed = $false
            }
        }
    }

    $results.Add([pscustomobject]@{
        TestId = $TestId
        Name = $Name
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $actualStatus
        Passed = $passed
        TransportError = $transportError
        ResponseBody = $responseBody
        Location = $responseLocation
    })

    $report.Add("============================================================")
    $report.Add("TEST ID: $TestId")
    $report.Add("TEST: $Name")
    $report.Add("Expected HTTP status: $ExpectedStatus")
    $report.Add("Actual HTTP status:   $actualStatus")
    $report.Add("Result: $(if ($passed) { 'PASS' } else { 'FAIL' })")
    $report.Add("Request JSON: $json")
    $report.Add("Response body: $(if ([string]::IsNullOrWhiteSpace($responseBody)) { '<empty>' } else { $responseBody })")
    $report.Add("Location header: $(if ([string]::IsNullOrWhiteSpace($responseLocation)) { '<missing>' } else { $responseLocation })")
    if ($null -ne $transportError) { $report.Add("Transport error: $transportError") }
    $report.Add("")
}

$validBody = @{
    assetCode = "$prefix-01"
    name = "Asset API positive control $runId"
    assetType = "General"
    category = "Other"
    description = "Created by the BlueSky asset API validation runner."
    status = "Active"
}

$invalidCodeBody = @{
    assetCode = "INVALID CODE $runId"
    name = "Invalid asset code test"
    assetType = "General"
    category = "Other"
    status = "Active"
}

$invalidTypeBody = @{
    assetCode = "$prefix-03"
    name = "Invalid asset type test"
    assetType = "NotAnAssetType"
    category = "Other"
    status = "Active"
}

$blankNameBody = @{
    assetCode = "$prefix-04"
    name = "   "
    assetType = "General"
    category = "Other"
    status = "Active"
}

$missingBuildingId = [Guid]::NewGuid()
$missingBuildingEndpoint = "$BaseUrl/api/v1/buildings/$missingBuildingId/assets"

$report.Add("RUNNER: runner-asset-api-user")
$report.Add("BlueSky Asset Registration API Validation Suite")
$report.Add("Run ID: $runId")
$report.Add("Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
$report.Add("Base URL: $BaseUrl")
$report.Add("Endpoint: POST $endpoint")
$report.Add("Building ID: $parsedBuildingId")
$report.Add("Acting admin user ID: $parsedActingUserId")
$report.Add("Non-admin user ID: $parsedNonAdminUserId")
$report.Add("A successful registration creates one persistent asset. This runner does not delete it.")
$report.Add("The duplicate test reuses the same asset code and must not create another row.")
$report.Add("")

Invoke-AssetApiTest -TestId "AST-API-AUTH-001" -Name "Reject missing development acting-user header" -Body $validBody -ExpectedStatus 401 -OmitActingUserHeader
Invoke-AssetApiTest -TestId "AST-API-AUTH-002" -Name "Reject malformed development acting-user header" -Body $validBody -ExpectedStatus 401 -UseInvalidActingUserHeader
Invoke-AssetApiTest -TestId "AST-API-CRE-001" -Name "Register asset as active building administrator" -Body $validBody -ExpectedStatus 201 -ValidateSuccessResponse
Invoke-AssetApiTest -TestId "AST-API-CRE-002" -Name "Reject duplicate asset code within the same building" -Body $validBody -ExpectedStatus 409
Invoke-AssetApiTest -TestId "AST-API-AUTH-003" -Name "Reject user without active building administrator assignment" -Body $validBody -ExpectedStatus 403 -RequestActingUserId ([string]$parsedNonAdminUserId)
Invoke-AssetApiTest -TestId "AST-API-RES-001" -Name "Return not found for a nonexistent building" -Body $validBody -ExpectedStatus 404 -RequestEndpoint $missingBuildingEndpoint -RequestActingUserId ([string]$parsedActingUserId)

Invoke-AssetApiTest -TestId "AST-API-VAL-001" -Name "Reject asset code containing invalid characters" -Body $invalidCodeBody -ExpectedStatus 400
Invoke-AssetApiTest -TestId "AST-API-VAL-002" -Name "Reject unsupported asset type" -Body $invalidTypeBody -ExpectedStatus 400
Invoke-AssetApiTest -TestId "AST-API-VAL-003" -Name "Reject whitespace-only asset name" -Body $blankNameBody -ExpectedStatus 400

$passed = @($results | Where-Object { $_.Passed }).Count
$failed = $results.Count - $passed
$report.Add("============================================================")
$report.Add("SUMMARY")
$report.Add("Total tests: $($results.Count)")
$report.Add("Passed: $passed")
$report.Add("Failed: $failed")
$report.Add("Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
$report | Out-File -LiteralPath $reportPath -Encoding utf8

Write-Host ""
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "ASSET API TEST SUMMARY" -ForegroundColor Cyan
Write-Host "Run ID: $runId"
Write-Host "HTTP Results: $passed PASSED / $failed FAILED"
Write-Host "Report: $reportPath"
Write-Host "==================================================" -ForegroundColor Cyan

if ($failed -gt 0) { exit 1 }
