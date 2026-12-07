[CmdletBinding()]
param(
    [string]$ContainerName = "bluesky_backend"
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logDirectory = Join-Path $env:TEMP "BlueSky-TestResults"
$logPath = Join-Path $logDirectory "database-integrity-$timestamp.log"

New-Item -ItemType Directory -Force -Path $logDirectory | Out-Null

$catalogue = @(
    [pscustomobject]@{ Id = "DB-TXN-001"; Description = "Address insert is rolled back when the subsequent building write fails" }
    [pscustomobject]@{ Id = "DB-FK-001"; Description = "Reject a building that references a nonexistent physical address" }
    [pscustomobject]@{ Id = "DB-UNI-001"; Description = "Reject duplicate building plate numbers at the same address" }
    [pscustomobject]@{ Id = "DB-ADDR-001"; Description = "Resolve case and whitespace variants to one normalized address" }
    [pscustomobject]@{ Id = "DB-CON-001"; Description = "Resolve eight concurrent equivalent address requests to one row" }
    [pscustomobject]@{ Id = "DB-CHK-001"; Description = "Reject a physical address with an invalid country-code format" }
    [pscustomobject]@{ Id = "DB-DEL-001"; Description = "Prevent deletion of a physical address referenced by a building" }
)

Write-Host "BlueSky database-integrity test catalogue" -ForegroundColor Cyan
$catalogue | Format-Table -AutoSize | Out-Host
Write-Host "Target container: $ContainerName"
Write-Host "Database: existing development database (unique test data; transactional rollback)"
Write-Host "Result log: $logPath"
Write-Host ""

docker inspect $ContainerName *> $null
if ($LASTEXITCODE -ne 0) {
    throw "Docker container '$ContainerName' was not found. Start the BlueSky backend container first."
}

$containerState = docker inspect --format '{{.State.Running}}' $ContainerName
if ($LASTEXITCODE -ne 0 -or $containerState -ne "true") {
    throw "Docker container '$ContainerName' is not running."
}

$databaseName = docker exec $ContainerName printenv DB_NAME
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($databaseName)) {
    throw "Could not read DB_NAME from container. Refusing to run."
}
$confirmation = Read-Host "Type database name [$databaseName] to confirm this is your intended DEVELOPMENT database"
if ($confirmation -cne $databaseName) {
    throw "Database name confirmation did not match. No tests were executed."
}

$command = "cd /workspace/tools/DatabaseIntegrityCheck && dotnet run"
$output = & docker exec $ContainerName bash -lc $command 2>&1
$dockerExitCode = $LASTEXITCODE

$output | Tee-Object -FilePath $logPath
Write-Host ""
Write-Host "Runner exit code: $dockerExitCode"
Write-Host "Full output saved to: $logPath"

if ($dockerExitCode -ne 0) {
    throw "Database-integrity suite failed or could not complete. Review the output and log."
}

Write-Host "Database-integrity suite completed successfully." -ForegroundColor Green
