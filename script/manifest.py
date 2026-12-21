#!/usr/bin/env python3
"""Sort, validate and index Margin/Abyss manifests without executing package scripts."""
import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUCKET = ROOT / "bucket"
ARCH = ("64bit", "32bit", "arm64")
ARCH_FIELDS = ("url", "hash", "extract_dir", "extract_to", "env_add_path",
               "bin", "shortcuts", "installer", "uninstaller")
TOP = ("$schema", "##", "_comment", "version", "description", "homepage", "license",
       "notes_cn", "notes", "depends", "suggest", "url", "hash", "architecture", "renamed", "extract_dir",
       "extract_to", "env_set", "env_add_path", "env_add_path_expand", "innosetup", "psmodule", "bin",
       "shortcuts", "link", "persist", "cleanup", "admin", "cookie", "pre_install", "installer", "post_install",
       "pre_uninstall", "uninstaller", "post_uninstall", "checkver", "autoupdate")
CHECKVER = ("github", "url", "jsonpath", "jp", "xpath", "script", "regex", "re",
            "replace", "reverse", "useragent")
AUTO = ("architecture", "url", "hash", "extract_dir", "extract_to",
        "env_add_path", "bin", "shortcuts")


def unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate JSON key: {key}")
        result[key] = value
    return result


def reject_constant(value):
    raise ValueError(f"Invalid JSON constant: {value}")


def load(path):
    value = json.loads(path.read_text(encoding="utf-8-sig"),
                       object_pairs_hook=unique_pairs, parse_constant=reject_constant)
    if not isinstance(value, dict):
        raise ValueError("Manifest must be a JSON object")
    return value


def ordered(value, keys):
    if not isinstance(value, dict):
        return value
    return {key: value[key] for key in (*keys, *value) if key in value}


def architecture(value):
    if not isinstance(value, dict):
        return value
    return {key: ordered(item, ARCH_FIELDS)
            for key, item in ordered(value, ARCH).items()}


def normalize(manifest):
    value = ordered(manifest, TOP)
    if "license" in value:
        value["license"] = ordered(value["license"], ("identifier", "url"))
    if "architecture" in value:
        value["architecture"] = architecture(value["architecture"])
    if "checkver" in value:
        value["checkver"] = ordered(value["checkver"], CHECKVER)
    if isinstance(value.get("autoupdate"), dict):
        value["autoupdate"] = ordered(value["autoupdate"], AUTO)
        if "architecture" in value["autoupdate"]:
            value["autoupdate"]["architecture"] = architecture(value["autoupdate"]["architecture"])
    return value


def render(value):
    return json.dumps(value, ensure_ascii=False, indent=4, allow_nan=False) + "\n"


def all_manifests():
    return sorted(BUCKET.rglob("*.json"), key=lambda p: p.as_posix().casefold())


def sort_manifests(check_only=False):
    pending = []
    # Parse all files before writing any; do not execute manifest scripts.
    for path in all_manifests():
        original = load(path)
        normalized = render(normalize(original))
        if json.loads(normalized) != original:
            raise ValueError(f"Refusing to change manifest data: {path}")
        if path.read_text(encoding="utf-8") != normalized:
            pending.append((path, normalized))
    for path, content in pending:
        print(path.relative_to(ROOT))
        if not check_only:
            path.write_text(content, encoding="utf-8", newline="\n")
    print(f"{len(pending)} manifest(s) {'need formatting' if check_only else 'formatted'}.")
    return int(check_only and bool(pending))


def tags(manifest):
    result = []
    if manifest.get("persist"):
        result.append("Persist")
    if manifest.get("link"):
        result.append("Link")
    if manifest.get("psmodule"):
        result.append("PSModule")
    if not manifest.get("autoupdate") and manifest.get("version") != "nightly":
        result.append("NoUpdate")
    return result


def make_index(output):
    items = []
    for path in all_manifests():
        m = load(path)
        version = m.get("version")
        items.append({
            "id": path.stem,
            "version": version,
            "homepage": m.get("homepage"),
            "description": m.get("description"),
            "status": version if version in ("pending", "renamed", "deprecated", "virtual") else "active",
            "tags": tags(m),
            "architectures": list(m.get("architecture") or {}),
        })
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(render({"count": len(items), "manifests": items}),
                      encoding="utf-8", newline="\n")


def cell(value):
    return str(value).replace("|", r"\|").replace("\r", " ").replace("\n", " ")


def report(summary):
    from jsonschema.validators import validator_for
    validators = []
    for lang in ("en-US", "zh-CN"):
        schema = load(ROOT / "schema" / f"scoop-manifest.{lang}.json")
        validator_cls = validator_for(schema)
        validator_cls.check_schema(schema)
        validators.append((lang, validator_cls(schema)))
    lines = ["## Manifest checks", "",
             "| Manifest | Version | Architectures | Persistence | Schema | Formatting |",
             "| --- | --- | --- | --- | --- | --- |"]
    errors = []
    for path in all_manifests():
        name = path.relative_to(ROOT).as_posix()
        try:
            m = load(path)
            issues = [(lang, issue) for lang, validator in validators for issue in validator.iter_errors(m)]
            for lang, issue in issues:
                errors.append(f"{name} [{lang}]: {issue.json_path}: {issue.message}")
            fmt = "OK" if path.read_text(encoding="utf-8") == render(normalize(m)) else "Will normalize"
            row = (name, m.get("version", ""), ", ".join(m.get("architecture") or {}) or "Default",
                   " + ".join(k for k in ("persist", "link") if m.get(k)) or "No",
                   "FAIL" if issues else "OK", fmt)
        except (ValueError, OSError, TypeError) as error:
            errors.append(f"{name}: {error}")
            row = (name, "", "", "", "FAIL", "")
        lines.append("| " + " | ".join(map(cell, row)) + " |")
    lines.extend(("", "Formatting is advisory; maintenance normalizes the default branch."))
    if errors:
        lines.extend(("", "### Validation errors", ""))
        lines.extend("- " + cell(error) for error in errors)
    result = "\n".join(lines) + "\n"
    print(result)
    if summary:
        with summary.open("a", encoding="utf-8") as handle:
            handle.write(result)
    return int(bool(errors))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="command", required=True)
    sort = subs.add_parser("sort")
    sort.add_argument("--check", action="store_true")
    index = subs.add_parser("index")
    index.add_argument("--output", required=True, type=Path)
    check = subs.add_parser("check")
    check.add_argument("--summary", type=Path)
    args = parser.parse_args()
    if args.command == "sort":
        return sort_manifests(args.check)
    if args.command == "index":
        make_index(args.output)
        return 0
    return report(args.summary)


if __name__ == "__main__":
    sys.exit(main())
