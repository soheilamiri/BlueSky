[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$AssetEndpoint,
    [Parameter(Mandatory)][ValidateSet("DEVELOPMENT")][string]$ConfirmDevelopmentTarget,
    [int]$ExpectedCreateStatus = 201,
    [int]$ExpectedValidationStatus = 400,
    [string]$BearerToken,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

$ErrorActionPreference = "Stop"
$AssetEndpoint = $AssetEndpoint.Trim()
$uri = $null
if (-not [System.Uri]::TryCreate($AssetEndpoint, [System.UriKind]::Absolute, [ref]$uri)) {
    throw "AssetEndpoint must be an absolute HTTP or HTTPS URL."
}
if ($uri.Scheme -notin @("http", "https")) {
    throw "AssetEndpoint must use HTTP or HTTPS."
}
if ($ExpectedCreateStatus -lt 200 -or $ExpectedCreateStatus -ge 300) {
    throw "ExpectedCreateStatus must be a successful 2xx status."
}
if ($ExpectedValidationStatus -lt 400 -or $ExpectedValidationStatus -ge 500) {
    throw "ExpectedValidationStatus must be a 4xx status."
}

if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

$runId = (Get-Date -Format "yyyyMMddHHmmss") + (Get-Random -Minimum 1000 -Maximum 9999)
$prefix = "ASTAPI-$runId"
$reportPath = Join-Path $OutputDirectory "runner-asset-api-user-$runId.txt"
$results = New-Object System.Collections.Generic.List[object]
$report = New-Object System.Collections.Generic.List[string]

function Invoke-AssetApiTest {
    param(
        [Parameter(Mandatory)][string]$TestId,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][hashtable]$Body,
        [Parameter(Mandatory)][int]$ExpectedStatus,
        [switch]$ValidateSuccessResponse
    )

    $json = $Body | ConvertTo-Json -Depth 10
    $actualStatus = 0
    $responseBody = ""
    $transportError = $null
    $client = $null
    $request = $null
    $response = $null

    try {
        $client = [System.Net.Http.HttpClient]::new()
        $client.Timeout = [TimeSpan]::FromSeconds(30)
        $request = [System.Net.Http.HttpRequestMessage]::new(
            [System.Net.Http.HttpMethod]::Post,
            $AssetEndpoint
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

        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        $actualStatus = [int]$response.StatusCode
        $responseBody = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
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
        if ($null -ne $parsed -and $parsed.assetCode -ne $Body.assetCode) {
            $passed = $false
        }
    }

    $result = [pscustomobject]@{
        TestId = $TestId
        Name = $Name
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $actualStatus
        Passed = $passed
        TransportError = $transportError
        ResponseBody = $responseBody
    }
    $results.Add($result)

    $report.Add("============================================================")
    $report.Add("TEST ID: $TestId")
    $report.Add("TEST: $Name")
    $report.Add("Expected HTTP status: $ExpectedStatus")
    $report.Add("Actual HTTP status:   $actualStatus")
    $report.Add("Result: $(if ($passed) { 'PASS' } else { 'FAIL' })")
    $report.Add("Request JSON: $json")
    $report.Add("Response body: $(if ([string]::IsNullOrWhiteSpace($responseBody)) { '<empty>' } else { $responseBody })")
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

$report.Add("RUNNER: runner-asset-api-user")
$report.Add("BlueSky Asset API Validation Suite")
$report.Add("Run ID: $runId")
$report.Add("Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
$report.Add("Endpoint: POST $AssetEndpoint")
$report.Add("A valid request creates one asset in the selected development building.")
$report.Add("Negative requests must be rejected without creating an asset.")
$report.Add("This runner does not clean up the positive-control asset.")
$report.Add("")

Invoke-AssetApiTest -TestId "AST-API-CRE-001" -Name "Valid asset registration" -Body $validBody -ExpectedStatus $ExpectedCreateStatus -ValidateSuccessResponse
Invoke-AssetApiTest -TestId "AST-API-VAL-001" -Name "Reject asset code containing invalid characters" -Body $invalidCodeBody -ExpectedStatus $ExpectedValidationStatus
Invoke-AssetApiTest -TestId "AST-API-VAL-002" -Name "Reject unsupported asset type" -Body $invalidTypeBody -ExpectedStatus $ExpectedValidationStatus
Invoke-AssetApiTest -TestId "AST-API-VAL-003" -Name "Reject whitespace-only asset name" -Body $blankNameBody -ExpectedStatus $ExpectedValidationStatus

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
