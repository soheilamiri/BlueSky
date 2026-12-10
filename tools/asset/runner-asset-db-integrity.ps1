[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')][string]$ContainerName = "bluesky_backend",
    [string]$HarnessProject = "tools/AssetDatabaseIntegrityCheck/AssetDatabaseIntegrityCheck.csproj"
)

$ErrorActionPreference = "Stop"
$expectedTestIds = @(
    "AST-DB-FK-001",
    "AST-DB-CHK-001",
    "AST-DB-CHK-002",
    "AST-DB-CHK-003",
    "AST-DB-CHK-004",
    "AST-DB-CHK-005",
    "AST-DB-CHK-006",
    "AST-DB-DEL-001"
)

$ssh = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
if (-not $ssh) { $ssh = Get-Command "ssh" -ErrorAction SilentlyContinue }
if (-not $ssh) { throw "OpenSSH client was not found. Install/enable the Windows OpenSSH Client feature." }

$target = "$SshUser@$SshHost"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $PSScriptRoot "runner-asset-db-integrity-$timestamp.log"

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

Write-Host "runner-asset-db-integrity" -ForegroundColor Cyan
Write-Host "SSH target: $target"
Write-Host "Remote Docker container: $ContainerName"
Write-Host "Harness: $HarnessProject"
Write-Host "Expected database-integrity tests: $($expectedTestIds.Count)"
Write-Host "Windows result log: $logPath"

$dockerVersion = Invoke-RemoteCommand -Command "docker version --format '{{.Server.Version}}'" -Description "Docker Engine availability"
$dockerVersionText = ($dockerVersion -join " ").Trim()
if ([string]::IsNullOrWhiteSpace($dockerVersionText)) { throw "Docker Engine returned an empty server version." }
Write-Host "Remote Docker Engine version: $dockerVersionText"

$containerState = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$ContainerName'" -Description "Backend container state"
if (($containerState -join "").Trim() -ne "true") {
    throw "Remote container '$ContainerName' is not running. Start the BlueSky backend container first."
}

$databaseNameResult = Invoke-RemoteCommand -Command "docker exec '$ContainerName' printenv DB_NAME" -Description "Read target database name"
$databaseName = ($databaseNameResult -join "").Trim()
if ([string]::IsNullOrWhiteSpace($databaseName)) { throw "DB_NAME is missing in the backend container. Refusing to run." }

$envCheck = 'docker exec ' + $ContainerName + ' sh -lc ''for v in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do test -n "$(printenv "$v")" || exit 20; done'''
$null = Invoke-RemoteCommand -Command $envCheck -Description "Required database environment variables"

$projectCheck = "docker exec '$ContainerName' test -f '/workspace/$HarnessProject'"
$null = Invoke-RemoteCommand -Command $projectCheck -Description "Asset database-integrity harness availability"

Write-Host ""
Write-Host "Target database: $databaseName" -ForegroundColor Yellow
$confirmation = Read-Host "Type the exact database name to confirm this is your DEVELOPMENT database"
if ($confirmation -cne $databaseName) {
    throw "Database name confirmation did not match. No tests were executed."
}

$remoteTestCommand = "docker exec '$ContainerName' bash -lc 'cd /workspace && dotnet run --project $HarnessProject'"
Write-Host ""
Write-Host "Executing asset database-integrity harness remotely..." -ForegroundColor Cyan
$testOutput = @(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $remoteTestCommand 2>&1)
$remoteExitCode = $LASTEXITCODE
$testOutput | Tee-Object -FilePath $logPath
"SSH target: $target" | Out-File -FilePath $logPath -Append
"Container: $ContainerName" | Out-File -FilePath $logPath -Append
"Database: $databaseName" | Out-File -FilePath $logPath -Append
"Harness: $HarnessProject" | Out-File -FilePath $logPath -Append
"Remote exit code: $remoteExitCode" | Out-File -FilePath $logPath -Append

if ($remoteExitCode -ne 0) {
    throw "Remote asset database-integrity harness failed with exit code $remoteExitCode. Review: $logPath"
}

$parsedResults = @{}
foreach ($line in $testOutput) {
    $match = [regex]::Match([string]$line, '^(AST-DB-[A-Z]+-\d{3})\s+(PASS|FAIL)\s+')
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
    if ($missing.Count -gt 0) { Write-Host "Missing IDs: $($missing -join ', ')" -ForegroundColor Red }
    if ($unexpected.Count -gt 0) { Write-Host "Unexpected IDs: $($unexpected -join ', ')" -ForegroundColor Red }
    if ($failed.Count -gt 0) { Write-Host "Failed IDs: $($failed -join ', ')" -ForegroundColor Red }
    throw "Asset database-integrity suite did not produce eight valid PASS results. Log: $logPath"
}

Write-Host ""
Write-Host "ASSET DATABASE INTEGRITY RESULT: 8/8 PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
