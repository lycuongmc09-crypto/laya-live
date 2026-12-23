param(
    [string]$Repo = "lycuongmc09-crypto/laya-live",
    [string]$Model = "multilingual",
    [int]$Minutes = 350,
    [string]$ProviderName = "laya",
    [string]$CredentialName = "laya-live",
    [string]$RunId = "",
    [switch]$SkipDeskDive
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent $PSScriptRoot
$runtime = Join-Path $root ".runtime"
New-Item -ItemType Directory -Force -Path $runtime | Out-Null
$statePath = Join-Path $runtime "session.json"

function Invoke-Gh {
    param([string[]]$GhArgs)
    $output = & gh @GhArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw ("gh " + ($GhArgs -join " ") + " failed: " + (($output | Out-String).Trim()))
    }
    return (($output | Out-String).Trim())
}

if ($RunId) {
    Write-Host "[1/6] Attaching to existing laya-live run $RunId..."
    $runId = $RunId
} else {
    Write-Host "[1/6] Dispatching laya-live workflow ($Model, $Minutes min)..."
    $beforeRaw = Invoke-Gh -GhArgs @("run","list","--repo",$Repo,"--workflow","laya-live.yml","--limit","10","--json","databaseId")
    $beforeIds = @()
    if ($beforeRaw) { $beforeIds = @($beforeRaw | ConvertFrom-Json | ForEach-Object { $_.databaseId }) }

    Invoke-Gh -GhArgs @("workflow","run","laya-live.yml","--repo",$Repo,"-f","model=$Model","-f","minutes=$Minutes") | Out-Null

    $runId = $null
    for ($i = 0; $i -lt 45 -and -not $runId; $i++) {
        Start-Sleep -Seconds 2
        $raw = Invoke-Gh -GhArgs @("run","list","--repo",$Repo,"--workflow","laya-live.yml","--limit","10","--json","databaseId")
        if ($raw) {
            foreach ($r in @($raw | ConvertFrom-Json)) {
                if ($beforeIds -notcontains $r.databaseId) { $runId = $r.databaseId; break }
            }
        }
    }
    if (-not $runId) { throw "Workflow run was not created" }
}
Write-Host ("      run: https://github.com/{0}/actions/runs/{1}" -f $Repo, $runId)

Write-Host "[2/6] Waiting for the tunnel URL issue (cold start can take 2-6 min)..."
$meta = $null
$issueNumber = $null
$deadline = (Get-Date).AddMinutes(15)
while ((Get-Date) -lt $deadline -and -not $meta) {
    $issuesRaw = Invoke-Gh -GhArgs @("issue","list","--repo",$Repo,"--state","open","--search","laya-live","--json","number,title,body","--limit","10")
    $issues = @()
    if ($issuesRaw) { $issues = @($issuesRaw | ConvertFrom-Json) }
    $match = $issues | Where-Object { $_.title -eq ("laya-live run " + $runId) } | Select-Object -First 1
    if ($match) {
        try {
            $parsed = $match.body | ConvertFrom-Json
            if ($parsed.url) { $meta = $parsed; $issueNumber = $match.number }
        } catch { }
    }
    if (-not $meta) {
        $statusRaw = Invoke-Gh -GhArgs @("run","view","$runId","--repo",$Repo,"--json","status,conclusion")
        $st = $statusRaw | ConvertFrom-Json
        if ($st.status -eq "completed") {
            $log = (& gh run view $runId --repo $Repo --log-failed 2>&1 | Select-Object -Last 40 | Out-String)
            throw ("Workflow run $runId finished ($($st.conclusion)) before publishing a URL." + [Environment]::NewLine + $log)
        }
        Start-Sleep -Seconds 5
    }
}
if (-not $meta) { throw "Timed out waiting for tunnel URL. Check: gh run view $runId --repo $Repo --log" }
$endpoint = $meta.url.TrimEnd("/") + "/v1/systemone"
Write-Host ("      endpoint: {0} (issue #{1})" -f $meta.url, $issueNumber)
foreach ($iss in @($issues)) {
    if ($iss.number -ne $issueNumber -and $iss.title -like "laya-live run *") {
        & gh issue close $iss.number --repo $Repo --comment "superseded by session run $runId" 2>&1 | Out-Null
    }
}

Write-Host "[3/6] Calling the public endpoint from this PC..."
$headers = @{ Authorization = "Bearer " + $meta.api_key }
$payload = @{
    model = $meta.model
    state = "I was charged twice this month. Please refund the duplicate charge."
    questions = @{
        refund = @{ type = "noul"; instructions = "Does the customer explicitly ask for a refund?" }
        queue = @{ type = "choice"; instructions = "Which team should handle this?"; criteria = @{ billing = "payments and refunds"; tech = "bugs and logins" } }
    }
} | ConvertTo-Json -Depth 8
$resp = $null
$lastErr = $null
for ($i = 0; $i -lt 10 -and -not $resp; $i++) {
    try {
        $resp = Invoke-RestMethod -Method Post -Uri $endpoint -Headers $headers -ContentType "application/json" -Body $payload -TimeoutSec 40
    } catch {
        $lastErr = $_
        Start-Sleep -Seconds 3
    }
}
if (-not $resp) { throw "Could not call $endpoint from PC: $lastErr" }
Write-Host ("      ok: refund.noul={0:N3} queue={1}" -f [double]$resp.answers.refund.noul, $resp.answers.queue.choice)

if (-not $SkipDeskDive) {
    Write-Host "[4/6] Storing API key in DeskDive credentials..."
    $credOut = ($meta.api_key | & deskdive credential set $CredentialName --stdin --json 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "deskdive credential set failed: $credOut" }

    Write-Host "[5/6] Pointing DeskDive provider '$ProviderName' at the tunnel..."
    $plistRaw = (& deskdive provider list --json 2>&1 | Out-String).Trim()
    $plist = $plistRaw | ConvertFrom-Json
    $names = @()
    if ($plist.providers) { $names = @($plist.providers.PSObject.Properties | ForEach-Object { $_.Name }) }
    $common = @("--kind","opencode-systemone","--protocol","systemone","--endpoint",$endpoint,"--model",$meta.model,"--credential-name",$CredentialName,"--json")
    if ($names -contains $ProviderName) {
        $dargs = @("provider","edit",$ProviderName) + $common
    } else {
        $dargs = @("provider","add",$ProviderName) + $common
    }
    $dout = (& deskdive @dargs 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "deskdive provider update failed: $dout" }
    Write-Host "      $dout"

    Write-Host "[6/6] Routing DeskDive 'decide' role to $ProviderName..."
    $rout = (& deskdive provider route decide $ProviderName --model $meta.model --json 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "deskdive provider route failed: $rout" }
    $testOut = (& deskdive provider test $ProviderName --role decide --json 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "deskdive provider test failed: $testOut" }
    Write-Host "      provider test: $testOut"
}

$state = @{
    runId = $runId
    issueNumber = $issueNumber
    url = $meta.url
    endpoint = $endpoint
    api_key = $meta.api_key
    model = $meta.model
    provider = $ProviderName
    credential = $CredentialName
    startedAt = (Get-Date).ToString("o")
    expiresAt = $meta.expires_at
}
$state | ConvertTo-Json | Set-Content -Encoding UTF8 -Path $statePath
$expiresLocal = $meta.expires_at
try { $expiresLocal = ([DateTimeOffset]::Parse($meta.expires_at)).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss zzz") } catch { }
Write-Host ""
Write-Host "READY  $endpoint"
Write-Host "Model: $($meta.model)"
Write-Host "Expires (local): $expiresLocal"
Write-Host "Run:   https://github.com/$Repo/actions/runs/$runId"
Write-Host "Stop:  scripts\laya-down.ps1"
