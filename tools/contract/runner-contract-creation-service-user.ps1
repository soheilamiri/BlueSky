[CmdletBinding()]
param(
    [string]$SshHost = "172.27.98.92",
    [string]$SshUser = "sysadmin",
    [ValidateRange(1, 65535)][int]$SshPort = 22,
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')][string]$ContainerName = "bluesky_backend"
)

$ErrorActionPreference = "Stop"
$expectedTestIds = @(
    "CRT-SVC-001", "CRT-SVC-002", "CRT-SVC-003", "CRT-SVC-004",
    "CRT-SVC-005", "CRT-SVC-006", "CRT-SVC-007", "CRT-SVC-008",
    "CRT-SVC-009", "CRT-SVC-010", "CRT-SVC-011", "CRT-SVC-012", "CRT-SVC-013"
)

$ssh = Get-Command "ssh.exe" -ErrorAction SilentlyContinue
if (-not $ssh) { $ssh = Get-Command "ssh" -ErrorAction SilentlyContinue }
if (-not $ssh) { throw "OpenSSH client was not found. Install/enable the Windows OpenSSH Client feature." }

$target = "$SshUser@$SshHost"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $PSScriptRoot "runner-contract-creation-service-user-$timestamp.log"

function Invoke-RemoteCommand {
    param([Parameter(Mandatory)][string]$Command, [Parameter(Mandatory)][string]$Description)
    Write-Host "Remote check: $Description" -ForegroundColor Cyan
    $result = @(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $Command 2>&1)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        $result | ForEach-Object { Write-Host $_ }
        throw "Remote command failed ($exitCode): $Description"
    }
    return ,$result
}

Write-Host "runner-contract-creation-service-user" -ForegroundColor Cyan
Write-Host "SSH target: $target"
Write-Host "Remote Docker container: $ContainerName"

$dockerVersion = Invoke-RemoteCommand -Command "docker version --format '{{.Server.Version}}'" -Description "Docker Engine availability"
if ([string]::IsNullOrWhiteSpace(($dockerVersion -join "").Trim())) { throw "Docker Engine returned an empty server version." }

$containerState = Invoke-RemoteCommand -Command "docker inspect --format '{{.State.Running}}' '$ContainerName'" -Description "Backend container state"
if (($containerState -join "").Trim() -ne "true") { throw "Remote container '$ContainerName' is not running." }

$databaseNameResult = Invoke-RemoteCommand -Command "docker exec '$ContainerName' printenv DB_NAME" -Description "Read target database name"
$databaseName = ($databaseNameResult -join "").Trim()
if ([string]::IsNullOrWhiteSpace($databaseName)) { throw "DB_NAME is missing in the backend container. Refusing to run." }

$envCheck = 'docker exec ' + $ContainerName + ' sh -lc ''for v in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do test -n "$(printenv "$v")" || exit 20; done'''
$null = Invoke-RemoteCommand -Command $envCheck -Description "Required database environment variables"

Write-Host ""
Write-Host "Target database: $databaseName" -ForegroundColor Yellow
$confirmation = Read-Host "Type the exact database name to confirm this is your DEVELOPMENT database"
if ($confirmation -cne $databaseName) { throw "Database name confirmation did not match. No tests were executed." }

$remoteTestCommand = "docker exec '$ContainerName' bash -lc 'cd /workspace && dotnet run --project tools/ContractCreationServiceCheck/ContractCreationServiceCheck.csproj'"
Write-Host ""
Write-Host "Executing contract-creation service integration tests..." -ForegroundColor Cyan
$testOutput = @(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $remoteTestCommand 2>&1)
$remoteExitCode = $LASTEXITCODE
$testOutput | Tee-Object -FilePath $logPath
"SSH target: $target" | Out-File -FilePath $logPath -Append
"Container: $ContainerName" | Out-File -FilePath $logPath -Append
"Database: $databaseName" | Out-File -FilePath $logPath -Append
"Remote exit code: $remoteExitCode" | Out-File -FilePath $logPath -Append

if ($remoteExitCode -ne 0) { throw "Creation service test harness failed with exit code $remoteExitCode. Review: $logPath" }

$parsedResults = @{}
foreach ($line in $testOutput) {
    $match = [regex]::Match([string]$line, '^(CRT-SVC-\d{3})\s+(PASS|FAIL)\s+')
    if ($match.Success) {
        $id = $match.Groups[1].Value
        if ($parsedResults.ContainsKey($id)) { throw "Duplicate result line for $id. Treating the run as invalid. Log: $logPath" }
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
    throw "The thirteen-test creation suite did not produce thirteen valid PASS results. Log: $logPath"
}

Write-Host ""
Write-Host "CONTRACT CREATION SERVICE INTEGRATION RESULT: 13/13 PASS" -ForegroundColor Green
Write-Host "Windows log: $logPath"
