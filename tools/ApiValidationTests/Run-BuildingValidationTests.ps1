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
        [string]$Name,
        [hashtable]$RequestBody,
        [int]$ExpectedStatus,
        [string]$ExpectedErrorKey,
        [string]$ExpectedTimezone
    )

    $json = $RequestBody | ConvertTo-Json -Depth 10
    $actualStatus = 0
    $responseBody = ""
    $transportError = $null

    try {
        $response = Invoke-WebRequest -Uri "$BaseUrl/api/v1/buildings" -Method Post -ContentType "application/json" -Body $json -UseBasicParsing -TimeoutSec 30
        $actualStatus = [int]$response.StatusCode
        $responseBody = [string]$response.Content
    }
    catch {
        $httpResponse = $_.Exception.Response

        if ($null -ne $httpResponse) {
            $actualStatus = [int]$httpResponse.StatusCode

            # Windows PowerShell commonly exposes HttpWebResponse; PowerShell 7
            # commonly exposes HttpResponseMessage.
            if ($null -ne $httpResponse.Content -and $httpResponse.Content -is [System.Net.Http.HttpContent]) {
                $responseBody = $httpResponse.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            }
            elseif ($null -ne $httpResponse.GetResponseStream()) {
                $stream = $httpResponse.GetResponseStream()
                $reader = New-Object System.IO.StreamReader($stream)
                try {
                    $responseBody = $reader.ReadToEnd()
                }
                finally {
                    $reader.Dispose()
                }
            }
        }
        else {
            $transportError = $_.Exception.Message
        }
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
        Name = $Name
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $actualStatus
        Passed = $passed
        ExpectedErrorKey = $ExpectedErrorKey
        TransportError = $transportError
        ResponseBody = $responseBody
    }

    Add-ReportLine "============================================================"
    Add-ReportLine "TEST: $Name"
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

Invoke-BuildingApiTest -Name "Valid request with Europe/Helsinki" -RequestBody $ValidBody -ExpectedStatus 201 -ExpectedTimezone "Europe/Helsinki"
Invoke-BuildingApiTest -Name "Invalid IANA timezone" -RequestBody $InvalidTimezoneBody -ExpectedStatus 400 -ExpectedErrorKey "Timezone"
Invoke-BuildingApiTest -Name "Missing building name" -RequestBody $MissingNameBody -ExpectedStatus 400 -ExpectedErrorKey "Name"
Invoke-BuildingApiTest -Name "Whitespace-only building name" -RequestBody $WhitespaceNameBody -ExpectedStatus 400 -ExpectedErrorKey "Name"
Invoke-BuildingApiTest -Name "Country code is not two uppercase letters" -RequestBody $InvalidCountryBody -ExpectedStatus 400 -ExpectedErrorKey "CountryCode"
Invoke-BuildingApiTest -Name "Whitespace-only city" -RequestBody $WhitespaceCityBody -ExpectedStatus 400 -ExpectedErrorKey "City"
Invoke-BuildingApiTest -Name "Whitespace-only street address" -RequestBody $WhitespaceStreetBody -ExpectedStatus 400 -ExpectedErrorKey "StreetAddress"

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
Add-ReportLine "Run Verify-BuildingValidationTests.sql in Jam SQL Studio."
Add-ReportLine "Replace <RUN_ID> in that SQL file with this exact Run ID: $RunId"
Add-ReportLine "Expected database result: positive control has 1 building and 1 address;"
Add-ReportLine "all six invalid requests have 0 buildings and 0 addresses."
Add-ReportLine ""
Add-ReportLine "HTTP test status and database integrity are separate checks."
Add-ReportLine "A complete PASS requires both this report and the SQL verification to match expectations."

$Report | Out-File -FilePath $ReportPath -Encoding UTF8

Write-Host ""
Write-Host "Validation suite finished." -ForegroundColor Cyan
Write-Host "Run ID: $RunId"
Write-Host "HTTP tests passed: $passedCount / $($Results.Count)"
Write-Host "HTTP tests failed: $failedCount"
Write-Host "Report: $ReportPath"
Write-Host "Next: run tools/ApiValidationTests/Verify-BuildingValidationTests.sql in Jam SQL Studio."
Write-Host ""

if ($failedCount -gt 0) {
    exit 1
}
