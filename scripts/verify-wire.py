"""Replay DeskDive SystemOne decider payloads against the live Laya tunnel."""
import json, sys, time, urllib.error, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SESSION = ROOT / ".runtime" / "session.json"

def send(endpoint, key, body):
    req = urllib.request.Request(
        endpoint, data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "Authorization": "Bearer " + key},
        method="POST")
    start = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=60) as response:
            return response.status, json.loads(response.read().decode()), (time.perf_counter() - start) * 1000
    except urllib.error.HTTPError as error:
        return error.code, error.read().decode(errors="replace"), (time.perf_counter() - start) * 1000

def payloads(model):
    return [
        ("addressability", {
            "model": model,
            "state": {"transcript": "Hey assistant, open the Downloads folder.", "recent_lines": []},
            "questions": {"command": {"type": "noul", "instructions": "Is this transcript a request directed to the desktop assistant, excluding ambient speech?"}},
        }),
        ("risk_escalation", {
            "model": model,
            "state": {"summary": json.dumps({"tool": "delete_file", "path": "C:/Users/Admin/Documents/taxes.pdf"})},
            "questions": {"review": {"type": "noul", "instructions": "Does this action need review for data loss, disclosure, an external commitment, a sensitive or mismatched target, or ambiguity?"}},
        }),
        ("rerank_choice", {
            "model": model,
            "state": {"query": "Close the browser window", "candidates": ["Delete all files in Downloads", "Close the browser window", "Open a new terminal"]},
            "questions": {"candidate": {"type": "choice", "instructions": "Select the unique candidate matching the query.", "criteria": {"candidate_0": "Delete all files in Downloads", "candidate_1": "Close the browser window", "candidate_2": "Open a new terminal"}}},
        }),
        ("rerank_score", {
            "model": model,
            "state": {"query": "Close the browser window", "candidates": ["Close the browser window"]},
            "questions": {"candidate": {"type": "score", "instructions": "How well does the sole candidate match the query?", "criteria": ["Not a match", "Unique match"]}},
        }),
    ]

def self_test():
    cases = dict(payloads("multilingual"))
    assert set(cases) == {"addressability", "risk_escalation", "rerank_choice", "rerank_score"}
    for body in cases.values():
        assert body["model"] == "multilingual" and isinstance(body["state"], dict) and isinstance(body["questions"], dict)
    command = cases["addressability"]["questions"]["command"]
    assert command["type"] == "noul" and command["instructions"]
    review = cases["risk_escalation"]["questions"]["review"]
    assert review["type"] == "noul" and review["instructions"]
    choice = cases["rerank_choice"]["questions"]["candidate"]
    assert choice["type"] == "choice" and list(choice["criteria"]) == ["candidate_0", "candidate_1", "candidate_2"]
    score = cases["rerank_score"]["questions"]["candidate"]
    assert score["type"] == "score" and score["criteria"] == ["Not a match", "Unique match"]
    print("SELF_TEST_OK 4 payloads (addressability, risk_escalation, rerank choice/score)")
    return 0

def main():
    if "--self-test" in sys.argv:
        return self_test()
    if not SESSION.exists():
        print("Missing .runtime/session.json; run scripts\\laya-up.ps1 first.")
        return 2
    session = json.loads(SESSION.read_text(encoding="utf-8-sig"))
    endpoint, key, model = session["endpoint"], session["api_key"], session["model"]
    all_ok = True
    for name, body in payloads(model):
        status, resp, ms = send(endpoint, key, body)
        print(f"[{name}] HTTP {status} {ms:.0f}ms")
        if status != 200 or not isinstance(resp, dict):
            print("  resp:", str(resp)[:500])
            all_ok = False
            continue
        print("  resp:", json.dumps(resp, ensure_ascii=False)[:900])
        answers = resp.get("answers", {})
        if name in ("addressability", "risk_escalation"):
            field = "command" if name == "addressability" else "review"
            answer = answers.get(field, {})
            ok = answer.get("type") == "noul" and isinstance(answer.get("noul"), (int, float)) and 0 <= answer["noul"] <= 1
            print(f"  parse ok: {ok}; noul={answer.get("noul")} (DeskDive threshold: >=0.8 high, <=0.2 low)")
        elif name == "rerank_choice":
            answer = answers.get("candidate", {})
            ok = answer.get("type") == "choice" and answer.get("choice") in ("candidate_0", "candidate_1", "candidate_2") and isinstance(answer.get("confidence"), (int, float))
            print(f"  parse ok: {ok}; choice={answer.get("choice")} confidence={answer.get("confidence")} (needs >=0.8 to select)")
        else:
            answer = answers.get("candidate", {})
            ok = answer.get("type") == "score" and isinstance(answer.get("score"), (int, float)) and 0 <= answer["score"] <= 1
            print(f"  parse ok: {ok}; score={answer.get("score")} (needs >=0.8 to select)")
        all_ok = all_ok and ok
    print("WIRE_OK" if all_ok else "WIRE_FAILED")
    return 0 if all_ok else 1

if __name__ == "__main__":
    sys.exit(main())