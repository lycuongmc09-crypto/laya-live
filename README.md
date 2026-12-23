# laya-live

Run [Laya](https://laya-ai.com) on a public GitHub Actions runner and expose its
Jev/SystemOne-compatible API to this PC through a Cloudflare quick tunnel. The
PC-side script then registers that endpoint as a **DeskDive** provider and routes
the `decide` role to it.

## How it works

1. `workflow_dispatch` starts `.github/workflows/laya-live.yml` on `ubuntu-latest` (4 vCPU, 16 GB RAM).
2. The runner installs CPU PyTorch + `laya[serve]`, starts `laya-serve` with one checkpoint
   (`multilingual` = lightest, 322M params) and opens a Cloudflare quick tunnel.
3. It smoke-tests `POST /v1/systemone` through the public URL and publishes
   `{url, api_key, model, ...}` as a GitHub issue titled `laya-live run <run_id>`.
4. `scripts/laya-up.ps1` on the PC waits for that issue, tests the URL itself, stores the key in
   DeskDive credentials and writes a provider (kind `opencode-systemone`, protocol `systemone`)
   plus `deskdive provider route decide laya --model multilingual`.

```
PC (DeskDive decide role) --HTTPS--> https://<random>.trycloudflare.com/v1/systemone
                                          |
                                   GitHub Actions runner
                                   laya-serve + multilingual checkpoint (CPU)
```

## Usage

```powershell
# start a session (~2-5 min cold start, then keep-alive up to 350 min)
powershell -ExecutionPolicy Bypass -File scripts\laya-up.ps1

# re-attach this PC to an already-running live session (no new dispatch)
powershell -ExecutionPolicy Bypass -File scripts\laya-up.ps1 -RunId 51294744235

# stop early and restore DeskDive decide role to local
powershell -ExecutionPolicy Bypass -File scripts\laya-down.ps1

# health summary: run/issue state, expiry, direct smoke call, DeskDive routing
powershell -ExecutionPolicy Bypass -File scripts\laya-status.ps1

# replay DeskDive's exact SystemOne decider payloads and check response schema
# (add --self-test for the offline fixture check that CI runs)
python scripts\verify-wire.py
```

Direct API call once running:

```powershell
$s = Get-Content -Raw .runtime\session.json | ConvertFrom-Json
$body = @{
  model = $s.model
  state = 'I was charged twice, please refund me.'
  questions = @{ refund = @{ type = 'noul'; instructions = 'Does the user ask for a refund?' } }
} | ConvertTo-Json -Depth 6
Invoke-RestMethod -Method Post -Uri $s.endpoint -Headers @{ Authorization = 'Bearer ' + $s.api_key } -ContentType 'application/json' -Body $body
```

## Driving the desktop (brain role)

Laya fills only the `decide` guardrail role. To let DeskDive actually operate the desktop, route `brain` to a chat model. Example with DeepSeek (requires a DeepSeek API key; not configured on this PC because no key is stored here):

```powershell
# store the key via stdin, never in deskdive.toml
'sk-...' | deskdive credential set work

deskdive provider add deepseek --kind deepseek-chat --endpoint https://api.deepseek.com --model deepseek-chat --credential-name work --thinking false --json
deskdive provider route brain deepseek --json
deskdive doctor --json
deskdive run --text-only
```

DeskDive's `deskdive run --help` also notes that typed sessions can use `DEEPSEEK_API_KEY` (or voice `GEMINI_API_KEY`) from the environment or `~/.config/deskdive/env` without a custom provider. With the `brain` route set, `decision` checks continue to go to Laya while the brain plans each desktop step from text and screenshots; keep `verify` on `os` or another visual provider because Laya is text-only.

## Notes

- The API key `laya-live-7f3c9a2e` is committed on purpose (public repo, user opted in). Anyone with
  the issue URL can call the endpoint while the job is alive.
- GitHub-hosted jobs are capped at 6 hours; the workflow allows at most 350 minutes.
- `decide` is the only DeskDive role Laya can serve: it is a typed-decision model (`noul`,
  `choice`, `score`), not a chat/tool-calling brain. A `brain` provider is still required for
  `deskdive run`.
- Quick tunnels have no SLA. Triggering a new run cancels the previous one (concurrency group).
- The live session's URL/key/model are published in the open GitHub issue titled `laya-live run <run_id>`.
- `.runtime/session.json` is local-only (gitignored) and holds the run id, tunnel URL, key, model and expiry for `laya-down.ps1` and direct calls.
- `deskdive doctor --json` shows checks for the `laya-live` credential and the tunnel endpoint; `deskdive provider test laya --role decide --json` only probes HTTP reachability (it does not run an inference).
- `scripts/verify-wire.py` replays the exact payloads DeskDive's SystemOne decider sends (`addressability`, `risk_escalation`, `rerank` choice/score) and checks that the reply matches DeskDive's parser. Measured on run `51294744235` (`multilingual`): all 4 payloads returned HTTP 200 in 0.55-1.05 s and parsed correctly (same schema as DeskDive expects). Quality caveat: on those guardrail samples the scores did not cross DeskDive's decision thresholds (`command` noul 0.011 = Ignore, `review` noul 0.0348 = Allow, rerank choice confidence 0.0601 and single score 0.7925 < 0.8 = Uncertain), so `multilingual` is wire-compatible but not yet reliable for production `decide` gating; `typed-decisions` was not benchmarked.

## Troubleshooting

- Check the live session from the PC: `deskdive provider list --json` (routing `decide` should be `laya`), `deskdive provider test laya --role decide --json`, `deskdive doctor --json` (expect `status: ok` with the `laya-live` credential present and the tunnel endpoint connected).
- `deskdive run` still needs a chat/brain model: Laya is a text-only typed-decision model, so it can fill `decide` but not `brain` or image `verify`. Configure a brain provider/key (for example `DEEPSEEK_API_KEY` or `GEMINI_API_KEY` in the environment or `~/.config/deskdive/env`) before interactive runs.
- If the tunnel is dead or its 350-minute window expired, run `scripts\laya-up.ps1` to start a fresh GitHub Actions run; it also closes stale open `laya-live` issues after the new session publishes its URL.
- Optional: `deskdive connect opencode` registers DeskDive MCP in OpenCode, but its persistent `deskdive mcp` process holds DeskDive's capture mutex while OpenCode is running, so `deskdive doctor` then reports `Desktop unavailable` until that process exits. We disconnected it (keeping standalone DeskDive usable); reconnect only if you want OpenCode to drive the desktop through DeskDive and will not run `deskdive run` at the same time.
