#!/usr/bin/env python3
"""Read-only recovery from public event archives. Never run recovered code."""
import concurrent.futures
import gzip
from datetime import datetime, timezone, timedelta
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import urllib.parse

TARGETS = {
    "core": ("abgox/ScoopInstaller-Scoop", "ScoopInstaller/Scoop", "2026-10-06"),
    "actions": ("abgox/ScoopInstaller-GithubActions", "ScoopInstaller/GithubActions", "2026-05-19"),
}
target = sys.argv[1]
original, upstream, day = TARGETS[target]
# Stable repository identity survives a rename. The historical abyss workflow
# referenced abgox/Scoop before it referenced abgox/ScoopInstaller-Scoop.
repo_id = {"core": 995143923, "actions": 1086533236}[target]
repo_aliases = (original, "abgox/Scoop") if target == "core" else (original,)
repo_aliases_lower = {name.lower() for name in repo_aliases}
output = Path("recovery-output").resolve()
output.mkdir(exist_ok=True)
sha_pattern = re.compile(r"[0-9a-f]{40}")
report = {"target": original, "upstream": upstream, "day_utc": day,
          "archives": [], "events": [], "attempts": [], "status": "searching"}
HEADERS = {"User-Agent": "abyss-public-source-recovery/1.0",
           "Accept": "application/vnd.github+json"}
def save():
    (output / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
def get(url, timeout=60):
    return urllib.request.urlopen(urllib.request.Request(url, headers=HEADERS), timeout=timeout)
def scan_hour(source, date, hour):
    url = f"https://{source}/{date}-{hour}.json.gz"
    outcome = {"url": url, "events": []}
    needles = [name.encode() for name in repo_aliases_lower] + [str(repo_id).encode()]
    try:
        with get(url, 90) as response, gzip.GzipFile(fileobj=response) as archive:
            for line in archive:
                raw = line.lower()
                if not any(needle in raw for needle in needles):
                    continue
                event = json.loads(line)
                event_repo = event.get("repo") or {}
                if event.get("type") != "PushEvent" or str(event_repo.get("id")) != str(repo_id):
                    continue
                payload = event.get("payload") or {}
                record = {"id": event.get("id"), "repo_id": event["repo"].get("id"), "repo_name": event["repo"].get("name"),
                          "created_at": event.get("created_at"), "actor": event.get("actor", {}).get("login"),
                          "ref": payload.get("ref"), "head": payload.get("head"),
                          "before": payload.get("before"), "source": url}
                outcome["events"].append(record)
        outcome["status"] = "ok"
    except Exception as exc:
        outcome["status"] = "error"
        outcome["error"] = str(exc)
    print(json.dumps(outcome, ensure_ascii=False), flush=True)
    return outcome
def scan_day(source, date):
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        futures = [pool.submit(scan_hour, source, date, h) for h in range(23,-1,-1)]
        for future in concurrent.futures.as_completed(futures):
            result = future.result()
            report["archives"].append({k:v for k,v in result.items() if k != "events"})
            report["events"].extend(result["events"])
            save()
def scan_software_heritage():
    # A snapshot records the original branch tip independently of GH Archive.
    base = "https://archive.softwareheritage.org/api/1/"
    report["software_heritage"] = []
    for origin in ("https://github.com/" + name + suffix for name in repo_aliases for suffix in ("", ".git")):
        url = base + "origin/" + origin + "/visits/?per_page=30"
        try:
            with get(url, 30) as response:
                visits = json.load(response)
            for visit in visits:
                snapshot = visit.get("snapshot")
                if not snapshot:
                    continue
                snap_url = base + "snapshot/" + snapshot + "/"
                with get(snap_url, 30) as response:
                    snap = json.load(response)
                branch = (snap.get("branches") or {}).get("refs/heads/abyss")
                record = {"source": snap_url, "date": visit.get("date"), "branch": branch}
                report["software_heritage"].append(record)
                print("SWH_SNAPSHOT " + json.dumps(record), flush=True)
                if branch and branch.get("target_type") == "revision":
                    report["events"].append({"type": "SoftwareHeritageSnapshot",
                        "ref": "refs/heads/abyss", "head": branch.get("target"),
                        "created_at": visit.get("date"), "source": snap_url})
        except Exception as exc:
            report["software_heritage"].append({"url": url, "error": str(exc)})
            print("SWH_ERROR " + url + " " + str(exc), flush=True)
        save()
        if candidates():
            break

def scan_indexed_events():
    # Use both the current public demo and the older playground.
    # Only raw PushEvents or independently archived branch pointers establish a SHA.
    report["indexes"] = []
    hours = set()
    endpoints = [
        ("https://sql-clickhouse.clickhouse.com/", "demo", "github.github_events"),
        ("https://sql-clickhouse.clickhouse.com/", "demo", "github.events"),
        ("https://play.clickhouse.com/", "explorer", "github_events"),
        ("https://play.clickhouse.com/", "play", "github.events"),
    ]
    names_sql = ", ".join("'" + name + "'" for name in repo_aliases)
    for endpoint, user, table in endpoints:
        query = ("SELECT toUnixTimestamp(created_at) AS event_ts, toString(event_type) AS event, ref "
                 f"FROM {table} WHERE repo_name IN ({names_sql}) "
                 "AND event_type IN ('PushEvent', 'CreateEvent', 'DeleteEvent') "
                 "ORDER BY created_at DESC LIMIT 500 FORMAT JSONEachRow")
        url = endpoint + "?" + urllib.parse.urlencode(
            {"user":user, "query":query, "max_execution_time":45})
        result = {"endpoint":endpoint, "table":table}
        try:
            with get(url,60) as response:
                rows = [json.loads(line) for line in response.read().decode().splitlines() if line.strip()]
            result.update(status="ok", rows=rows)
            # Prefer indexed branch events; if refs are unavailable, sample recent pushes.
            matching = [row for row in rows if row.get("ref") in ("abyss", "refs/heads/abyss")]
            chosen = matching if matching else [row for row in rows if row.get("event") == "PushEvent" and not row.get("ref")][:30]
            for row in chosen:
                ts = row.get("event_ts")
                if not ts:
                    continue
                dt = datetime.fromtimestamp(int(ts), timezone.utc)
                for delta in (0,1):
                    stamp = dt+timedelta(hours=delta)
                    hours.add((stamp.date().isoformat(),stamp.hour))
        except urllib.error.HTTPError as exc:
            result.update(status="error",error=str(exc),detail=exc.read(2500).decode(errors="replace"))
        except Exception as exc:
            result.update(status="error",error=str(exc))
        report["indexes"].append(result)
        print("INDEX_RESULT "+json.dumps(result),flush=True)
        save()
        if hours:
            break
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        # Search newer observations first; mirror is available since 2026-09-06.
        for date,hour in sorted(hours,reverse=True):
            sources = ["data.gharchive.org"]
            if date >= "2026-09-06":
                sources.append("gharchive.open-digger.net")
            futures = [pool.submit(scan_hour,source,date,hour) for source in sources]
            for future in concurrent.futures.as_completed(futures):
                result=future.result()
                report["archives"].append({k:v for k,v in result.items() if k!="events"})
                report["events"].extend(result["events"])
                save()

def candidates():
    seen = set()
    result = []
    for event in sorted(report["events"], key=lambda e:e.get("created_at") or "", reverse=True):
        if event.get("ref") != "refs/heads/abyss":
            continue
        for field in ("head", "before"):
            sha = event.get(field)
            if isinstance(sha, str) and sha_pattern.fullmatch(sha) and sha != "0"*40 and sha not in seen:
                seen.add(sha)
                result.append((sha, field, event["created_at"]))
    return result
def run_git(directory, *args, timeout=150):
    return subprocess.run(["git", "-C", str(directory), *args], text=True, capture_output=True,
                          timeout=timeout, env={**os.environ, "GIT_TERMINAL_PROMPT":"0"})
def recover_git(sha, repo):
    attempt = {"method":"git fetch", "repository":repo, "sha":sha}
    try:
        with tempfile.TemporaryDirectory(prefix="abyss-") as temp:
            directory = Path(temp)
            subprocess.run(["git","init","--quiet",str(directory)],check=True)
            url = f"https://github.com/{repo}.git"
            proc = run_git(directory, "fetch", "--no-tags", url, sha)
            if proc.returncode != 0:
                attempt.update(status="failed", detail=proc.stderr[-1200:])
                return attempt
            actual = run_git(directory,"rev-parse","FETCH_HEAD").stdout.strip()
            if actual != sha:
                attempt.update(status="failed",detail=f"Unexpected FETCH_HEAD {actual}")
                return attempt
            run_git(directory,"update-ref","refs/heads/abyss",sha).check_returncode()
            run_git(directory,"symbolic-ref","HEAD","refs/heads/abyss").check_returncode()
            fsck = run_git(directory,"fsck","--full","--no-reflogs",timeout=120)
            if fsck.returncode:
                attempt.update(status="failed",detail=(fsck.stderr+fsck.stdout)[-1200:])
                return attempt
            bundle = output / f"{target}-original-abyss.bundle"
            run_git(directory,"bundle","create",str(bundle),"refs/heads/abyss",timeout=180).check_returncode()
            verify = run_git(directory,"bundle","verify",str(bundle))
            verify.check_returncode()
            tree = run_git(directory,"rev-parse",sha+"^{tree}").stdout.strip()
            count = run_git(directory,"rev-list","--count",sha).stdout.strip()
            attempt.update(status="full_history",tree=tree,commits=count,
                           bundle=bundle.name,bytes=bundle.stat().st_size,
                           sha256=hashlib.file_digest(bundle.open("rb"),"sha256").hexdigest())
            (output / "commit.txt").write_text(run_git(directory,"show","--no-patch","--format=fuller",sha).stdout)
            (output / "bundle-verify.txt").write_text(verify.stdout+verify.stderr)
            return attempt
    except Exception as exc:
        attempt.update(status="failed",detail=str(exc))
        return attempt
def recover_snapshot(sha, repo):
    attempt = {"method":"public GitHub commit API and tarball", "repository":repo, "sha":sha}
    try:
        with get(f"https://api.github.com/repos/{repo}/git/commits/{sha}",30) as response:
            commit = json.load(response)
        if commit.get("sha") != sha:
            raise ValueError("Commit response does not match archived SHA")
        (output / "commit.json").write_text(json.dumps(commit,indent=2)+"\n")
        archive = output / f"{target}-original-{sha}.tar.gz"
        # Save the public source snapshot without extracting or executing it.
        with get(f"https://codeload.github.com/{repo}/tar.gz/{sha}",60) as response, archive.open("wb") as f:
            while chunk := response.read(1024*1024):
                f.write(chunk)
        attempt.update(status="snapshot_only",archive=archive.name,tree=commit.get("tree",{}).get("sha"),
                       bytes=archive.stat().st_size,sha256=hashlib.file_digest(archive.open("rb"),"sha256").hexdigest())
    except Exception as exc:
        attempt.update(status="failed",detail=str(exc))
    return attempt
try:
    save()
    if target == "core":
        scan_indexed_events()
        scan_software_heritage()
        if not candidates():
            # 854619ce (2026-03-31 14:22 UTC) first configures abgox/Scoop@abyss;
            # 54e7da12 (2026-04-06 02:35 UTC) references its renamed repository.
            # Search the original name and stable repository ID across that period.
            for date in ("2026-03-31", "2026-03-30", "2026-03-29", "2026-04-06", "2026-04-05", "2026-04-04", "2026-04-03", "2026-04-02", "2026-04-01", "2026-05-19", "2026-09-30"):
                scan_day("data.gharchive.org", date)
                if candidates():
                    break
    else:
        scan_day("data.gharchive.org", day)
        if not candidates() and day >= "2026-09-06":
            scan_day("gharchive.open-digger.net", day)
    shas = candidates()
    print("ABYSS_CANDIDATES " + json.dumps(shas),flush=True)
    if not shas:
        report["status"] = "no_abyss_sha_in_scanned_archives"
    else:
        # Try newest recorded head first, and then prior original branch commits.
        # A prior successful commit is explicitly labelled older; it is not
        # represented as the latest version.
        for sha, field, timestamp in shas:
            for repo in (upstream, *repo_aliases):
                attempt = recover_git(sha, repo)
                report["attempts"].append(attempt)
                print("RECOVERY_ATTEMPT " + json.dumps(attempt),flush=True)
                save()
                if attempt["status"] == "full_history":
                    report["status"] = "full_history"
                    report["recovered"] = attempt
                    report["latest_observed_candidate"] = shas[0][0]
                    break
            if report["status"] == "full_history":
                break
        if report["status"] != "full_history":
            for sha, field, timestamp in shas:
                attempt = recover_snapshot(sha,upstream)
                report["attempts"].append(attempt)
                print("RECOVERY_ATTEMPT " + json.dumps(attempt),flush=True)
                save()
                if attempt["status"] == "snapshot_only":
                    report["status"] = "snapshot_only"
                    report["recovered"] = attempt
                    break
        if report["status"] not in ("full_history","snapshot_only"):
            report["status"] = "sha_found_objects_not_recovered"
finally:
    save()
    print("FINAL_RECOVERY_REPORT " + json.dumps(report),flush=True)
