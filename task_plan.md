# Plan: Laya live on GitHub Actions + DeskDive decide provider (M)
Repo map: `.github/workflows/laya-live.yml` (GH-hosted laya-serve + cloudflared -> issue URL), `scripts/laya-up.ps1` / `scripts/laya-down.ps1` (PC side), `requirements.txt`, `README.md`.
Contract: workflow publishes JSON {url, api_key, model, run_id} to a GitHub issue; PC `POST <url>/v1/systemone` returns `answers.refund.noul` in [0,1]; DeskDive provider `laya` (kind opencode-systemone, protocol systemone) routed on `decide`.
Check: live GH Actions run -> issue URL -> PC call OK -> `deskdive provider list --json` shows decide=laya.
## Tasks
- T1 | owner: main | files: .github/workflows/laya-live.yml, requirements.txt, .github/workflows/ci.yml | accept: push + `gh run watch <live-id>` green + selftest | status: doing
- T2 | owner: main | files: scripts/laya-up.ps1, scripts/laya-down.ps1, README.md | accept: PS parse + `laya-up.ps1` from PC hits tunnel & configures DeskDive | status: todo
- T3 | owner: main | files: (verification only) | accept: `deskdive provider list --json` + `deskdive provider test laya --role decide --json` | status: todo
Critical path: T1 -> T2 -> T3
