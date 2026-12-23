# Plan: Laya live on GitHub Actions + DeskDive decide provider (M)
Repo map: `.github/workflows/laya-live.yml` (GH-hosted laya-serve + cloudflared -> issue URL), `scripts/laya-up.ps1` / `scripts/laya-down.ps1` (PC side), `requirements.txt`, `README.md`.
Contract: workflow publishes JSON {url, api_key, model, run_id} to a GitHub issue; PC `POST <url>/v1/systemone` returns `answers.refund.noul` in [0,1]; DeskDive provider `laya` (kind opencode-systemone, protocol systemone) routed on `decide`.
Check: live GH Actions run -> issue URL -> PC call OK -> `deskdive provider list --json` shows decide=laya.
## Tasks
- T1 | owner: main | files: .github/workflows/laya-live.yml, requirements.txt, .github/workflows/ci.yml | accept: push + live run green + selftest | status: done
  - evidence: run 51294744235 steps Install/Local smoke/Open tunnel/Public smoke/Publish issue all success; keep-alive in_progress; issue #1 https://github.com/lycuongmc09-crypto/laya-live/issues/1; selftest refund_noul=0.9868, queue=billing.
- T2 | owner: main | files: scripts/laya-up.ps1, scripts/laya-down.ps1, scripts/laya-status.ps1, scripts/verify-wire.py, README.md | accept: PS parse + `laya-up.ps1` from PC hits tunnel & configures DeskDive | status: done
  - evidence: Parser OK both scripts; `laya-up.ps1 -RunId 51294744235` exit 0 -> PC smoke refund.noul=0.987 queue=billing, credential set, provider added, decide routed to laya, provider test ok. Route reset local<->laya tested. `laya-down.ps1` full cancel not run to keep the live session up.
- T3 | owner: main | files: (verification only) | accept: `deskdive provider list --json` + `deskdive provider test laya --role decide --json` | status: done
  - evidence: provider list routing.decide={model:multilingual, provider:laya}; provider test {status:ok, stage:http, latency_ms:708 and 844}; deskdive doctor checks laya-live credential + endpoint connected both ok. Note: provider test is only an HTTP reachability probe. `scripts/verify-wire.py` replays DeskDive's exact SystemOne decider payloads (addressability/risk_escalation/rerank choice+score): all 4 HTTP 200 in 0.55-1.05s and matched DeskDive parser types; score caveat: multilingual outputs command=0.011 (Ignore), review=0.0348 (Allow), rerank confidence=0.0601, score=0.7925 -> none cross DeskDive decision thresholds, so wire-compatible but quality not production-ready on these guardrails.
Critical path: T1 -> T2 -> T3
Live session: https://designs-captured-numerical-keyboards.trycloudflare.com/v1/systemone (expires 2026-12-23T15:02:59Z = 22:02 VN; 350-min cap).
