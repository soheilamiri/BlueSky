[CmdletBinding()]
param(
    [string]$BaseUrl = "http://127.0.0.1:8080",
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BuildingId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConfirmBuildingId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ActingUserId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$NonAdminUserId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$IssuerId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConfirmIssuerId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ApartmentId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConfirmApartmentId,
    [Parameter(Mandatory)][string]$ValidFrom,
    [Parameter(Mandatory)][string]$ValidTo,
    [Parameter(Mandatory)][string]$RenewalValidTo,
    [Parameter(Mandatory)][ValidateSet("DEVELOPMENT")][string]$ConfirmDevelopmentTarget,
    [Parameter(Mandatory)][ValidateSet("YES")][string]$ConfirmPersistentWrite,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function ConvertTo-NonEmptyGuid {
    param([Parameter(Mandatory)][string]$Name,[Parameter(Mandatory)][string]$Value)
    $parsed = [Guid]::Empty
    if (-not [Guid]::TryParse($Value,[ref]$parsed) -or $parsed -eq [Guid]::Empty) {
        throw "$Name must be a non-empty GUID."
    }
    return $parsed
}

$parsedBuildingId = ConvertTo-NonEmptyGuid "BuildingId" $BuildingId
$parsedActingUserId = ConvertTo-NonEmptyGuid "ActingUserId" $ActingUserId
$parsedNonAdminUserId = ConvertTo-NonEmptyGuid "NonAdminUserId" $NonAdminUserId
$parsedIssuerId = ConvertTo-NonEmptyGuid "IssuerId" $IssuerId
$parsedApartmentId = ConvertTo-NonEmptyGuid "ApartmentId" $ApartmentId

if ($ConfirmBuildingId -cne [string]$parsedBuildingId) { throw "ConfirmBuildingId must exactly match BuildingId." }
if ($ConfirmIssuerId -cne [string]$parsedIssuerId) { throw "ConfirmIssuerId must exactly match IssuerId." }
if ($ConfirmApartmentId -cne [string]$parsedApartmentId) { throw "ConfirmApartmentId must exactly match ApartmentId." }
if ($parsedActingUserId -eq $parsedNonAdminUserId) { throw "NonAdminUserId must differ from ActingUserId." }

$culture = [System.Globalization.CultureInfo]::InvariantCulture
$validFromDate = [DateOnly]::MinValue
$validToDate = [DateOnly]::MinValue
$renewalDate = [DateOnly]::MinValue
$dateFormat = "yyyy-MM-dd"
if (-not [DateOnly]::TryParseExact($ValidFrom,$dateFormat,$culture,[System.Globalization.DateTimeStyles]::None,[ref]$validFromDate)) {
    throw "ValidFrom must use yyyy-MM-dd."
}
if (-not [DateOnly]::TryParseExact($ValidTo,$dateFormat,$culture,[System.Globalization.DateTimeStyles]::None,[ref]$validToDate)) {
    throw "ValidTo must use yyyy-MM-dd."
}
if (-not [DateOnly]::TryParseExact($RenewalValidTo,$dateFormat,$culture,[System.Globalization.DateTimeStyles]::None,[ref]$renewalDate)) {
    throw "RenewalValidTo must use yyyy-MM-dd."
}
if ($validToDate -lt $validFromDate) { throw "ValidTo must be on or after ValidFrom." }
if ($validToDate -lt [DateOnly]::FromDateTime((Get-Date).Date)) { throw "ValidTo must not be earlier than the runner host local date. Use future/current validity dates so revocation can be exercised."; }
if ($renewalDate -le $validToDate) { throw "RenewalValidTo must be later than ValidTo." }

$baseUri = $null
if (-not [System.Uri]::TryCreate($BaseUrl,[System.UriKind]::Absolute,[ref]$baseUri) -or $baseUri.Scheme -notin @("http","https")) {
    throw "BaseUrl must be an absolute HTTP or HTTPS URL."
}
$loopbackAddress = $null
if ($baseUri.Host -ne "localhost" -and
    (-not [System.Net.IPAddress]::TryParse($baseUri.Host,[ref]$loopbackAddress) -or
     -not [System.Net.IPAddress]::IsLoopback($loopbackAddress))) {
    throw "BaseUrl must target localhost or a loopback address. Use an SSH tunnel to a Development API."
}

if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

$runId = (Get-Date -Format "yyyyMMddHHmmss") + (Get-Random -Minimum 1000 -Maximum 9999)
$contractCode = "CTAPI$runId"
$reason = "Contract API test cleanup and audit verification $runId"
$base = $BaseUrl.TrimEnd("/")
$contractsCollection = "$base/api/v1/buildings/$parsedBuildingId/contracts"
$nonAdmin = $parsedNonAdminUserId
$reportPath = Join-Path $OutputDirectory "runner-contract-api-user-$runId.log"
$report = New-Object System.Collections.Generic.List[string]
$results = New-Object System.Collections.Generic.List[object]
$client = [System.Net.Http.HttpClient]::new()
$client.Timeout = [TimeSpan]::FromSeconds(30)
$createdContractId = [Guid]::Empty
$revoked = $false
$cleanupSucceeded = $true
$finalStatus = "BLOCKED"

function Write-Report {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Message)
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')] $Message"
    $report.Add($line)
    Write-Host $line
}

function Invoke-ContractRequest {
    param(
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$RequestUrl,
        [AllowNull()][object]$Body,
        [ValidateSet("Admin","NonAdmin","Missing","Malformed")][string]$ActorMode = "Admin"
    )

    $request = $null
    $response = $null
    try {
        $request = [System.Net.Http.HttpRequestMessage]::new(
            [System.Net.Http.HttpMethod]::new($Method),
            $RequestUrl
        )
        if ($null -ne $Body) {
            $json = $Body | ConvertTo-Json -Depth 10 -Compress
            $request.Content = [System.Net.Http.StringContent]::new(
                $json,[System.Text.Encoding]::UTF8,"application/json"
            )
        }

        switch ($ActorMode) {
            "Admin" { $request.Headers.Add("X-Development-Acting-User-Id",[string]$parsedActingUserId) }
            "NonAdmin" { $request.Headers.Add("X-Development-Acting-User-Id",[string]$nonAdmin) }
            "Malformed" { $request.Headers.Add("X-Development-Acting-User-Id","not-a-guid") }
        }

        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        $location = $null
        if ($null -ne $response.Headers.Location) {
            $location = $response.Headers.Location.OriginalString
        }
        return [pscustomobject]@{
            StatusCode = [int]$response.StatusCode
            Body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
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

function Add-ContractCase {
    param(
        [Parameter(Mandatory)][string]$TestId,
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$RequestUrl,
        [AllowNull()][object]$Body,
        [Parameter(Mandatory)][int]$ExpectedStatus,
        [ValidateSet("Admin","NonAdmin","Missing","Malformed")][string]$ActorMode = "Admin",
        [string]$ExpectedError,
        [switch]$ValidateContract,
        [switch]$ValidateHistory,
        [switch]$ValidateEmptyHistory,
        [switch]$ValidateRenewal,
        [switch]$ValidateRevocation,
        [switch]$ValidateLocation
    )

    $response = Invoke-ContractRequest -Method $Method -RequestUrl $RequestUrl -Body $Body -ActorMode $ActorMode
    $passed = $response.StatusCode -eq $ExpectedStatus
    $detail = ""

    if ($passed -and $null -ne $ExpectedError) {
        try {
            $errorBody = $response.Body | ConvertFrom-Json
            if ([string]$errorBody.error -cne $ExpectedError) {
                $passed = $false
                $detail = "Expected error '$ExpectedError'; received '$($errorBody.error)'."
            }
        }
        catch {
            $passed = $false
            $detail = "Error response was not valid JSON."
        }
    }

    if ($passed -and $ValidateLocation) {
        $expectedPath = "/api/v1/buildings/$parsedBuildingId/contracts/$createdContractId"
        $actualPath = $response.Location
        if ($response.Location -match "^https?://") { $actualPath = ([System.Uri]$response.Location).AbsolutePath }
        if ([string]$actualPath -cne $expectedPath) {
            $passed = $false
            $detail = "201 Location did not match '$expectedPath'. Actual: '$($response.Location)'."
        }
    }

    if ($passed -and $ValidateContract) {
        try {
            $contract = $response.Body | ConvertFrom-Json
            $actualId = if ($null -ne $contract.id) { [string]$contract.id } elseif ($null -ne $contract.contract.id) { [string]$contract.contract.id } else { "" }
            if ($actualId -cne [string]$createdContractId -or [string]$contract.contractId -cne $contractCode) {
                $passed = $false
                $detail = "Contract ID or external ContractId did not match the created contract."
            }
        }
        catch {
            $passed = $false
            $detail = "Contract response could not be parsed: $($_.Exception.Message)"
        }
    }

    if ($passed -and $ValidateEmptyHistory) {
        try {
            $history = $response.Body | ConvertFrom-Json
            if ([string]$history.contract.id -cne [string]$createdContractId -or @($history.renewals).Count -ne 0) {
                $passed = $false
                $detail = "Initial history should contain the created contract and no renewal rows."
            }
        }
        catch {
            $passed = $false
            $detail = "Initial history response could not be parsed."
        }
    }

    if ($passed -and $ValidateHistory) {
        try {
            $history = $response.Body | ConvertFrom-Json
            if ([string]$history.contract.id -cne [string]$createdContractId -or
                @($history.renewals).Count -ne 1 -or
                [string]$history.renewals[0].newValidTo -cne $RenewalValidTo) {
                $passed = $false
                $detail = "History did not contain exactly the expected renewal event."
            }
        }
        catch {
            $passed = $false
            $detail = "Contract history response could not be parsed."
        }
    }

    if ($passed -and $ValidateRenewal) {
        try {
            $renewal = $response.Body | ConvertFrom-Json
            if ([string]$renewal.contractId -cne [string]$createdContractId -or
                [string]$renewal.previousValidTo -cne $ValidTo -or
                [string]$renewal.newValidTo -cne $RenewalValidTo -or
                [string]$renewal.contract.validTo -cne $RenewalValidTo) {
                $passed = $false
                $detail = "Renewal event dates or updated contract expiry did not match."
            }
        }
        catch {
            $passed = $false
            $detail = "Renewal response could not be parsed."
        }
    }

    if ($passed -and $ValidateRevocation) {
        try {
            $contract = $response.Body | ConvertFrom-Json
            if ([string]$contract.status -cne "Revoked" -or
                [string]$contract.revokedByUserId -cne [string]$parsedActingUserId -or
                [string]$contract.revocationReason -cne $reason -or
                $null -eq $contract.revokedAt) {
                $passed = $false
                $detail = "Revocation status or audit metadata did not match the request."
            }
        }
        catch {
            $passed = $false
            $detail = "Revocation response could not be parsed."
        }
    }

    if ($null -ne $response.TransportError) { $detail = $response.TransportError }

    $results.Add([pscustomobject]@{
        TestId = $TestId
        Description = $Description
        ExpectedStatus = $ExpectedStatus
        ActualStatus = $response.StatusCode
        Passed = $passed
        Detail = $detail
        Location = $response.Location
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
    Write-Report "RUNNER: runner-contract-api-user"
    Write-Report "Run ID: $runId"
    Write-Report "Base URL: $base"
    Write-Report "Building ID: $parsedBuildingId"
    Write-Report "Issuer ID: $parsedIssuerId"
    Write-Report "Apartment ID: $parsedApartmentId"
    Write-Report "Admin identity: $parsedActingUserId"
    Write-Report "External ContractId: $contractCode"
    Write-Report "Contract dates: $ValidFrom through $ValidTo; renewal to $RenewalValidTo"
    Write-Report "Write confirmation: DEVELOPMENT / YES"
    Write-Report "Successful run creates, renews and revokes one persistent contract. The record and renewal history are intentionally retained."

    # Development-only diagnostics prove the runner is not pointed at production.
    $diagnostic = Invoke-ContractRequest -Method "GET" -RequestUrl "$base/diagnostics/ef-model" -Body $null -ActorMode "Missing"
    if ($diagnostic.StatusCode -ne 200) {
        throw "Development diagnostics unavailable (HTTP $($diagnostic.StatusCode)); refusing write-capable contract API tests."
    }
    $health = Invoke-ContractRequest -Method "GET" -RequestUrl "$base/health/db" -Body $null -ActorMode "Missing"
    if ($health.StatusCode -ne 200) {
        throw "Development database health check failed (HTTP $($health.StatusCode)); refusing contract API tests."
    }
    Write-Report "Development diagnostics and database health checks passed."

    $createBody = @{
        issuerId = [string]$parsedIssuerId
        contractId = $contractCode
        apartmentId = [string]$parsedApartmentId
        holderUserId = $null
        validFrom = $ValidFrom
        validTo = $ValidTo
    }

    $null = Add-ContractCase -TestId "CON-API-002" -Description "Reject contract creation without Development acting-user header" -Method "POST" -RequestUrl $contractsCollection -Body $createBody -ExpectedStatus 401 -ActorMode "Missing"
    $null = Add-ContractCase -TestId "CON-API-DEV-001" -Description "Reject malformed Development acting-user header" -Method "POST" -RequestUrl $contractsCollection -Body $createBody -ExpectedStatus 401 -ActorMode "Malformed"
    $null = Add-ContractCase -TestId "CON-API-003" -Description "Reject contract creation by a user without active Building Administrator assignment" -Method "POST" -RequestUrl $contractsCollection -Body $createBody -ExpectedStatus 403 -ActorMode "NonAdmin"

    $invalidIdBody = $createBody.Clone()
    $invalidIdBody.contractId = "$contractCode-INVALID"
    $invalidId = Add-ContractCase -TestId "CON-API-007" -Description "Reject ContractId containing unsupported punctuation" -Method "POST" -RequestUrl $contractsCollection -Body $invalidIdBody -ExpectedStatus 400 -ActorMode "Admin"
    try {
        $invalidError = ($invalidId.Body | ConvertFrom-Json).error
        if ([string]$invalidError -cne "invalid_contract_id") {
            $last = $results[$results.Count - 1]
            $last.Passed = $false
            $last.Detail = "Expected invalid_contract_id; received '$invalidError'."
        }
    }
    catch {}

    $invalidPeriodBody = $createBody.Clone()
    $invalidPeriodBody.validFrom = $ValidTo
    $invalidPeriodBody.validTo = $ValidFrom
    $invalidPeriod = Add-ContractCase -TestId "CON-API-DEV-002" -Description "Reject ValidTo earlier than ValidFrom" -Method "POST" -RequestUrl $contractsCollection -Body $invalidPeriodBody -ExpectedStatus 400 -ActorMode "Admin"
    try {
        $periodError = ($invalidPeriod.Body | ConvertFrom-Json).error
        if ([string]$periodError -cne "invalid_validity_period") {
            $last = $results[$results.Count - 1]
            $last.Passed = $false
            $last.Detail = "Expected invalid_validity_period; received '$periodError'."
        }
    }
    catch {}

    $missingApartmentBody = $createBody.Clone()
    $missingApartmentBody.apartmentId = [string][Guid]::NewGuid()
    $missingApartment = Add-ContractCase -TestId "CON-API-004" -Description "Reject an apartment that does not belong to the requested building" -Method "POST" -RequestUrl $contractsCollection -Body $missingApartmentBody -ExpectedStatus 404 -ActorMode "Admin" -ExpectedError "apartment_not_in_building"

    $missingIssuerBody = $createBody.Clone()
    $missingIssuerBody.issuerId = [string][Guid]::NewGuid()
    $missingIssuer = Add-ContractCase -TestId "CON-API-005" -Description "Reject a contract issuer that does not exist" -Method "POST" -RequestUrl $contractsCollection -Body $missingIssuerBody -ExpectedStatus 404 -ActorMode "Admin" -ExpectedError "issuer_not_found"

    $create = Add-ContractCase -TestId "CON-API-001" -Description "Active Building Administrator creates a contract and receives a versioned Location header" -Method "POST" -RequestUrl $contractsCollection -Body $createBody -ExpectedStatus 201 -ActorMode "Admin" -ValidateLocation
    if ($create.StatusCode -ne 201) { throw "Contract creation did not return 201; stopping dependent tests." }

    $created = $create.Body | ConvertFrom-Json
    $createdContractId = ConvertTo-NonEmptyGuid "Created contract ID" ([string]$created.id)
    if ([string]$created.contractId -cne $contractCode) { throw "Created ContractId did not match the generated value." }

    $contractUrl = "$contractsCollection/$createdContractId"
    $null = Add-ContractCase -TestId "CON-API-006" -Description "Reject duplicate ContractId in the same building" -Method "POST" -RequestUrl $contractsCollection -Body $createBody -ExpectedStatus 409 -ActorMode "Admin" -ExpectedError "duplicate_contract_id"
    $null = Add-ContractCase -TestId "CON-API-008" -Description "Retrieve the created contract within its building" -Method "GET" -RequestUrl $contractUrl -Body $null -ExpectedStatus 200 -ActorMode "Admin" -ValidateContract

    $missingContractUrl = "$contractsCollection/$([Guid]::NewGuid())"
    $null = Add-ContractCase -TestId "CON-API-009" -Description "Return not found for a contract ID that does not exist in this building" -Method "GET" -RequestUrl $missingContractUrl -Body $null -ExpectedStatus 404 -ActorMode "Admin" -ExpectedError "contract_not_found"

    $null = Add-ContractCase -TestId "CON-API-DEV-003" -Description "Retrieve initial contract history with no renewal events" -Method "GET" -RequestUrl "$contractUrl/history" -Body $null -ExpectedStatus 200 -ActorMode "Admin" -ValidateEmptyHistory

    $invalidRenewal = Add-ContractCase -TestId "CON-API-012" -Description "Reject renewal date that is not later than the current expiry" -Method "POST" -RequestUrl "$contractUrl/renewals" -Body @{ newValidTo = $ValidTo } -ExpectedStatus 400 -ActorMode "Admin" -ExpectedError "invalid_renewal_date"

    $renewal = Add-ContractCase -TestId "CON-API-011" -Description "Renew the contract and return the immutable renewal event" -Method "POST" -RequestUrl "$contractUrl/renewals" -Body @{ newValidTo = $RenewalValidTo } -ExpectedStatus 200 -ActorMode "Admin" -ValidateRenewal
    if ($renewal.StatusCode -ne 200) { throw "Valid contract renewal failed; stopping dependent history and revocation tests." }

    $null = Add-ContractCase -TestId "CON-API-010" -Description "Contract history contains the single renewal event in date order" -Method "GET" -RequestUrl "$contractUrl/history" -Body $null -ExpectedStatus 200 -ActorMode "Admin" -ValidateHistory

    $null = Add-ContractCase -TestId "CON-API-017" -Description "Reject blank contract revocation reason" -Method "POST" -RequestUrl "$contractUrl/revocation" -Body @{ reason = " " } -ExpectedStatus 400 -ActorMode "Admin" -ExpectedError "invalid_revocation_reason"

    $revocation = Add-ContractCase -TestId "CON-API-016" -Description "Revoke the renewed contract and preserve audit metadata" -Method "POST" -RequestUrl "$contractUrl/revocation" -Body @{ reason = $reason } -ExpectedStatus 200 -ActorMode "Admin" -ValidateRevocation
    if ($revocation.StatusCode -eq 200) { $revoked = $true }

    $null = Add-ContractCase -TestId "CON-API-018" -Description "Reject revocation by a user without active Building Administrator assignment" -Method "POST" -RequestUrl "$contractUrl/revocation" -Body @{ reason = "unauthorized revoke attempt" } -ExpectedStatus 403 -ActorMode "NonAdmin" -ExpectedError "forbidden"

    $null = Add-ContractCase -TestId "CON-API-020" -Description "Reject a second revocation without rewriting original audit data" -Method "POST" -RequestUrl "$contractUrl/revocation" -Body @{ reason = "attempted overwrite" } -ExpectedStatus 409 -ActorMode "Admin" -ExpectedError "contract_revoked"
    $null = Add-ContractCase -TestId "CON-API-014" -Description "Reject renewal after terminal contract revocation" -Method "POST" -RequestUrl "$contractUrl/renewals" -Body @{ newValidTo = $RenewalValidTo } -ExpectedStatus 409 -ActorMode "Admin" -ExpectedError "contract_revoked"

    $finalHistory = Add-ContractCase -TestId "CON-API-DEV-004" -Description "Final history retains renewal and revocation audit details" -Method "GET" -RequestUrl "$contractUrl/history" -Body $null -ExpectedStatus 200 -ActorMode "Admin"
    if ($finalHistory.StatusCode -eq 200) {
        $history = $finalHistory.Body | ConvertFrom-Json
        $passedAudit = [string]$history.contract.status -ceq "Revoked" -and
                       @($history.renewals).Count -eq 1 -and
                       [string]$history.revocationReason -ceq $reason
        if (-not $passedAudit) {
            $last = $results[$results.Count - 1]
            $last.Passed = $false
            $last.Detail = "Final history did not retain the renewal and revocation audit records."
        }
    }
}
catch {
    Write-Report "RUNNER ERROR: $($_.Exception.GetBaseException().Message)"
}
finally {
    if ($createdContractId -ne [Guid]::Empty -and -not $revoked) {
        try {
            $cleanupResponse = Invoke-ContractRequest -Method "POST" -RequestUrl "$contractsCollection/$createdContractId/revocation" -Body @{ reason = $reason } -ActorMode "Admin"
            if ($cleanupResponse.StatusCode -eq 200) {
                $revoked = $true
                Write-Report "CLEANUP: test contract was revoked and retained."
            }
            elseif ($cleanupResponse.StatusCode -eq 409) {
                $revoked = $true
                Write-Report "CLEANUP: contract was already terminal (409); verify its audit history."
            }
            else {
                $cleanupSucceeded = $false
                Write-Report "CRITICAL CLEANUP FAILURE: contract $createdContractId remains unconfirmed as revoked (HTTP $($cleanupResponse.StatusCode))."
            }
        }
        catch {
            $cleanupSucceeded = $false
            Write-Report "CRITICAL CLEANUP FAILURE: $($_.Exception.GetBaseException().Message). Contract: $createdContractId"
        }
    }

    $client.Dispose()
    Write-Report "Cleanup verified as terminal: $revoked"
    Write-Report "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    $report | Out-File -LiteralPath $reportPath -Encoding utf8
}

$passed = @($results | Where-Object { $_.Passed }).Count
$failed = $results.Count - $passed
$complete = $results.Count -eq 21
$allPassed = $complete -and $failed -eq 0 -and $cleanupSucceeded -and $revoked
$finalStatus = if ($allPassed) { "PASS" } elseif ($results.Count -eq 0) { "BLOCKED" } else { "FAIL" }

Write-Host ""
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "CONTRACT API TEST SUMMARY" -ForegroundColor Cyan
Write-Host "Status: $finalStatus"
Write-Host "HTTP Results: $passed PASSED / $failed FAILED / $($results.Count) EXECUTED"
Write-Host "Created contract terminally revoked: $revoked"
Write-Host "Report: $reportPath"
Write-Host "==================================================" -ForegroundColor Cyan

if ($finalStatus -eq "PASS") { exit 0 }
if ($finalStatus -eq "BLOCKED") { exit 2 }
exit 1
