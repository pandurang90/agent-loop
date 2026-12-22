"""Start the dashboard on made-up data: python3 ui/demo.py [--port N]

It writes a demo runs directory and fake GitHub replies to a temporary
directory, then serves them with the real dashboard. Use it to work on the
dashboard without running the loop, and to regenerate the README screenshots
(see "Contributing" in the README). Nothing here touches GitHub or a real repo.
"""
import json
import os
import sys
import tempfile
import time
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
ENGINE = os.path.dirname(HERE)
PORT = sys.argv[sys.argv.index("--port") + 1] if "--port" in sys.argv else "8765"
NOW = datetime.now(timezone.utc).replace(microsecond=0)
GH = "https://github.com/example/shop"


def iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def review(verdict, summary, criteria=(), findings=()):
    return {"verdict": verdict, "summary": summary,
            "criteria": [{"criterion": c, "met": m, "note": n} for c, m, n in criteria],
            "findings": [{"severity": s, "file": f, "line": l, "body": b} for s, f, l, b in findings]}


def role(name, label, cost, turns, secs, model="sonnet"):
    return {"role": name, "label": label, "model": model, "cost_usd": cost, "turns": turns,
            "secs": secs, "exit": 0, "subtype": "success", "session_id": "demo"}


# (days ago, hour, kind, number, title, status, roles, review outcome, review rounds, pr number, reason)
RUNS = [
    (11, 9, "issue", 38, "Add health check endpoint", "pr_opened",
     [role("implementer", "implementer-1", 0.62, 14, 210), role("reviewer", "reviewer-1", 0.21, 6, 70)],
     "approved", [review("approve", "Does what the issue asks; covered by a request spec.")], 98, None),
    (10, 14, "triage", 41, "Paginate the audit log API", "planned",
     [role("moderator", "moderator", 0.18, 7, 55)], None, [], None, None),
    (9, 10, "issue", 41, "Paginate the audit log API", "pr_opened",
     [role("implementer", "implementer-1", 1.42, 31, 640), role("reviewer", "reviewer-1", 0.38, 9, 120),
      role("implementer", "implementer-fix-1", 0.44, 11, 190), role("reviewer", "reviewer-2", 0.29, 7, 95)],
     "approved",
     [review("changes", "Pagination works, but the cursor leaks internal ids.",
             [("Returns at most 50 entries per page", True, "LIMIT 50 in AuditLog.page"),
              ("Cursor is opaque", False, "cursor is the raw row id")],
             [("must_fix", "app/controllers/audit_logs_controller.rb", 18, "Encode the cursor; the raw id lets clients enumerate rows.")]),
      review("approve", "Cursor is now signed and opaque; both criteria met.",
             [("Returns at most 50 entries per page", True, ""), ("Cursor is opaque", True, "signed with MessageVerifier")])],
     99, None),
    (8, 11, "issue", 42, "Fix N+1 on dashboard widgets", "pr_opened",
     [role("implementer", "implementer-1", 0.91, 19, 380), role("reviewer", "reviewer-1", 0.24, 6, 80)],
     "approved", [review("approve", "Preloads widgets and owners; query count test added.")], 100, None),
    (7, 15, "pr", 100, "Fix N+1 on dashboard widgets", "revised",
     [role("implementer", "implementer-1", 0.35, 9, 150), role("reviewer", "reviewer-1", 0.15, 5, 60)],
     "approved", [review("approve", "Rename addressed.")], None, None),
    (6, 9, "issue", 43, "Rate-limit password reset emails", "pr_opened",
     [role("implementer", "implementer-1", 0.77, 17, 300), role("reviewer", "reviewer-1", 0.26, 7, 85)],
     "approved", [review("approve", "Rack::Attack throttle with a test for the 6th request.")], 101, None),
    (5, 13, "issue", 45, "Fix timezone in weekly digest", "handed_back",
     [role("implementer", "implementer-1", 0.58, 15, 260)], None, [], None,
     "Verification failed on the agent's branch `agent/issue-45`:\n\n```\nFailure: WeeklyDigestTest#test_sends_on_monday_in_user_timezone\nExpected: 2026-12-14 09:00:00 +0100\n  Actual: 2026-12-14 08:00:00 +0000\n```"),
    (4, 10, "issue", 46, "Remove deprecated v1 webhooks", "handed_back",
     [role("implementer", "implementer-1", 1.10, 24, 520), role("reviewer", "reviewer-1", 0.33, 8, 110)],
     "blocked", [review("block", "Deletes the v1 routes, but three customers still call them (see config/webhook_allowlist.yml). The issue asked for a deprecation header first.")],
     None, "⛔ The reviewer thinks this change should not go ahead as it is."),
    (3, 16, "triage", 47, "Support SSO with Okta", "needs_info",
     [role("moderator", "moderator", 0.22, 8, 70)], None, [], None, None),
    (3, 11, "issue", 44, "Add CSV export to reports", "pr_opened",
     [role("implementer", "implementer-1", 1.25, 27, 590), role("reviewer", "reviewer-1", 0.31, 8, 100),
      role("implementer", "implementer-fix-1", 0.52, 12, 230), role("reviewer", "reviewer-2", 0.27, 7, 90)],
     "unresolved",
     [review("changes", "Export loads every row into memory.",
             findings=[("must_fix", "app/services/report_export.rb", 22, "Stream with find_each; a 2M-row report will exhaust memory.")]),
      review("changes", "Still builds the whole CSV string before sending.",
             findings=[("must_fix", "app/services/report_export.rb", 31, "Use an Enumerator with send_stream instead of CSV.generate.")])],
     105, None),
    (2, 10, "issue", 49, "Cache feature flags per request", "pr_opened",
     [role("implementer", "implementer-1", 0.69, 16, 280), role("reviewer", "reviewer-1", 0.22, 6, 75)],
     "approved", [review("approve", "Memoizes per request via CurrentAttributes.")], 102, None),
    (1, 14, "triage", 48, "Show last login on profile page", "planned",
     [role("moderator", "moderator", 0.16, 6, 50)], None, [], None, None),
    (1, 9, "issue", 50, "Add retry to Slack notifier", "pr_opened",
     [role("implementer", "implementer-1", 0.48, 12, 200), role("reviewer", "reviewer-1", 0.19, 5, 65)],
     "approved", [review("approve", "Retries 3 times with backoff on 5xx and timeouts; tested.")], 106, None),
]

LIVE_REVIEW = review(
    "changes", "Signatures are verified, but the comparison is not constant-time.",
    [("Requests without a valid X-Signature get 401", True, "WebhooksControllerTest covers it"),
     ("Signature comparison is constant-time", False, "uses ==")],
    [("must_fix", "app/controllers/webhooks_controller.rb", 27, "Compare with ActiveSupport::SecurityUtils.secure_compare; == leaks timing."),
     ("nit", "test/controllers/webhooks_controller_test.rb", 40, "The helper name `sig` could be clearer.")])


def events(*items):
    out = [{"type": "system", "subtype": "init", "session_id": "demo"}]
    for kind, *rest in items:
        if kind == "text":
            out.append({"type": "assistant", "message": {"content": [{"type": "text", "text": rest[0]}]}})
        elif kind == "tool":
            out.append({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": rest[0], "input": rest[1]}]}})
        elif kind == "error":
            out.append({"type": "user", "message": {"content": [{"type": "tool_result", "is_error": True, "content": rest[0]}]}})
        elif kind == "result":
            out.append({"type": "result", "subtype": "success", "num_turns": rest[0], "total_cost_usd": rest[1]})
    return "".join(json.dumps(e) + "\n" for e in out)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def main():
    base = tempfile.mkdtemp(prefix="agent-loop-demo.")
    runs = os.path.join(base, "runs")
    for ago, hour, kind, num, title, status, roles, rev_outcome, reviews, pr, reason in RUNS:
        start = (NOW - timedelta(days=ago)).replace(hour=hour, minute=12, second=0)
        rid = start.astimezone().strftime("%Y-%m-%d_%H%M%S") + "-%s-%d" % (kind, num)
        secs = sum(r["secs"] for r in roles)
        t = start
        for r in roles:
            t += timedelta(seconds=r["secs"])
            r["finished_at"] = iso(t)
        outcome = {"pr_opened": "PR %s/pull/%s" % (GH, pr), "revised": "revised PR #%d: 1 commit(s)" % num,
                   "planned": "plan written", "needs_info": "triage: needs_info",
                   "handed_back": "handed back: " + (reason or "").splitlines()[0] if reason else ""}.get(status, "")
        run = {"id": rid, "kind": kind, "number": num, "title": title, "status": status, "step": "label",
               "role": None, "started_at": iso(start), "updated_at": iso(start + timedelta(seconds=secs)),
               "pid": 1, "branch": "agent/issue-%d" % num, "worktree": None,
               "pr_url": "%s/pull/%d" % (GH, pr) if pr else None, "outcome": outcome, "reason": reason,
               "cost_usd": round(sum(r["cost_usd"] for r in roles), 4), "turns": sum(r["turns"] for r in roles),
               "roles": roles, "review": {"outcome": rev_outcome, "rounds": [
                   {"round": i + 1, "verdict": rv["verdict"], "summary": rv["summary"]} for i, rv in enumerate(reviews)]}}
        d = os.path.join(runs, rid)
        write(os.path.join(d, "run.json"), json.dumps(run))
        for i, rv in enumerate(reviews):
            write(os.path.join(d, "reviewer-%d.review.json" % (i + 1)), json.dumps(rv))
        for r in roles:
            write(os.path.join(d, r["label"] + ".jsonl"), events(("text", "Working on %s." % title), ("result", r["turns"], r["cost_usd"])))
            write(os.path.join(d, r["label"] + ".json"), "{}")
        if reason:
            write(os.path.join(d, "handed-back.md"), reason)

    # One run in progress: the implementer is fixing the reviewer's finding.
    start = NOW - timedelta(minutes=9)
    rid = start.astimezone().strftime("%Y-%m-%d_%H%M%S") + "-issue-51"
    d = os.path.join(runs, rid)
    roles = [role("implementer", "implementer-1", 0.84, 21, 340), role("reviewer", "reviewer-1", 0.27, 7, 95)]
    roles[0]["finished_at"] = iso(start + timedelta(seconds=340))
    roles[1]["finished_at"] = iso(start + timedelta(seconds=435))
    write(os.path.join(d, "run.json"), json.dumps({
        "id": rid, "kind": "issue", "number": 51, "title": "Validate webhook signatures", "status": "running",
        "step": "implementer-fix-1", "role": "implementer", "started_at": iso(start), "updated_at": iso(NOW),
        "pid": os.getpid(), "branch": "agent/issue-51", "worktree": None, "pr_url": None, "outcome": None,
        "reason": None, "cost_usd": 1.11, "turns": 28, "roles": roles,
        "review": {"outcome": None, "rounds": [{"round": 1, "verdict": "changes", "summary": LIVE_REVIEW["summary"]}]}}))
    write(os.path.join(d, "reviewer-1.review.json"), json.dumps(LIVE_REVIEW))
    write(os.path.join(d, "implementer-1.jsonl"), events(
        ("text", "I'll start with how webhooks are received today."),
        ("tool", "Read", {"file_path": "app/controllers/webhooks_controller.rb"}),
        ("tool", "Grep", {"pattern": "X-Signature"}),
        ("text", "Adding an HMAC check before the payload is parsed, with tests for missing and wrong signatures."),
        ("tool", "Edit", {"file_path": "app/controllers/webhooks_controller.rb"}),
        ("tool", "Write", {"file_path": "test/controllers/webhooks_controller_test.rb"}),
        ("tool", "Bash", {"command": "bin/rails test test/controllers/webhooks_controller_test.rb"}),
        ("tool", "Bash", {"command": "git commit -m \"Reject webhooks without a valid signature\""}),
        ("result", 21, 0.84)))
    write(os.path.join(d, "implementer-1.json"), "{}")
    write(os.path.join(d, "reviewer-1.jsonl"), events(
        ("tool", "Bash", {"command": "git diff 4be81c2..HEAD"}),
        ("tool", "Read", {"file_path": "app/controllers/webhooks_controller.rb"}),
        ("text", "The comparison on line 27 uses ==, which is not constant-time."),
        ("result", 7, 0.27)))
    write(os.path.join(d, "reviewer-1.json"), "{}")
    write(os.path.join(d, "implementer-fix-1.jsonl"), events(
        ("text", "The reviewer is right: == short-circuits on the first differing byte. Switching to secure_compare."),
        ("tool", "Edit", {"file_path": "app/controllers/webhooks_controller.rb"}),
        ("tool", "Bash", {"command": "bin/rails test test/controllers/webhooks_controller_test.rb:40"}),
        ("error", "Failure: expected 401, got 500 (ArgumentError: string length mismatch)"),
        ("text", "secure_compare raises on different lengths in this Rails version; checking the length first."),
        ("tool", "Edit", {"file_path": "app/controllers/webhooks_controller.rb"}),
        ("tool", "Bash", {"command": "bin/rails test test/controllers/webhooks_controller_test.rb"})))

    gh = os.path.join(base, "gh")
    item = lambda n, t, label, pr=False: {"number": n, "title": t, "html_url": "%s/%s/%d" % (GH, "pull" if pr else "issues", n),
                                          "labels": [{"name": label}], **({"pull_request": {}} if pr else {})}
    write(os.path.join(gh, "open-issues.json"), json.dumps([
        item(52, "Archive inactive workspaces", "agent:proposed"), item(53, "Dark mode for emails", "agent:proposed"),
        item(48, "Show last login on profile page", "agent:planned"),
        item(54, "Add index on events.created_at", "agent:ready"),
        item(51, "Validate webhook signatures", "agent:working"),
        item(105, "Add CSV export to reports", "agent:pr-open", True), item(106, "Add retry to Slack notifier", "agent:pr-open", True),
        item(45, "Fix timezone in weekly digest", "agent:needs-human"), item(46, "Remove deprecated v1 webhooks", "agent:needs-human"),
        item(47, "Support SSO with Okta", "agent:needs-human"),
        item(102, "Cache feature flags per request", "agent:revise", True)]))
    pr = lambda n, issue, state, draft=False: {"number": n, "state": state, "isDraft": draft, "url": "%s/pull/%d" % (GH, n),
                                               "headRefName": "agent/issue-%d" % issue}
    write(os.path.join(gh, "prs.json"), json.dumps([
        pr(98, 38, "MERGED"), pr(99, 41, "MERGED"), pr(100, 42, "MERGED"), pr(101, 43, "MERGED"),
        pr(102, 49, "OPEN"), pr(105, 44, "OPEN", True), pr(106, 50, "OPEN")]))
    write(os.path.join(gh, "repo-labels"), "")

    env = dict(os.environ,
               AGENT_LOOP_RUNS=runs, AGENT_LOOP_ROOT=base, AGENT_LOOP_PORT=PORT,
               AGENT_LOOP_LABELS=json.dumps(["agent:proposed", "agent:planned", "agent:ready", "agent:working",
                                             "agent:pr-open", "agent:needs-human", "agent:auto-merge", "agent:revise"]),
               AGENT_LOOP_REPO_NAME="example/shop", AGENT_LOOP_BRANCH_PREFIX="agent/issue-", AGENT_LOOP_TASKS_PER_DAY="10", AGENT_LOOP_MAX_USD_PER_DAY="20",
               AGENT_LOOP_LOCK=os.path.join(base, "lock-pid"), FAKE_GH=gh,
               PATH=os.path.join(ENGINE, "test", "fakes") + os.pathsep + os.environ.get("PATH", ""))
    write(os.path.join(base, "lock-pid"), str(os.getpid()))
    print("demo data in %s" % base, flush=True)
    # exec keeps this pid, so the run marked as in progress stays live.
    os.execve(sys.executable, [sys.executable, "-I", os.path.join(HERE, "serve.py")], env)


if __name__ == "__main__":
    main()
