[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')][string]$ContainerName = "bluesky_backend"
)

$ErrorActionPreference = "Stop"
$expectedTestIds = @(
    "DB-TXN-001", "DB-FK-001", "DB-UNI-001", "DB-ADDR-001",
    "DB-CON-001", "DB-CHK-001", "DB-DEL-001"
)

$ssh = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
if (-not $ssh) { $ssh = Get-Command "ssh" -ErrorAction SilentlyContinue }
if (-not $ssh) {
    throw "OpenSSH client was not found. Install/enable the Windows OpenSSH Client feature."
}

$target = "$SshUser@$SshHost"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logDirectory = Join-Path ([System.IO.Path]::GetTempPath()) "BlueSky-TestResults"
$logPath = Join-Path $logDirectory "database-integrity-$timestamp.log"
New-Item -ItemType Directory -Force -Path $logDirectory | Out-Null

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
    [pscustomobject]@{ Id = "DB-TXN-001"; Description = "Address insert is rolled back when the subsequent building write fails" }
    [pscustomobject]@{ Id = "DB-FK-001"; Description = "Reject a building that references a nonexistent physical address" }
    [pscustomobject]@{ Id = "DB-UNI-001"; Description = "Reject duplicate building plate numbers at the same address" }
    [pscustomobject]@{ Id = "DB-ADDR-001"; Description = "Resolve case and whitespace variants to one normalized address" }
    [pscustomobject]@{ Id = "DB-CON-001"; Description = "Resolve eight concurrent equivalent address requests to one row" }
    [pscustomobject]@{ Id = "DB-CHK-001"; Description = "Reject a physical address with an invalid country-code format" }
    [pscustomobject]@{ Id = "DB-DEL-001"; Description = "Prevent deletion of a physical address referenced by a building" }
)

Write-Host "BlueSky database-integrity remote test runner" -ForegroundColor Cyan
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

$remoteTestCommand = "docker exec '$ContainerName' bash -lc 'cd /workspace/tools/DatabaseIntegrityCheck && dotnet run'"
Write-Host ""
Write-Host "Executing database-integrity harness remotely..." -ForegroundColor Cyan
$testOutput = @(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $remoteTestCommand 2>&1)
$remoteExitCode = $LASTEXITCODE
$testOutput | Tee-Object -FilePath $logPath
"SSH target: $target" | Out-File -FilePath $logPath -Append
"Container: $ContainerName" | Out-File -FilePath $logPath -Append
"Database: $databaseName" | Out-File -FilePath $logPath -Append
"Remote exit code: $remoteExitCode" | Out-File -FilePath $logPath -Append

if ($remoteExitCode -ne 0) {
    throw "Remote test harness failed with exit code $remoteExitCode. Review: $logPath"
}

$parsedResults = @{}
foreach ($line in $testOutput) {
    $match = [regex]::Match([string]$line, '^(DB-[A-Z]+-\d{3})\s+(PASS|FAIL)\s+')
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
    throw "The seven-test suite did not produce seven valid PASS results. Log: $logPath"
}

Write-Host ""
Write-Host "REMOTE DATABASE INTEGRITY RESULT: 7/7 PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
