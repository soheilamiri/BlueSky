[CmdletBinding()]
param(
    [string]$SshHost="172.27.98.92",
    [string]$SshUser="sysadmin",
    [ValidateRange(1,65535)][int]$SshPort=22,
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')][string]$ContainerName="bluesky_backend"
)
$ErrorActionPreference="Stop"
$expected=@("HIST-SVC-001","HIST-SVC-002","HIST-SVC-003","HIST-SVC-004")
$ssh=Get-Command "ssh.exe" -ErrorAction SilentlyContinue
if(-not $ssh){$ssh=Get-Command "ssh" -ErrorAction SilentlyContinue}
if(-not $ssh){throw "OpenSSH client was not found."}
$target="$SshUser@$SshHost"
$log=Join-Path $PSScriptRoot ("runner-runner-contract-history-service-user-user-"+(Get-Date -Format "yyyyMMdd-HHmmss")+".log")
function Remote([string]$Command,[string]$Description){
    Write-Host "Remote check: $Description" -ForegroundColor Cyan
    $output=@(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $Command 2>&1)
    if($LASTEXITCODE -ne 0){$output|ForEach-Object{Write-Host $_};throw "Remote check failed: $Description"}
    return ,$output
}
Write-Host "runner-contract-history-service-user" -ForegroundColor Cyan
$null=Remote "docker version --format '{{.Server.Version}}'" "Docker Engine availability"
$state=Remote "docker inspect --format '{{.State.Running}}' '$ContainerName'" "Backend container state"
if(($state -join "").Trim() -ne "true"){throw "Backend container is not running."}
$db = ((Remote "docker exec '$ContainerName' printenv DB_NAME" "Read target database name") -join "").Trim()
if(-not $db){throw "DB_NAME is missing."}
$null=Remote ('docker exec '+$ContainerName+' sh -lc ''for v in DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD; do test -n "$(printenv "$v")" || exit 20; done''') "Required database environment variables"
Write-Host "Target database: $db" -ForegroundColor Yellow
if((Read-Host "Type the exact database name to confirm this is your DEVELOPMENT database") -cne $db){throw "Database confirmation mismatch. No tests executed."}
$command="docker exec '$ContainerName' bash -lc 'cd /workspace && dotnet run --project tools/ContractHistoryServiceCheck/ContractHistoryServiceCheck.csproj'"
$output=@(& $ssh.Source -p $SshPort -o ConnectTimeout=10 $target $command 2>&1)
$exit=$LASTEXITCODE
$output|Tee-Object -FilePath $log
if($exit -ne 0){throw "History service harness failed ($exit). Log: $log"}
$found=@{}
foreach($line in $output){
    $m=[regex]::Match([string]$line,'^(HIST-SVC-\d{3})\s+(PASS|FAIL)\s+')
    if($m.Success){if($found.ContainsKey($m.Groups[1].Value)){throw "Duplicate test result."};$found[$m.Groups[1].Value]=$m.Groups[2].Value}
}
$missing=@($expected|Where-Object{-not $found.ContainsKey($_)})
$failed=@($expected|Where-Object{$found.ContainsKey($_)-and $found[$_] -ne "PASS"})
if($missing.Count -or $failed.Count -or $found.Count -ne 4){throw "Expected four passing tests. Missing: $($missing -join ', '); failed: $($failed -join ', '). Log: $log"}
Write-Host "CONTRACT HISTORY SERVICE INTEGRATION RESULT: 4/4 PASS" -ForegroundColor Green
Write-Host "Windows log: $log"
