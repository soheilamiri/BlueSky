[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')][string]$ContainerName = "bluesky_backend"
)

$ErrorActionPreference = "Stop"
$expectedTestIds = @(
    "CON-ID-001", "CON-ID-002", "CON-CHK-001", "CON-CHK-002",
    "CON-BLD-001", "CON-OVL-001", "CON-HLD-001", "CON-REN-001",
    "CON-REN-002", "CON-GRD-001"
)

$ssh = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
if (-not $ssh) { $ssh = Get-Command "ssh" -ErrorAction SilentlyContinue }
if (-not $ssh) {
    throw "OpenSSH client was not found. Install/enable the Windows OpenSSH Client feature."
}

$target = "$SshUser@$SshHost"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $PSScriptRoot "contract-integrity-$timestamp.log"

function Invoke-RemoteCommand {
    param(
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string]$Description
    )

    Write-Host "Remote check: $Description" -ForegroundColor Cyan
    $result = @(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $Command 2>&1)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        $result | ForEach-Object { Write-Host $_ }
        throw "Remote command failed ($exitCode): $Description"
    }
    return ,$result
}

$catalogue = @(
    [pscustomobject]@{ Id = "CON-ID-001"; Description = "Reject case-normalized duplicate Contract IDs within one building" }
    [pscustomobject]@{ Id = "CON-ID-002"; Description = "Allow the same Contract ID in different buildings" }
    [pscustomobject]@{ Id = "CON-CHK-001"; Description = "Reject invalid Contract ID characters" }
    [pscustomobject]@{ Id = "CON-CHK-002"; Description = "Reject expiry dates earlier than start dates" }
    [pscustomobject]@{ Id = "CON-BLD-001"; Description = "Reject apartments belonging to another building" }
    [pscustomobject]@{ Id = "CON-OVL-001"; Description = "Reject overlapping contract periods for one apartment" }
    [pscustomobject]@{ Id = "CON-HLD-001"; Description = "Reject duplicate holders within one building" }
    [pscustomobject]@{ Id = "CON-REN-001"; Description = "Reject non-increasing renewal expiry dates" }
    [pscustomobject]@{ Id = "CON-REN-002"; Description = "Enforce immutable renewal history" }
    [pscustomobject]@{ Id = "CON-GRD-001"; Description = "Prevent cross-building movement of contracted structures" }
)

Write-Host "BlueSky contract-integrity remote test runner" -ForegroundColor Cyan
Write-Host "SSH target: $target"
Write-Host "Remote Docker container: $ContainerName"
$catalogue | Format-Table -AutoSize | Out-Host
Write-Host "Windows result log: $logPath"
Write-Host ""

$dockerVersion = Invoke-RemoteCommand -Command "docker version --format '{{.Server.Version}}'" -Description "Docker Engine availability"
$dockerVersionText = ($dockerVersion -join " ").Trim()
if ([string]::IsNullOrWhiteSpace($dockerVersionText)) {
    throw "Docker Engine returned an empty server version."
}
Write-Host "Remote Docker Engine version: $dockerVersionText"

$containerState = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$ContainerName'" -Description "Backend container state"
if (($containerState -join "").Trim() -ne "true") {
    throw "Remote container '$ContainerName' is not running. Start the BlueSky backend container first."
}

$databaseNameResult = Invoke-RemoteCommand -Command "docker exec '$ContainerName' printenv DB_NAME" -Description "Read target database name"
$databaseName = ($databaseNameResult -join "").Trim()
if ([string]::IsNullOrWhiteSpace($databaseName)) {
    throw "DB_NAME is missing in the backend container. Refusing to run."
}

$envCheck = 'docker exec ' + $ContainerName + ' sh -lc ''for v in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do test -n "$(printenv "$v")" || exit 20; done'''
$null = Invoke-RemoteCommand -Command $envCheck -Description "Required database environment variables"

Write-Host ""
Write-Host "Target database: $databaseName" -ForegroundColor Yellow
$confirmation = Read-Host "Type the exact database name to confirm this is your DEVELOPMENT database"
if ($confirmation -cne $databaseName) {
    throw "Database name confirmation did not match. No tests were executed."
}

$remoteTestCommand = "docker exec '$ContainerName' bash -lc 'cd /workspace/tools/ContractIntegrityCheck && dotnet run'"
Write-Host ""
Write-Host "Executing contract-integrity harness remotely..." -ForegroundColor Cyan
$testOutput = @(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $remoteTestCommand 2>&1)
$remoteExitCode = $LASTEXITCODE
$testOutput | Tee-Object -FilePath $logPath
"SSH target: $target" | Out-File -FilePath $logPath -Append
"Container: $ContainerName" | Out-File -FilePath $logPath -Append
"Database: $databaseName" | Out-File -FilePath $logPath -Append
"Remote exit code: $remoteExitCode" | Out-File -FilePath $logPath -Append

if ($remoteExitCode -ne 0) {
    throw "Remote contract test harness failed with exit code $remoteExitCode. Review: $logPath"
}

$parsedResults = @{}
foreach ($line in $testOutput) {
    $match = [regex]::Match([string]$line, '^(CON-[A-Z]+-\d{3})\s+(PASS|FAIL)\s+')
    if ($match.Success) {
        $id = $match.Groups[1].Value
        if ($parsedResults.ContainsKey($id)) {
            throw "Duplicate result line for $id. Treating the run as invalid. Log: $logPath"
        }
        $parsedResults[$id] = $match.Groups[2].Value
    }
}

$missing = @($expectedTestIds | Where-Object { -not $parsedResults.ContainsKey($_) })
$unexpected = @($parsedResults.Keys | Where-Object { $_ -notin $expectedTestIds })
$failed = @($expectedTestIds | Where-Object { $parsedResults.ContainsKey($_) -and $parsedResults[$_] -ne "PASS" })

if ($missing.Count -gt 0 -or $unexpected.Count -gt 0 -or $failed.Count -gt 0) {
    Write-Host "Result validation failed." -ForegroundColor Red
    if ($missing.Count -gt 0) { Write-Host "Missing IDs: $($missing -join ', ')" }
    if ($unexpected.Count -gt 0) { Write-Host "Unexpected IDs: $($unexpected -join ', ')" }
    if ($failed.Count -gt 0) { Write-Host "Failed IDs: $($failed -join ', ')" }
    throw "The ten-test contract suite did not produce ten valid PASS results. Log: $logPath"
}

Write-Host ""
Write-Host "REMOTE CONTRACT DATABASE INTEGRITY RESULT: 10/10 PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
