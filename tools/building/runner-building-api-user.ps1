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
$ReportPath = Join-Path $OutputDirectory "runner-building-api-user-$RunId.txt"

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

$UnassignedCountryBody = @{
    name = "Validation Suite Unassigned Country Code"
    buildingPlateNumber = "$Prefix-22"
    timezone = "Europe/Helsinki"
    address = @{
        countryCode = "QQ"
        postalCode = "00100"
        city = "Helsinki"
        streetAddress = "$StreetPrefix 22"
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

Add-ReportLine "RUNNER: runner-building-api-user"
Add-ReportLine "BlueSky Building Creation API Validation Suite"
Add-ReportLine "Run ID: $RunId"
Add-ReportLine "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
Add-ReportLine "Base URL: $BaseUrl"
Add-ReportLine "Endpoint: POST $BaseUrl/api/v1/buildings"
Add-ReportLine "Unique plate prefix: $Prefix"
Add-ReportLine "Unique street prefix: $StreetPrefix"
Add-ReportLine "Positive control creates one building and one physical address."
Add-ReportLine "Invalid-input tests expect HTTP 400; the duplicate-creation test expects HTTP 409 and no additional rows."
Add-ReportLine ""

Invoke-BuildingApiTest -TestId "BLD-CRE-001" -Name "Valid request with Europe/Helsinki" -Description @(
    "Submits a complete building-creation request with a valid IANA timezone."
    "Expects HTTP 201 and the response to preserve Europe/Helsinki."
    "Acts as the positive control for the database-write verification."
) -RequestBody $ValidBody -ExpectedStatus 201 -ExpectedTimezone "Europe/Helsinki"
Invoke-BuildingApiTest -TestId "BLD-CRE-002" -Name "Duplicate building plate at the same physical address" -Description @(
    "Repeats the exact successful building-creation request from BLD-CRE-001."
    "Expects HTTP 409 Conflict because the building plate is already registered at that physical address."
    "Verifies a duplicate request is rejected without creating another building or physical address."
) -RequestBody $ValidBody -ExpectedStatus 409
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
Invoke-BuildingApiTest -TestId "BLD-VAL-021" -Name "Country code has valid format but is not assigned" -Description @(
    "Supplies QQ, a two-letter code in an ISO 3166-1 user-assigned range rather than an officially assigned country code."
    "Expects HTTP 400 with a CountryCode validation error."
    "Distinguishes semantic country-code validation from the existing two-uppercase-letter format check."
) -RequestBody $UnassignedCountryBody -ExpectedStatus 400 -ExpectedErrorKey "CountryCode"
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


function New-BoundaryValue {
    param(
        [Parameter(Mandatory)][string]$Prefix,
        [Parameter(Mandatory)][int]$Length,
        [Parameter(Mandatory)][char]$FillCharacter
    )

    if ($Prefix.Length -gt $Length) {
        throw "Prefix length exceeds requested boundary length."
    }

    return $Prefix + ([string]$FillCharacter * ($Length - $Prefix.Length))
}

function New-BoundaryRequestBody {
    param(
        [Parameter(Mandatory)][string]$Field,
        [Parameter(Mandatory)][string]$Value,
        [Parameter(Mandatory)][string]$Suffix
    )

    $body = @{
        name = "Boundary Test $RunId $Suffix"
        buildingPlateNumber = "$Prefix-$Suffix"
        timezone = "Europe/Helsinki"
        address = @{
            countryCode = "FI"
            postalCode = "00100"
            city = "Helsinki"
            streetAddress = "$StreetPrefix $Suffix"
        }
    }

    switch ($Field) {
        "Name" { $body.name = $Value }
        "BuildingPlateNumber" { $body.buildingPlateNumber = $Value }
        "PostalCode" { $body.address.postalCode = $Value }
        "City" { $body.address.city = $Value }
        "StreetAddress" {
            $body.address.streetAddress = $Value
            if ($Value.Length -gt 255) {
                $body.address.region = "$StreetPrefix $Suffix"
            }
        }
        "Region" { $body.address.region = $Value }
        "AddressLine2" { $body.address.addressLine2 = $Value }
        default { throw "Unsupported boundary field: $Field" }
    }

    return $body
}

# Exact maximum and maximum + 1 pairs. Timezone is excluded because a valid
# IANA identifier of exactly 100 characters is not available as a clean
# length-only test value; its identifier and length rules need separate tests.
$BoundaryTests = @(
    @{
        TestId = "BLD-VAL-007"; Name = "Building name at maximum length (150)"
        Field = "Name"; Value = (New-BoundaryValue "Name$RunId" 150 'N')
        Suffix = "08"; ExpectedStatus = 201; ErrorKey = $null
        Description = @("Submits a building name containing exactly 150 characters.", "Expects HTTP 201 and a persisted building with the full boundary value.", "Verifies the inclusive upper limit for the required Name property.")
    },
    @{
        TestId = "BLD-VAL-008"; Name = "Building name exceeds maximum length (151)"
        Field = "Name"; Value = (New-BoundaryValue "Name$RunId" 151 'N')
        Suffix = "09"; ExpectedStatus = 400; ErrorKey = "Name"
        Description = @("Submits a building name containing 151 characters, one above the limit.", "Expects HTTP 400 with a Name validation error.", "Verifies overlength required input is rejected before database writes.")
    },
    @{
        TestId = "BLD-VAL-009"; Name = "Building plate number at maximum length (50)"
        Field = "BuildingPlateNumber"; Value = (New-BoundaryValue "$Prefix-09-" 50 'P')
        Suffix = "10"; ExpectedStatus = 201; ErrorKey = $null
        Description = @("Submits a building plate number containing exactly 50 characters.", "Expects HTTP 201 and a persisted building with the full boundary value.", "Verifies the inclusive upper limit for BuildingPlateNumber.")
    },
    @{
        TestId = "BLD-VAL-010"; Name = "Building plate number exceeds maximum length (51)"
        Field = "BuildingPlateNumber"; Value = (New-BoundaryValue "$Prefix-10-" 51 'P')
        Suffix = "11"; ExpectedStatus = 400; ErrorKey = "BuildingPlateNumber"
        Description = @("Submits a building plate number containing 51 characters, one above the limit.", "Expects HTTP 400 with a BuildingPlateNumber validation error.", "Verifies overlength plate numbers are rejected before database writes.")
    },
    @{
        TestId = "BLD-VAL-011"; Name = "Postal code at maximum length (20)"
        Field = "PostalCode"; Value = (New-BoundaryValue "7$RunId" 20 '7')
        Suffix = "12"; ExpectedStatus = 201; ErrorKey = $null
        Description = @("Submits an optional postal code containing exactly 20 characters.", "Expects HTTP 201 and a persisted address with the full boundary value.", "Verifies the inclusive upper limit for PostalCode.")
    },
    @{
        TestId = "BLD-VAL-012"; Name = "Postal code exceeds maximum length (21)"
        Field = "PostalCode"; Value = (New-BoundaryValue "7$RunId" 21 '7')
        Suffix = "13"; ExpectedStatus = 400; ErrorKey = "PostalCode"
        Description = @("Submits an optional postal code containing 21 characters, one above the limit.", "Expects HTTP 400 with a PostalCode validation error.", "Verifies an overlength optional value is rejected before database writes.")
    },
    @{
        TestId = "BLD-VAL-013"; Name = "City at maximum length (120)"
        Field = "City"; Value = (New-BoundaryValue "City$RunId" 120 'C')
        Suffix = "14"; ExpectedStatus = 201; ErrorKey = $null
        Description = @("Submits a city containing exactly 120 characters.", "Expects HTTP 201 and a persisted address with the full boundary value.", "Verifies the inclusive upper limit for the required City property.")
    },
    @{
        TestId = "BLD-VAL-014"; Name = "City exceeds maximum length (121)"
        Field = "City"; Value = (New-BoundaryValue "City$RunId" 121 'C')
        Suffix = "15"; ExpectedStatus = 400; ErrorKey = "City"
        Description = @("Submits a city containing 121 characters, one above the limit.", "Expects HTTP 400 with a City validation error.", "Verifies overlength required address input is rejected before database writes.")
    },
    @{
        TestId = "BLD-VAL-015"; Name = "Street address at maximum length (255)"
        Field = "StreetAddress"; Value = (New-BoundaryValue "Street $RunId " 255 'S')
        Suffix = "16"; ExpectedStatus = 201; ErrorKey = $null
        Description = @("Submits a street address containing exactly 255 characters.", "Expects HTTP 201 and a persisted address with the full boundary value.", "Verifies the inclusive upper limit for StreetAddress.")
    },
    @{
        TestId = "BLD-VAL-016"; Name = "Street address exceeds maximum length (256)"
        Field = "StreetAddress"; Value = (New-BoundaryValue "Street $RunId " 256 'S')
        Suffix = "17"; ExpectedStatus = 400; ErrorKey = "StreetAddress"
        Description = @("Submits a street address containing 256 characters, one above the limit.", "Expects HTTP 400 with a StreetAddress validation error.", "Verifies overlength required address input is rejected before database writes.")
    },
    @{
        TestId = "BLD-VAL-017"; Name = "Region at maximum length (120)"
        Field = "Region"; Value = (New-BoundaryValue "Region$RunId" 120 'R')
        Suffix = "18"; ExpectedStatus = 201; ErrorKey = $null
        Description = @("Submits an optional region containing exactly 120 characters.", "Expects HTTP 201 and a persisted address with the full boundary value.", "Verifies the inclusive upper limit for Region.")
    },
    @{
        TestId = "BLD-VAL-018"; Name = "Region exceeds maximum length (121)"
        Field = "Region"; Value = (New-BoundaryValue "Region$RunId" 121 'R')
        Suffix = "19"; ExpectedStatus = 400; ErrorKey = "Region"
        Description = @("Submits an optional region containing 121 characters, one above the limit.", "Expects HTTP 400 with a Region validation error.", "Verifies an overlength optional address value is rejected.")
    },
    @{
        TestId = "BLD-VAL-019"; Name = "Address line 2 at maximum length (255)"
        Field = "AddressLine2"; Value = (New-BoundaryValue "AddressLine2 $RunId " 255 'A')
        Suffix = "20"; ExpectedStatus = 201; ErrorKey = $null
        Description = @("Submits an optional address line 2 containing exactly 255 characters.", "Expects HTTP 201 and a persisted address with the full boundary value.", "Verifies the inclusive upper limit for AddressLine2.")
    },
    @{
        TestId = "BLD-VAL-020"; Name = "Address line 2 exceeds maximum length (256)"
        Field = "AddressLine2"; Value = (New-BoundaryValue "AddressLine2 $RunId " 256 'A')
        Suffix = "21"; ExpectedStatus = 400; ErrorKey = "AddressLine2"
        Description = @("Submits an optional address line 2 containing 256 characters, one above the limit.", "Expects HTTP 400 with an AddressLine2 validation error.", "Verifies an overlength optional address value is rejected.")
    }
)

foreach ($boundaryTest in $BoundaryTests) {
    $boundaryBody = New-BoundaryRequestBody -Field $boundaryTest.Field -Value $boundaryTest.Value -Suffix $boundaryTest.Suffix
    Invoke-BuildingApiTest -TestId $boundaryTest.TestId -Name $boundaryTest.Name -Description $boundaryTest.Description -RequestBody $boundaryBody -ExpectedStatus $boundaryTest.ExpectedStatus -ExpectedErrorKey $boundaryTest.ErrorKey
}

$SqlTemplatePath = Join-Path $PSScriptRoot "..\ApiValidationTests\Verify-BuildingValidationTests.sql"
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
Add-ReportLine "Expected database result: the positive control and seven exact-maximum boundary cases each have 1 building and 1 address;"
Add-ReportLine "the duplicate request adds no extra building or address, and all fourteen invalid requests have 0 buildings and 0 addresses."
Add-ReportLine ""
Add-ReportLine "HTTP test status and database integrity are separate checks."
Add-ReportLine "A complete PASS requires both this report and the SQL verification to match expectations."

$Report | Out-File -FilePath $ReportPath -Encoding UTF8

Write-Host ""
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "RUNNER: runner-building-api-user
BLUESKY BUILDING VALIDATION TEST SUMMARY" -ForegroundColor Cyan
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
