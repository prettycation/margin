"""Compare active Scoop IDs without extracting or executing Abyss files."""
import json
import os
import subprocess
import sys
import tarfile
from pathlib import Path, PurePosixPath
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[1]


def all_manifests():
    return sorted((ROOT / "bucket").rglob("*.json"), key=lambda p: p.as_posix().casefold())


def compare(archive, local):
    ids = {}
    with tarfile.open(archive, "r:gz") as source:
        for member in source:
            path = PurePosixPath(member.name)
            if (member.isfile() and len(path.parts) >= 3 and path.parts[1] == "bucket"
                    and path.suffix.casefold() == ".json" and ".." not in path.parts):
                ids[path.stem.casefold()] = PurePosixPath(*path.parts[1:]).as_posix()
    if not ids:
        raise ValueError("No active Abyss manifests found")
    matches = {p.relative_to(ROOT).as_posix(): ids[p.stem.casefold()]
               for p in local if p.stem.casefold() in ids}
    print(f"Compared {len(local)} Margin manifests with {len(ids)} Abyss IDs.")
    return matches


def check(archive):
    try:
        matches = compare(archive, all_manifests())
    except (tarfile.TarError, OSError, EOFError, ValueError) as error:
        report = f"Abyss comparison incomplete. {error}"
        print(f"::warning::{report}")
        failed = os.getenv("GITHUB_EVENT_NAME") == "schedule"
    else:
        failed = False
        report = f"Matching manifest IDs: {len(matches)}."
        if matches:
            report += "\n\n" + "\n".join(f"- `{Path(p).stem}`" for p in matches)
            print(f"::warning::{len(matches)} matching Abyss IDs. See job summary.")
            if os.getenv("GITHUB_OUTPUT"):
                with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
                    print("matches=" + json.dumps(matches), file=output)
    print(report)
    if os.getenv("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as summary:
            summary.write(f"\n## Abyss overlap check\n\n{report}\n")
    return int(failed)


def report_issues(matches):
    repo = os.environ["GITHUB_REPOSITORY"]
    endpoint = f"repos/{repo}/issues"
    # Closed reviews count as handled. Renaming an issue keeps the marker intact.
    history = subprocess.check_output([
        "gh", "api", "--paginate", endpoint + "?state=all&per_page=100",
        "--jq", '.[] | select(.pull_request == null and .user.login == "github-actions[bot]") | .body',
    ], text=True)
    for local, upstream in matches.items():
        name = Path(local).stem
        marker = f"<!-- margin-abyss:{name.casefold()} -->"
        if marker in history:
            print(f"Already reviewed or pending: {name}")
            continue
        body = f"""{marker}
[Margin](https://github.com/{repo}/blob/{os.environ['GITHUB_SHA']}/{quote(local)}) and [Abyss](https://gitlab.com/abgox/abyss/-/blob/main/{quote(upstream)}) publish the same Scoop ID.

- [ ] Compare publisher, release channel, architecture and installer behavior.
- [ ] Check persist, links and uninstall hooks before migrating existing users.
- [ ] Decide whether to retain the variant or provide a migration path before retirement.

Scoop keeps the original bucket for installed apps. Removing this manifest will not switch users to Abyss."""
        subprocess.run(["gh", "api", endpoint, "-f", f"title={name}: Review Abyss overlap",
                        "-f", f"body={body}"], check=True, stdout=subprocess.DEVNULL)
        history += marker


if __name__ == "__main__":
    if sys.argv[1] == "--report":
        if os.environ["GITHUB_EVENT_NAME"] != "schedule":
            sys.exit("Issue creation is restricted to scheduled checks")
        report_issues(json.loads(os.environ["MATCHES"]))
    else:
        sys.exit(check(sys.argv[1]))
