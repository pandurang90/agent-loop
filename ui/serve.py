"""agent-loop's dashboard: a read-only view of the runs directory and the
GitHub queue, served on 127.0.0.1. Started by `agent-loop ui`, which passes its
settings in AGENT_LOOP_* environment variables. Standard library only.

It never changes anything: no labels, no comments, no files. Requests must be
GETs addressed to this host and port, so a web page open elsewhere in your
browser can't use it through DNS rebinding.
"""
import json
import os
import re
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

RUNS = os.environ["AGENT_LOOP_RUNS"]
ROOT = os.environ["AGENT_LOOP_ROOT"]
PORT = int(os.environ.get("AGENT_LOOP_PORT", "8765"))
LABELS = json.loads(os.environ.get("AGENT_LOOP_LABELS", "[]"))
BRANCH_PREFIX = os.environ.get("AGENT_LOOP_BRANCH_PREFIX", "agent/issue-")
TASKS_PER_DAY = os.environ.get("AGENT_LOOP_TASKS_PER_DAY", "")
MAX_USD_PER_DAY = os.environ.get("AGENT_LOOP_MAX_USD_PER_DAY", "")
LOCK = os.environ.get("AGENT_LOOP_LOCK", "")
HERE = os.path.dirname(os.path.abspath(__file__))
SAFE = re.compile(r"^[A-Za-z0-9_.-]+$")
LOG_CHUNK = 512 * 1024
TEXT_FILES = ["handed-back.md", "pr.md", "plan.md", "review.md", "task.md"]
GH_REFRESH_SECONDS = 60


def pid_alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except (OSError, ValueError, TypeError):
        return False


def read_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def run_dirs():
    try:
        names = sorted(n for n in os.listdir(RUNS) if n.startswith("20") and SAFE.match(n))
    except OSError:
        return []
    return [n for n in names if os.path.isdir(os.path.join(RUNS, n))]


def load_run(name):
    d = os.path.join(RUNS, name)
    run = read_json(os.path.join(d, "run.json"))
    if run is None:
        # A run from before run.json existed: show what its outcome file says.
        outcome = ""
        try:
            with open(os.path.join(d, "outcome"), encoding="utf-8") as f:
                outcome = f.read().strip()
        except OSError:
            pass
        m = re.match(r"^(\d{4}-\d\d-\d\d)_(\d\d)(\d\d)(\d\d)-(issue|pr|triage)-(\d+)$", name)
        run = {
            "id": name, "kind": m.group(5) if m else "?", "number": int(m.group(6)) if m else None,
            "title": "", "status": "unknown" if not outcome else "legacy", "outcome": outcome,
            "started_at": "%sT%s:%s:%s" % (m.group(1), m.group(2), m.group(3), m.group(4)) if m else None,
            "cost_usd": 0, "turns": 0, "roles": [], "review": {"outcome": None, "rounds": []},
        }
    run["id"] = name
    # A run whose process is gone but never recorded an end crashed.
    if run.get("status") == "running" and not pid_alive(run.get("pid")):
        run["status"] = "stale"
    return run


class GitHub:
    """The labelled queue and the agent's PRs, refreshed in the background so
    a page load never waits on gh."""

    def __init__(self):
        self.data = {"queue": {}, "prs": [], "error": "loading…", "fetched_at": None}
        self.lock = threading.Lock()

    def gh(self, *args):
        out = subprocess.run(["gh"] + list(args), cwd=ROOT, capture_output=True, text=True, timeout=60)
        if out.returncode != 0:
            raise RuntimeError(out.stderr.strip().splitlines()[-1] if out.stderr.strip() else "gh failed")
        return json.loads(out.stdout or "null")

    def refresh(self):
        try:
            issues = self.gh("api", "-X", "GET", "repos/{owner}/{repo}/issues",
                             "-f", "state=open", "-f", "per_page=100")
            if not isinstance(issues, list):
                raise RuntimeError("unexpected reply from gh api for issues")
            queue = {label: [] for label in LABELS}
            for it in issues:
                names = [l["name"] for l in it.get("labels", [])]
                for label in LABELS:
                    if label in names:
                        queue[label].append({
                            "number": it["number"], "title": it["title"], "url": it["html_url"],
                            "is_pr": "pull_request" in it, "updated_at": it.get("updated_at"),
                        })
            prs = self.gh("pr", "list", "--state", "all", "--limit", "100", "--json",
                          "number,state,headRefName,url,isDraft,mergedAt,closedAt,title")
            if not isinstance(prs, list):
                raise RuntimeError("unexpected reply from gh pr list")
            prs = [p for p in prs if p.get("headRefName", "").startswith(BRANCH_PREFIX)]
            new = {"queue": queue, "prs": prs, "error": None, "fetched_at": time.time()}
        except Exception as e:  # keep serving the runs if GitHub is unreachable
            new = dict(self.data, error=str(e))
        with self.lock:
            self.data = new

    def loop(self):
        while True:
            self.refresh()
            time.sleep(GH_REFRESH_SECONDS)

    def snapshot(self):
        with self.lock:
            return dict(self.data)


GITHUB = GitHub()


def state():
    runs = [load_run(n) for n in run_dirs()]
    loop_pid = None
    if LOCK:
        try:
            with open(LOCK, encoding="utf-8") as f:
                loop_pid = f.read().strip()
        except OSError:
            pass
    return {
        "repo": os.environ.get("AGENT_LOOP_REPO_NAME") or os.path.basename(ROOT),
        "labels": LABELS,
        "caps": {"tasks_per_day": TASKS_PER_DAY, "max_usd_per_day": MAX_USD_PER_DAY},
        "loop": {"pid": loop_pid, "alive": bool(loop_pid) and pid_alive(loop_pid)},
        "runs": runs[-300:],
        "github": GITHUB.snapshot(),
        "now": time.time(),
    }


def run_detail(name):
    d = os.path.join(RUNS, name)
    files = {}
    for fn in TEXT_FILES:
        try:
            with open(os.path.join(d, fn), encoding="utf-8", errors="replace") as f:
                files[fn] = f.read(200_000)
        except OSError:
            pass
    try:
        with open(os.path.join(d, "verify.log"), encoding="utf-8", errors="replace") as f:
            files["verify.log"] = "".join(f.readlines()[-60:])
    except OSError:
        pass
    reviews = []
    for fn in sorted(os.listdir(d)):
        if re.match(r"^reviewer-\d+\.review\.json$", fn):
            reviews.append(read_json(os.path.join(d, fn)))
    logs = sorted((fn[:-6] for fn in os.listdir(d) if fn.endswith(".jsonl") and SAFE.match(fn)),
                  key=lambda l: os.path.getmtime(os.path.join(d, l + ".jsonl")))
    return {"run": load_run(name), "files": files, "reviews": reviews, "logs": logs}


def log_chunk(name, label, offset):
    path = os.path.join(RUNS, name, label + ".jsonl")
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        f.seek(offset)
        data = f.read(LOG_CHUNK)
    # Hand back whole lines only; the rest comes with the next poll.
    cut = data.rfind(b"\n") + 1
    data = data[:cut]
    done = os.path.exists(os.path.join(RUNS, name, label + ".json")) and os.path.getsize(
        os.path.join(RUNS, name, label + ".json")) > 0
    return {"text": data.decode("utf-8", "replace"), "next": offset + len(data), "size": size, "done": done}


class Handler(BaseHTTPRequestHandler):
    server_version = "agent-loop-ui"

    def log_message(self, fmt, *args):  # quiet: one line per error only
        if args and str(args[1]).startswith(("4", "5")):
            sys.stderr.write("%s\n" % (fmt % args))

    def send(self, code, body, ctype="application/json"):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy",
                         "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        host = self.headers.get("Host", "")
        if host not in ("127.0.0.1:%d" % PORT, "localhost:%d" % PORT):
            return self.send(403, {"error": "wrong host"})
        url = urlparse(self.path)
        parts = [p for p in url.path.split("/") if p]
        try:
            if not parts:
                with open(os.path.join(HERE, "index.html"), "rb") as f:
                    return self.send(200, f.read(), "text/html")
            if parts == ["api", "state"]:
                return self.send(200, state())
            if len(parts) >= 3 and parts[:2] == ["api", "runs"]:
                name = parts[2]
                if not SAFE.match(name) or name not in run_dirs():
                    return self.send(404, {"error": "no such run"})
                if len(parts) == 3:
                    return self.send(200, run_detail(name))
                if len(parts) == 5 and parts[3] == "log" and SAFE.match(parts[4]) \
                        and os.path.isfile(os.path.join(RUNS, name, parts[4] + ".jsonl")):
                    offset = int(parse_qs(url.query).get("offset", ["0"])[0])
                    return self.send(200, log_chunk(name, parts[4], max(0, offset)))
            return self.send(404, {"error": "not found"})
        except (OSError, ValueError) as e:
            return self.send(500, {"error": str(e)})

    def do_POST(self):
        self.send(405, {"error": "read-only"})

    do_PUT = do_DELETE = do_PATCH = do_POST


def main():
    threading.Thread(target=GITHUB.loop, daemon=True).start()
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print("agent-loop dashboard: http://127.0.0.1:%d  (Ctrl-C to stop)" % PORT, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
