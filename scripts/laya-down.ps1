param(
    [string]$Repo = "lycuongmc09-crypto/laya-live"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$statePath = Join-Path $root ".runtime\session.json"
if (-not (Test-Path $statePath)) {
    Write-Host "No session recorded at $statePath"
    exit 0
}

$s = Get-Content -Raw $statePath | ConvertFrom-Json
& gh run cancel $s.runId --repo $Repo 2>&1 | Out-Null
if ($LASTEXITCODE -eq 0) { Write-Host "Cancelled workflow run $($s.runId)" } else { Write-Host "Run $($s.runId) was not running" }
if ($s.issueNumber) {
    & gh issue close $s.issueNumber --repo $Repo --comment "laya-live session stopped" 2>&1 | Out-Null
    Write-Host "Closed issue #$($s.issueNumber)"
}
Write-Host "Tunnel is down. DeskDive provider '$($s.provider)' now points at a dead endpoint until laya-up.ps1 runs again."
