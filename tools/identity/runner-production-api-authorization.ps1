[CmdletBinding()]
param(
    [string]$BaseUrl = "http://127.0.0.1:8080",
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BuildingId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ContractId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$NonAdminUserId,
    [Parameter(Mandatory)][ValidateSet("NON_DEVELOPMENT")][string]$ConfirmNonDevelopmentTarget,
    [string]$OutputDirectory = (Join-Path $PSScriptRoot "results")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$parsedBuildingId = [Guid]::Empty
$parsedContractId = [Guid]::Empty
$parsedNonAdminUserId = [Guid]::Empty
if (-not [Guid]::TryParse($BuildingId,[ref]$parsedBuildingId) -or $parsedBuildingId -eq [Guid]::Empty) {
    throw "BuildingId must be a non-empty GUID."
}
if (-not [Guid]::TryParse($ContractId,[ref]$parsedContractId) -or $parsedContractId -eq [Guid]::Empty) {
    throw "ContractId must be a non-empty GUID."
}
if (-not [Guid]::TryParse($NonAdminUserId,[ref]$parsedNonAdminUserId) -or $parsedNonAdminUserId -eq [Guid]::Empty) {
    throw "NonAdminUserId must be a non-empty GUID."
}

$baseUri = $null
if (-not [System.Uri]::TryCreate($BaseUrl,[System.UriKind]::Absolute,[ref]$baseUri) -or $baseUri.Scheme -notin @("http","https")) {
    throw "BaseUrl must be an absolute HTTP or HTTPS URL."
}
$loopbackAddress = $null
if ($baseUri.Host -ne "localhost" -and
    (-not [System.Net.IPAddress]::TryParse($baseUri.Host,[ref]$loopbackAddress) -or
     -not [System.Net.IPAddress]::IsLoopback($loopbackAddress))) {
    throw "BaseUrl must target localhost or a loopback address. Use an SSH tunnel to the non-Development API."
}

if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

function ConvertFrom-SecureToken {
    param([Parameter(Mandatory)][System.Security.SecureString]$SecureValue)
    $pointer = [IntPtr]::Zero
    try {
        $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureValue)
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    }
    finally {
        if ($pointer -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
        }
    }
}

function New-TamperedJwt {
    param([Parameter(Mandatory)][string]$Token)
    $segments = $Token.Split(".")
    if ($segments.Length -ne 3 -or [string]::IsNullOrWhiteSpace($segments[2])) {
        throw "The supplied administrator token is not a compact three-segment JWT."
    }
    $signature = $segments[2].ToCharArray()
    $signature[0] = if ($signature[0] -eq "A") { "B" } else { "A" }
    $segments[2] = -join $signature
    return $segments -join "."
}

$runId = Get-Date -Format "yyyyMMdd-HHmmss"
$reportPath = Join-Path $OutputDirectory "runner-production-api-authorization-$runId.log"
$endpoint = "$($BaseUrl.TrimEnd('/'))/api/v1/buildings/$parsedBuildingId/contracts/$parsedContractId"
$client = [System.Net.Http.HttpClient]::new()
$client.Timeout = [TimeSpan]::FromSeconds(30)
$results = New-Object System.Collections.Generic.List[object]
$report = New-Object System.Collections.Generic.List[string]
$adminToken = $null
$nonAdminToken = $null
$adminSecure = $null
$nonAdminSecure = $null
$tamperedToken = $null
$finalStatus = "BLOCKED"

function Write-Report {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Message)
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')] $Message"
    $report.Add($line)
    Write-Host $line
}

function Invoke-SecurityRequest {
    param(
        [Parameter(Mandatory)][string]$Token,
        [switch]$SendBearer,
        [switch]$SendDevelopmentHeader
    )

    $request = $null
    $response = $null
    try {
        $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get,$endpoint)
        if ($SendBearer -and -not [string]::IsNullOrWhiteSpace($Token)) {
            $request.Headers.Authorization =
                [System.Net.Http.Headers.AuthenticationHeaderValue]::new("Bearer",$Token)
        }
        if ($SendDevelopmentHeader) {
            $request.Headers.Add("X-Development-Acting-User-Id",[string]$parsedNonAdminUserId)
        }

        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        return [pscustomobject]@{
            StatusCode = [int]$response.StatusCode
            Body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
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

function Add-SecurityCase {
    param(
        [Parameter(Mandatory)][string]$TestId,
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][string]$Token,
        [switch]$SendBearer,
        [switch]$SendDevelopmentHeader,
        [Parameter(Mandatory)][int]$ExpectedStatus,
        [string]$ExpectedError
    )

    $response = Invoke-SecurityRequest -Token $Token -SendBearer:$SendBearer -SendDevelopmentHeader:$SendDevelopmentHeader
    $passed = $response.StatusCode -eq $ExpectedStatus
    $detail = ""

    if ($passed -and $null -ne $ExpectedError) {
        try {
            $body = $response.Body | ConvertFrom-Json
            if ([string]$body.error -cne $ExpectedError) {
                $passed = $false
                $detail = "Expected error '$ExpectedError'; received '$($body.error)'."
            }
        }
        catch {
            $passed = $false
            $detail = "Expected error response was not valid JSON."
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
    })

    Write-Report "============================================================"
    Write-Report "TEST ID: $TestId"
    Write-Report "TEST: $Description"
    Write-Report "Expected HTTP status: $ExpectedStatus"
    Write-Report "Actual HTTP status: $($response.StatusCode)"
    Write-Report "Result: $(if ($passed) { 'PASS' } else { 'FAIL' })"
    if (-not [string]::IsNullOrWhiteSpace($detail)) { Write-Report "Detail: $detail" }
}

try {
    Write-Report "RUNNER: runner-production-api-authorization"
    Write-Report "Run ID: $runId"
    Write-Report "Base URL: $($BaseUrl.TrimEnd('/'))"
    Write-Report "Target contract: $parsedContractId in building $parsedBuildingId"
    Write-Report "Non-admin local user ID: $parsedNonAdminUserId"
    Write-Report "Access tokens are entered as SecureString and are never written to the report."

    # A Development API exposes this diagnostic route; a production/non-Development API must not.
    $diagnosticRequest = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get,"$($BaseUrl.TrimEnd('/'))/diagnostics/ef-model")
    $diagnosticResponse = $null
    try {
        $diagnosticResponse = $client.SendAsync($diagnosticRequest).GetAwaiter().GetResult()
        if ([int]$diagnosticResponse.StatusCode -eq 200) {
            throw "Development diagnostic endpoint is exposed. Refusing to run production authorization tests against a Development API."
        }
        if ([int]$diagnosticResponse.StatusCode -ne 404) {
            throw "Could not verify a non-Development API target (diagnostic endpoint returned HTTP $([int]$diagnosticResponse.StatusCode))."
        }
    }
    finally {
        if ($null -ne $diagnosticResponse) { $diagnosticResponse.Dispose() }
        $diagnosticRequest.Dispose()
    }

    $healthRequest = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get,"$($BaseUrl.TrimEnd('/'))/health/live")
    $healthResponse = $null
    try {
        $healthResponse = $client.SendAsync($healthRequest).GetAwaiter().GetResult()
        if ([int]$healthResponse.StatusCode -ne 200) {
            throw "Liveness endpoint returned HTTP $([int]$healthResponse.StatusCode)."
        }
    }
    finally {
        if ($null -ne $healthResponse) { $healthResponse.Dispose() }
        $healthRequest.Dispose()
    }
    Write-Report "Non-Development diagnostic and liveness checks passed."

    $adminSecure = Read-Host "Paste the access token for an active linked Building Administrator" -AsSecureString
    $nonAdminSecure = Read-Host "Paste the access token for a linked active local user without Building Administrator rights in this building" -AsSecureString
    $adminToken = ConvertFrom-SecureToken $adminSecure
    $nonAdminToken = ConvertFrom-SecureToken $nonAdminSecure
    $tamperedToken = New-TamperedJwt $adminToken

    $null = Add-SecurityCase -TestId "BLD-SEC-API-001" -Description "Request without bearer token is rejected" -Token "" -ExpectedStatus 401
    $null = Add-SecurityCase -TestId "BLD-SEC-API-002" -Description "Invalid bearer token signature is rejected" -Token $tamperedToken -SendBearer -ExpectedStatus 401
    $null = Add-SecurityCase -TestId "BLD-SEC-API-003" -Description "Development acting-user header alone cannot authenticate a non-Development request" -Token "" -SendDevelopmentHeader -ExpectedStatus 401
    $null = Add-SecurityCase -TestId "BLD-SEC-API-004" -Description "Valid Entra administrator token resolves to an active local user with building access" -Token $adminToken -SendBearer -ExpectedStatus 200

    $null = Add-SecurityCase -TestId "BLD-SEC-API-005" -Description "Spoofed Development actor header cannot override the authenticated administrator identity" -Token $adminToken -SendBearer -SendDevelopmentHeader -ExpectedStatus 200

    $null = Add-SecurityCase -TestId "BLD-SEC-API-006" -Description "Valid linked local user without Building Administrator rights is forbidden by the service" -Token $nonAdminToken -SendBearer -ExpectedStatus 403 -ExpectedError "forbidden"
}
catch {
    Write-Report "RUNNER ERROR: $($_.Exception.GetBaseException().Message)"
}
finally {
    $client.Dispose()
    $adminToken = $null
    $nonAdminToken = $null
    $tamperedToken = $null
    if ($null -ne $adminSecure) { $adminSecure.Dispose() }
    if ($null -ne $nonAdminSecure) { $nonAdminSecure.Dispose() }
    if (Test-Path -LiteralPath $reportPath) {
        Write-Report "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
        $report | Out-File -LiteralPath $reportPath -Encoding utf8
    }
    else {
        $report | Out-File -LiteralPath $reportPath -Encoding utf8
    }
}

$passed = @($results | Where-Object { $_.Passed }).Count
$failed = $results.Count - $passed
$complete = $results.Count -eq 6
$finalStatus = if ($complete -and $failed -eq 0) { "PASS" } elseif ($results.Count -eq 0) { "BLOCKED" } else { "FAIL" }

Write-Host ""
Write-Host "PRODUCTION API AUTHORIZATION TEST SUMMARY" -ForegroundColor Cyan
Write-Host "Status: $finalStatus"
Write-Host "Results: $passed PASS / $failed FAIL / $($results.Count) EXECUTED"
Write-Host "Report: $reportPath"
Write-Host "==================================================" -ForegroundColor Cyan

if ($finalStatus -eq "PASS") { exit 0 }
if ($finalStatus -eq "BLOCKED") { exit 2 }
exit 1
