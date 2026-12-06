[CmdletBinding()]
param(
    [string]$BaseUrl = "http://localhost:8080",
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

$ErrorActionPreference = "Stop"
$BaseUrl = $BaseUrl.TrimEnd("/")
$RunId = (Get-Date -Format "yyyyMMddHHmmss") + (Get-Random -Minimum 1000 -Maximum 9999)
$Prefix = "AUTOVAL-$RunId"
$StreetPrefix = "Validation Suite $RunId"
$ReportPath = Join-Path $OutputDirectory "BuildingValidation-$RunId.txt"

if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

$Report = New-Object System.Collections.Generic.List[string]
$Results = New-Object System.Collections.Generic.List[object]

function Add-ReportLine {
    param([string]$Text = "")
    $Report.Add($Text)
}

function Invoke-BuildingApiTest {
    param(
        [Parameter(Mandatory)][string]$TestId,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string[]]$Description,
        [hashtable]$RequestBody,
        [int]$ExpectedStatus,
        [string]$ExpectedErrorKey,
        [string]$ExpectedTimezone
    )

    $json = $RequestBody | ConvertTo-Json -Depth 10
    $actualStatus = 0
    $responseBody = ""
    $transportError = $null

    $client = $null
    $request = $null
    $response = $null

    try {
        # Read the response content before disposing the response. HttpClient
        # does not throw for HTTP 4xx/5xx, so validation responses remain readable.
        $client = [System.Net.Http.HttpClient]::new()
        $client.Timeout = [TimeSpan]::FromSeconds(30)

        $request = [System.Net.Http.HttpRequestMessage]::new(
            [System.Net.Http.HttpMethod]::Post,
            "$BaseUrl/api/v1/buildings"
        )
        $request.Content = [System.Net.Http.StringContent]::new(
            $json,
            [System.Text.Encoding]::UTF8,
            "application/json"
        )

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
    $parsedResponse = $null

    if (-not [string]::IsNullOrWhiteSpace($responseBody)) {
        try {
            $parsedResponse = $responseBody | ConvertFrom-Json
        }
        catch {
            # Keep the raw response in the report; JSON parsing is an additional assertion.
        }
    }

    if ($ExpectedStatus -eq 400 -and -not [string]::IsNullOrWhiteSpace($ExpectedErrorKey)) {
        $errorKeys = @()
        if ($null -ne $parsedResponse -and $null -ne $parsedResponse.errors) {
            $errorKeys = @($parsedResponse.errors.PSObject.Properties.Name)
        }

        if ($errorKeys -notcontains $ExpectedErrorKey) {
            $passed = $false
        }
    }

    if ($ExpectedStatus -eq 201 -and -not [string]::IsNullOrWhiteSpace($ExpectedTimezone)) {
        if ($null -eq $parsedResponse -or $parsedResponse.timezone -ne $ExpectedTimezone) {
            $passed = $false
        }
    }

    $result = [pscustomobject]@{
        TestId = $TestId
        Name = $Name
        Description = $Description
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $actualStatus
        Passed = $passed
        ExpectedErrorKey = $ExpectedErrorKey
        TransportError = $transportError
        ResponseBody = $responseBody
    }

    Add-ReportLine "============================================================"
    Add-ReportLine "TEST ID: $TestId"
    Add-ReportLine "TEST: $Name"
    foreach ($descriptionLine in $Description) {
        Add-ReportLine "DESCRIPTION: $descriptionLine"
    }
    Add-ReportLine "Expected HTTP status: $ExpectedStatus"
    Add-ReportLine "Actual HTTP status:   $actualStatus"
    Add-ReportLine "Result:               $(if ($passed) { 'PASS' } else { 'FAIL' })"
    if (-not [string]::IsNullOrWhiteSpace($ExpectedErrorKey)) {
        Add-ReportLine "Expected validation key: $ExpectedErrorKey"
    }
    Add-ReportLine "Request JSON:"
    Add-ReportLine $json
    Add-ReportLine "Response body:"
    Add-ReportLine $(if ([string]::IsNullOrWhiteSpace($responseBody)) { "<empty>" } else { $responseBody })
    if ($null -ne $transportError) {
        Add-ReportLine "Transport error: $transportError"
    }
    Add-ReportLine ""

    $Results.Add($result)
}

$ValidBody = @{
    name = "Validation Suite Positive Control"
    buildingPlateNumber = "$Prefix-01"
    timezone = "Europe/Helsinki"
    address = @{
        countryCode = "FI"
        postalCode = "00100"
        city = "Helsinki"
        streetAddress = "$StreetPrefix 01"
    }
}

$InvalidTimezoneBody = @{
    name = "Validation Suite Invalid Timezone"
    buildingPlateNumber = "$Prefix-02"
    timezone = "Europe/InvalidCity"
    address = @{
        countryCode = "FI"
        postalCode = "00100"
        city = "Helsinki"
        streetAddress = "$StreetPrefix 02"
    }
}

$MissingNameBody = @{
    buildingPlateNumber = "$Prefix-03"
    timezone = "Europe/Helsinki"
    address = @{
        countryCode = "FI"
        postalCode = "00100"
        city = "Helsinki"
        streetAddress = "$StreetPrefix 03"
    }
}

$WhitespaceNameBody = @{
    name = "   "
    buildingPlateNumber = "$Prefix-04"
    timezone = "Europe/Helsinki"
    address = @{
        countryCode = "FI"
        postalCode = "00100"
        city = "Helsinki"
        streetAddress = "$StreetPrefix 04"
    }
}

$InvalidCountryBody = @{
    name = "Validation Suite Invalid Country"
    buildingPlateNumber = "$Prefix-05"
    timezone = "Europe/Helsinki"
    address = @{
        countryCode = "FIN"
        postalCode = "00100"
        city = "Helsinki"
        streetAddress = "$StreetPrefix 05"
    }
}

$WhitespaceCityBody = @{
    name = "Validation Suite Whitespace City"
    buildingPlateNumber = "$Prefix-06"
    timezone = "Europe/Helsinki"
    address = @{
        countryCode = "FI"
        postalCode = "00100"
        city = "   "
        streetAddress = "$StreetPrefix 06"
    }
}

$WhitespaceStreetBody = @{
    name = "Validation Suite Whitespace Street"
    buildingPlateNumber = "$Prefix-07"
    timezone = "Europe/Helsinki"
    address = @{
        countryCode = "FI"
        postalCode = "00100"
        city = "Helsinki"
        region = "$StreetPrefix 07"
        streetAddress = "   "
    }
}

Add-ReportLine "BlueSky Building Creation API Validation Suite"
Add-ReportLine "Run ID: $RunId"
Add-ReportLine "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
Add-ReportLine "Base URL: $BaseUrl"
Add-ReportLine "Endpoint: POST $BaseUrl/api/v1/buildings"
Add-ReportLine "Unique plate prefix: $Prefix"
Add-ReportLine "Unique street prefix: $StreetPrefix"
Add-ReportLine "Positive control creates one building and one physical address."
Add-ReportLine "Negative tests are expected to return HTTP 400 and create no rows."
Add-ReportLine ""

Invoke-BuildingApiTest -TestId "BLD-CRE-001" -Name "Valid request with Europe/Helsinki" -Description @(
    "Submits a complete building-creation request with a valid IANA timezone."
    "Expects HTTP 201 and the response to preserve Europe/Helsinki."
    "Acts as the positive control for the database-write verification."
) -RequestBody $ValidBody -ExpectedStatus 201 -ExpectedTimezone "Europe/Helsinki"
Invoke-BuildingApiTest -TestId "BLD-VAL-001" -Name "Invalid IANA timezone" -Description @(
    "Submits a syntactically plausible but nonexistent IANA timezone identifier."
    "Expects HTTP 400 with a Timezone validation error."
    "Verifies invalid timezone input is rejected before persistence."
) -RequestBody $InvalidTimezoneBody -ExpectedStatus 400 -ExpectedErrorKey "Timezone"
Invoke-BuildingApiTest -TestId "BLD-VAL-002" -Name "Missing building name" -Description @(
    "Omits the required Name property from an otherwise valid request."
    "Expects HTTP 400 with a Name validation error."
    "Verifies missing required input is rejected before persistence."
) -RequestBody $MissingNameBody -ExpectedStatus 400 -ExpectedErrorKey "Name"
Invoke-BuildingApiTest -TestId "BLD-VAL-003" -Name "Whitespace-only building name" -Description @(
    "Supplies spaces only for the required Name property."
    "Expects HTTP 400 with a Name validation error."
    "Verifies whitespace-only required input is not accepted."
) -RequestBody $WhitespaceNameBody -ExpectedStatus 400 -ExpectedErrorKey "Name"
Invoke-BuildingApiTest -TestId "BLD-VAL-004" -Name "Country code is not two uppercase letters" -Description @(
    "Supplies a three-letter country code instead of the required two-letter format."
    "Expects HTTP 400 with a CountryCode validation error."
    "Verifies the DTO's country-code format rule."
) -RequestBody $InvalidCountryBody -ExpectedStatus 400 -ExpectedErrorKey "CountryCode"
Invoke-BuildingApiTest -TestId "BLD-VAL-005" -Name "Whitespace-only city" -Description @(
    "Supplies spaces only for the required City property."
    "Expects HTTP 400 with a City validation error."
    "Verifies invalid required address input is rejected before persistence."
) -RequestBody $WhitespaceCityBody -ExpectedStatus 400 -ExpectedErrorKey "City"
Invoke-BuildingApiTest -TestId "BLD-VAL-006" -Name "Whitespace-only street address" -Description @(
    "Supplies spaces only for the required StreetAddress property."
    "Expects HTTP 400 with a StreetAddress validation error."
    "Verifies invalid required address input is rejected before persistence."
) -RequestBody $WhitespaceStreetBody -ExpectedStatus 400 -ExpectedErrorKey "StreetAddress"

$SqlTemplatePath = Join-Path $PSScriptRoot "Verify-BuildingValidationTests.sql"
$SqlReportPath = Join-Path $OutputDirectory "Verify-BuildingValidationTests-$RunId.sql"
$SqlTemplate = Get-Content -LiteralPath $SqlTemplatePath -Raw
$SqlForThisRun = $SqlTemplate.Replace("<RUN_ID>", $RunId)
[System.IO.File]::WriteAllText(
    $SqlReportPath,
    $SqlForThisRun,
    [System.Text.UTF8Encoding]::new($false)
)

$passedCount = @($Results | Where-Object { $_.Passed }).Count
$failedCount = $Results.Count - $passedCount

Add-ReportLine "============================================================"
Add-ReportLine "SUMMARY"
Add-ReportLine "Total tests: $($Results.Count)"
Add-ReportLine "Passed:      $passedCount"
Add-ReportLine "Failed:      $failedCount"
Add-ReportLine "Finished:    $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
Add-ReportLine ""
Add-ReportLine "DATABASE VERIFICATION"
Add-ReportLine "A run-specific SQL file is generated automatically; no manual Run ID replacement is required."
Add-ReportLine "Generated SQL: $SqlReportPath"
Add-ReportLine "Open that generated file in Jam SQL Studio and execute the entire query."
Add-ReportLine "Expected database result: positive control has 1 building and 1 address;"
Add-ReportLine "all six invalid requests have 0 buildings and 0 addresses."
Add-ReportLine ""
Add-ReportLine "HTTP test status and database integrity are separate checks."
Add-ReportLine "A complete PASS requires both this report and the SQL verification to match expectations."

$Report | Out-File -FilePath $ReportPath -Encoding UTF8

Write-Host ""
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "BLUESKY BUILDING VALIDATION TEST SUMMARY" -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "Run ID: $RunId" -ForegroundColor Yellow
Write-Host "HTTP Results: $passedCount PASSED / $failedCount FAILED"
Write-Host ""
Write-Host "DATABASE VERIFICATION" -ForegroundColor Cyan
Write-Host "Generated SQL file (Run ID already inserted):"
Write-Host $SqlReportPath -ForegroundColor Yellow
Write-Host "Open this generated file in Jam SQL Studio and execute the entire query."
Write-Host ""
Write-Host "Report: $ReportPath"
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host ""

if ($failedCount -gt 0) {
    exit 1
}
