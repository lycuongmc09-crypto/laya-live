param(
    [string]$Repo = "lycuongmc09-crypto/laya-live",
    [string]$StatePath = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent $PSScriptRoot
if ($StatePath) { $statePath = $StatePath } else { $statePath = Join-Path (Join-Path $root ".runtime") "session.json" }
if (-not (Test-Path $statePath)) { Write-Host "No .runtime/session.json; run scripts\laya-up.ps1 first."; exit 1 }

$s = Get-Content -Raw -Path $statePath | ConvertFrom-Json
$healthy = $true
$expiresLocal = $s.expiresAt
$remaining = $null
try {
    $exp = [DateTimeOffset]::Parse($s.expiresAt)
    $expiresLocal = $exp.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss zzz")
    $remaining = [math]::Round(($exp - [DateTimeOffset]::UtcNow).TotalMinutes, 1)
} catch { }
Write-Host "Session:  run $($s.runId), model $($s.model), issue #$($s.issueNumber)"
Write-Host "Endpoint: $($s.endpoint)"
Write-Host "Expires:  $expiresLocal (remaining ${remaining} min)"
if ($null -ne $remaining -and $remaining -le 0) { $healthy = $false; Write-Host "  STALE: session expiry has passed" }

# GitHub Actions run state
try {
    $runRaw = (& gh run view $s.runId --repo $Repo --json status,conclusion,url 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw $runRaw }
    $run = $runRaw | ConvertFrom-Json
    $okRun = ($run.status -eq "in_progress" -or $run.status -eq "queued")
    if (-not $okRun) { $healthy = $false }
    Write-Host ("Run:      " + $run.status + " " + $run.conclusion + " " + $run.url)
} catch { $healthy = $false; Write-Host "Run:      ERROR $($_.Exception.Message)" }

# GitHub issue carrying the public session JSON
try {
    $issueRaw = (& gh issue view $s.issueNumber --repo $Repo --json state,title,url 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw $issueRaw }
    $issue = $issueRaw | ConvertFrom-Json
    if ($issue.state -ne "OPEN") { $healthy = $false }
    Write-Host ("Issue:    #" + $s.issueNumber + " " + $issue.state + " " + $issue.url)
} catch { $healthy = $false; Write-Host "Issue:    ERROR $($_.Exception.Message)" }

# Direct SystemOne call from this PC through the tunnel
try {
    $body = @{
        model = $s.model
        state = "I was charged twice, please refund me."
        questions = @{
            refund = @{ type = "noul"; instructions = "Does the user ask for a refund?" }
            queue = @{ type = "choice"; instructions = "Which queue should handle this?"; criteria = @{ billing = "Billing or refunds"; shipping = "Delivery or shipping" } }
        }
    } | ConvertTo-Json -Depth 6
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $resp = Invoke-RestMethod -Method Post -Uri $s.endpoint -Headers @{ Authorization = "Bearer " + $s.api_key } -ContentType "application/json" -Body $body -TimeoutSec 40
    $sw.Stop()
    $noul = $resp.answers.refund.noul
    $choice = $resp.answers.queue.choice
    Write-Host ("Smoke:    HTTP 200, " + $sw.ElapsedMilliseconds + "ms, refund.noul=" + $noul + ", queue.choice=" + $choice)
    if ($null -eq $noul -or $noul -lt 0 -or $noul -gt 1) { $healthy = $false; Write-Host "  STALE: invalid refund.noul" }
} catch { $healthy = $false; Write-Host "Smoke:    ERROR $($_.Exception.Message)" }

# DeskDive routing and provider state
try {
    $cfgRaw = (& deskdive provider list --json 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw $cfgRaw }
    $cfg = $cfgRaw | ConvertFrom-Json
    $decide = $cfg.routing.decide
    $decideProvider = $null
    if ($decide -is [string]) { $decideProvider = $decide } elseif ($decide) { $decideProvider = $decide.provider }
    Write-Host ("DeskDive: decide -> " + $decideProvider)
    if ($decideProvider -ne $s.provider) { $healthy = $false; Write-Host ("  WARN: expected decide -> " + $s.provider) }
    $prov = $cfg.providers.($s.provider)
    if ($null -eq $prov) { $healthy = $false; Write-Host ("  WARN: provider " + $s.provider + " missing") }
    else { Write-Host ("Provider: kind=" + $prov.kind + " protocol=" + $prov.protocol + " model=" + $prov.model + " endpoint=" + $prov.endpoint) }
    $testOut = (& deskdive provider test $s.provider --role decide --json 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { $healthy = $false; Write-Host ("Probe:    FAILED " + $testOut) } else { Write-Host ("Probe:    " + $testOut + " (liveness only)") }
} catch { $healthy = $false; Write-Host "DeskDive: ERROR $($_.Exception.Message)" }

if ($healthy) { Write-Host "STATUS: HEALTHY"; exit 0 }
Write-Host "STATUS: UNHEALTHY (run scripts\laya-up.ps1 to start a fresh session, or check errors above)"; exit 1
