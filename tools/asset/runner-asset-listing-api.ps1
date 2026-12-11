[CmdletBinding()]
param(
    [string]$BaseUrl = "http://localhost:8080",
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BuildingId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ActingUserId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$NonAdminUserId,
    [string]$OtherBuildingAdminUserId,
    [string]$EmptyBuildingId,
    [string]$EmptyBuildingAdminUserId,
    [ValidateRange(-1, 2147483647)][int]$ExpectedAssetCount = -1,
    [Parameter(Mandatory)][ValidateSet("DEVELOPMENT")][string]$ConfirmDevelopmentTarget,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runnerId = "runner-asset-listing-api"
$startedAt = Get-Date
$runId = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $OutputDirectory "$runnerId-$runId.log"
$results = [System.Collections.Generic.List[object]]::new()
$executionStarted = $false
$finalStatus = "BLOCKED"
$baseUri = $null

function ConvertTo-RequiredGuid {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Value
    )

    $parsed = [Guid]::Empty
    if (-not [Guid]::TryParse($Value, [ref]$parsed) -or $parsed -eq [Guid]::Empty) {
        throw "$Name must be a valid, non-empty GUID."
    }

    return $parsed
}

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

function Invoke-AssetGet {
    param(
        [Parameter(Mandatory)][Guid]$RequestBuildingId,
        [string]$RequestActingUserId,
        [ValidateSet("Valid", "Missing", "Malformed")][string]$HeaderMode = "Valid"
    )

    $uri = "{0}/api/v1/buildings/{1}/assets" -f $BaseUrl, $RequestBuildingId
    $client = $null
    $request = $null
    $response = $null
    $statusCode = 0
    $responseBody = ""
    $transportError = $null

    try {
        $client = [System.Net.Http.HttpClient]::new()
        $client.Timeout = [TimeSpan]::FromSeconds(30)
        $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $uri)
        [void]$request.Headers.Accept.ParseAdd("application/json")

        switch ($HeaderMode) {
            "Valid" {
                if ([string]::IsNullOrWhiteSpace($RequestActingUserId)) {
                    throw "A valid acting-user ID is required for this request."
                }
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

    $result = [pscustomobject]@{
        TestId = $TestId
        Description = $Description
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $ActualStatus
        Passed = $Passed
        Detail = $Detail
    }

    [void]$script:results.Add($result)
    $statusText = if ($Passed) { "PASS" } else { "FAIL" }
    $message = "$TestId  $statusText  $Description (expected HTTP $ExpectedStatus, received HTTP $ActualStatus)"
    if (-not [string]::IsNullOrWhiteSpace($Detail)) { $message += " — $Detail" }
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
    if (-not [System.Uri]::TryCreate($BaseUrl, [System.UriKind]::Absolute, [ref]$baseUri) -or $baseUri.Scheme -notin @("http", "https")) {
        Stop-Blocked "BaseUrl must be an absolute HTTP or HTTPS URL."
    }

    $BaseUrl = $BaseUrl.TrimEnd("/")
    if ($ExpectedAssetCount -eq 0) { Stop-Blocked "ExpectedAssetCount must be -1 (unspecified) or a positive integer; the primary listing fixture must contain at least one asset." }
    $parsedBuildingId = ConvertTo-RequiredGuid -Name "BuildingId" -Value $BuildingId
    $parsedActingUserId = ConvertTo-RequiredGuid -Name "ActingUserId" -Value $ActingUserId
    $parsedNonAdminUserId = ConvertTo-RequiredGuid -Name "NonAdminUserId" -Value $NonAdminUserId
    if ($parsedActingUserId -eq $parsedNonAdminUserId) { Stop-Blocked "NonAdminUserId must differ from ActingUserId." }

    $parsedOtherBuildingAdminUserId = $null
    if (-not [string]::IsNullOrWhiteSpace($OtherBuildingAdminUserId)) {
        $parsedOtherBuildingAdminUserId = ConvertTo-RequiredGuid -Name "OtherBuildingAdminUserId" -Value $OtherBuildingAdminUserId
        if ($parsedOtherBuildingAdminUserId -eq $parsedActingUserId) { Stop-Blocked "OtherBuildingAdminUserId must differ from ActingUserId." }
    }

    $hasEmptyBuildingId = -not [string]::IsNullOrWhiteSpace($EmptyBuildingId)
    $hasEmptyBuildingAdminId = -not [string]::IsNullOrWhiteSpace($EmptyBuildingAdminUserId)
    if ($hasEmptyBuildingId -ne $hasEmptyBuildingAdminId) { Stop-Blocked "Provide both EmptyBuildingId and EmptyBuildingAdminUserId, or neither." }

    $parsedEmptyBuildingId = $null
    $parsedEmptyBuildingAdminUserId = $null
    if ($hasEmptyBuildingId) {
        $parsedEmptyBuildingId = ConvertTo-RequiredGuid -Name "EmptyBuildingId" -Value $EmptyBuildingId
        $parsedEmptyBuildingAdminUserId = ConvertTo-RequiredGuid -Name "EmptyBuildingAdminUserId" -Value $EmptyBuildingAdminUserId
        if ($parsedEmptyBuildingId -eq $parsedBuildingId) { Stop-Blocked "EmptyBuildingId must differ from BuildingId." }
    }

    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    New-Item -ItemType File -Path $logPath -Force | Out-Null

    Write-RunLog "Runner: $runnerId"
    Write-RunLog "Started: $($startedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-RunLog "Base URL: $BaseUrl"
    Write-RunLog "Target building: $parsedBuildingId"
    Write-RunLog "Acting administrator: $parsedActingUserId"
    Write-RunLog "Non-administrator test user: $parsedNonAdminUserId"
    Write-RunLog "Expected asset count: $(if ($ExpectedAssetCount -ge 0) { $ExpectedAssetCount } else { 'not specified' })"
    Write-RunLog "Development target explicitly confirmed: $ConfirmDevelopmentTarget"
    Write-RunLog "Evidence log: $logPath"
    Write-RunLog "Mode: GET-only; no database records are created, updated, or deleted."

    $healthUri = "$BaseUrl/health/live"
    try {
        Invoke-RestMethod -Uri $healthUri -Method Get -TimeoutSec 15 -ErrorAction Stop | Out-Null
    }
    catch {
        Stop-Blocked "API health check failed at '$healthUri': $($_.Exception.GetBaseException().Message)"
    }

    Write-RunLog "API liveness endpoint responded successfully: $healthUri"
    $executionStarted = $true

    # Successful listing, response contract, building isolation, and ordering.
    $listResponse = Invoke-AssetGet -RequestBuildingId $parsedBuildingId -RequestActingUserId ([string]$parsedActingUserId) -HeaderMode "Valid"
    $listPassed = $listResponse.StatusCode -eq 200
    $listDetail = "GET $($listResponse.Uri)"

    if ($null -ne $listResponse.TransportError) {
        $listPassed = $false
        $listDetail = $listResponse.TransportError
    }
    elseif ($listResponse.StatusCode -ne 200) {
        $listPassed = $false
        if ($listResponse.StatusCode -eq 404) {
            $listDetail += "; confirm ASPNETCORE_ENVIRONMENT=Development and that BuildingId exists"
        }
        elseif ($listResponse.StatusCode -eq 401 -or $listResponse.StatusCode -eq 403) {
            $listDetail += "; verify ActingUserId has an active administrator assignment for this building"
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
        elseif ($listPassed -and $assets.Count -eq 0) {
            $listPassed = $false
            $listDetail = "Expected at least one asset; use a building that contains assets."
        }
        elseif ($listPassed) {
            $requiredProperties = @("id", "buildingId", "assetCode", "name", "assetType", "category", "description", "status", "createdAt", "updatedAt")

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

                if (-not [Guid]::TryParse([string]$asset["buildingId"], [ref]$assetBuildingId) -or $assetBuildingId -ne $parsedBuildingId) {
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

                if ($index -gt 0) {
                    $previous = $assets[$index - 1]
                    $codeComparison = [StringComparer]::Ordinal.Compare([string]$previous["assetCode"], [string]$asset["assetCode"])
                    if ($codeComparison -gt 0) {
                        $listPassed = $false
                        $listDetail = "Assets are not ordered by assetCode."
                        break
                    }

                    if ($codeComparison -eq 0) {
                        $idComparison = [StringComparer]::Ordinal.Compare([string]$previous["id"], [string]$asset["id"])
                        if ($idComparison -gt 0) {
                            $listPassed = $false
                            $listDetail = "Assets with equal assetCode values are not ordered by id."
                            break
                        }
                    }
                }
            }

            if ($listPassed -and $ExpectedAssetCount -ge 0 -and $assets.Count -ne $ExpectedAssetCount) {
                $listPassed = $false
                $listDetail = "Expected $ExpectedAssetCount assets, received $($assets.Count)."
            }
            elseif ($listPassed) {
                $listDetail = "Received $($assets.Count) assets; response shape, building scope, required fields, timestamps, and ordering are valid."
            }
        }
    }

    Add-TestResult -TestId "AST-API-LIST-001" -Description "Active building administrator lists assets for the requested building" -ExpectedStatus 200 -ActualStatus $listResponse.StatusCode -Passed $listPassed -Detail $listDetail

    Invoke-StatusScenario -TestId "AST-API-AUTH-001" -Description "Reject GET request with missing acting-user header" -RequestBuildingId $parsedBuildingId -ExpectedStatus 401 -HeaderMode "Missing"
    Invoke-StatusScenario -TestId "AST-API-AUTH-002" -Description "Reject GET request with malformed acting-user header" -RequestBuildingId $parsedBuildingId -ExpectedStatus 401 -HeaderMode "Malformed"
    Invoke-StatusScenario -TestId "AST-API-LIST-002" -Description "Reject user without an active administrator assignment for this building" -RequestBuildingId $parsedBuildingId -RequestActingUserId ([string]$parsedNonAdminUserId) -ExpectedStatus 403

    if ($null -ne $parsedOtherBuildingAdminUserId) {
        Invoke-StatusScenario -TestId "AST-API-LIST-003" -Description "Reject administrator assigned to another building" -RequestBuildingId $parsedBuildingId -RequestActingUserId ([string]$parsedOtherBuildingAdminUserId) -ExpectedStatus 403
    }
    else {
        Write-RunLog -Level "WARN" -Message "AST-API-LIST-003 not run: supply -OtherBuildingAdminUserId for cross-building administrator isolation."
    }

    $nonexistentBuildingId = [Guid]::NewGuid()
    Invoke-StatusScenario -TestId "AST-API-LIST-004" -Description "Return not found when listing assets for a nonexistent building" -RequestBuildingId $nonexistentBuildingId -RequestActingUserId ([string]$parsedActingUserId) -ExpectedStatus 404

    if ($null -ne $parsedEmptyBuildingId) {
        $emptyResponse = Invoke-AssetGet -RequestBuildingId $parsedEmptyBuildingId -RequestActingUserId ([string]$parsedEmptyBuildingAdminUserId) -HeaderMode "Valid"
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
    else {
        Write-RunLog -Level "WARN" -Message "AST-API-LIST-005 not run: supply both -EmptyBuildingId and -EmptyBuildingAdminUserId."
    }

    $failedCount = @($results | Where-Object { -not $_.Passed }).Count
    $passedCount = $results.Count - $failedCount

    if ($results.Count -eq 0) {
        $finalStatus = "INVALID"
    }
    elseif ($failedCount -gt 0) {
        $finalStatus = "FAIL"
    }
    else {
        $finalStatus = "PASS"
    }

    Write-RunLog "Executed scenarios: $($results.Count)"
    Write-RunLog "Passed: $passedCount"
    Write-RunLog "Failed: $failedCount"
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
    if (Test-Path -LiteralPath $logPath) {
        $completedAt = Get-Date
        $duration = $completedAt - $startedAt
        Write-RunLog "Completed: $($completedAt.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
        Write-RunLog ("Duration: {0:hh\:mm\:ss}" -f $duration)
        Write-RunLog "Final status: $finalStatus"
        Write-RunLog "Evidence log: $logPath"

        Write-Host ""
        Write-Host "ASSET LISTING API TEST SUMMARY" -ForegroundColor Cyan
        $statusColor = if ($finalStatus -eq "PASS") { "Green" } elseif ($finalStatus -eq "FAIL" -or $finalStatus -eq "INVALID") { "Red" } else { "Yellow" }
        Write-Host "Runner: $runnerId"
        Write-Host "Status: $finalStatus" -ForegroundColor $statusColor
        Write-Host "Scenarios executed: $($results.Count)"
        Write-Host "Scenarios passed: $(@($results | Where-Object { $_.Passed }).Count)"
        Write-Host "Scenarios failed: $(@($results | Where-Object { -not $_.Passed }).Count)"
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
