#!/usr/bin/env python3
"""Compute Picnic's next semantic version from conventional commits.

The base is the highest `vX.Y.Z` tag reachable from HEAD. The commits after it decide the bump:
a breaking change (`type!:` or a `BREAKING CHANGE:` footer) is major, any `feat` is minor and
anything else is patch. If HEAD already carries a `vX.Y.Z` tag (a re-run), that version is reused
and the notes cover the range from the tag before it. With no tag at all, the VERSION file is
used as is.

Usage:
  scripts/next-version.py [--notes FILE] [--github-output] [--rev REV]

Prints the version on stdout. `--notes` writes the grouped markdown changelog to FILE.
`--github-output` appends version, tag, previous_tag, bump and already_tagged to $GITHUB_OUTPUT.
No dependencies beyond Python 3 and git.
"""

import argparse
import os
import re
import subprocess
import sys

TAG_RE = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")
SUBJECT_RE = re.compile(r"^(?P<type>[A-Za-z]+)(?:\((?P<scope>[^)]*)\))?(?P<bang>!)?:\s*(?P<desc>.+)$")
BREAKING_RE = re.compile(r"^BREAKING[ -]CHANGE:", re.MULTILINE)

SECTIONS = [
    ("feat", "✨ Features"),
    ("fix", "🐛 Fixes"),
    ("perf", "⚡ Performance"),
    ("other", "Other"),
]
SKIPPED_TYPES = {"ci", "chore", "docs"}


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True, encoding="utf-8").stdout


def parse_tag(name):
    match = TAG_RE.match(name.strip())
    return tuple(int(part) for part in match.groups()) if match else None


def version_tags(rev, points_at=False):
    flag = "--points-at" if points_at else "--merged"
    tags = [(parse_tag(name), name) for name in git("tag", flag, rev, "--list", "v*").split()]
    return sorted((tag for tag in tags if tag[0]), reverse=True)


def commits(range_spec):
    out = git("log", "--no-merges", "--format=%H%x1f%s%x1f%b%x1e", range_spec)
    result = []
    for record in out.split("\x1e"):
        record = record.strip("\n")
        if not record:
            continue
        sha, subject, body = (record.split("\x1f") + ["", ""])[:3]
        result.append((sha.strip(), subject.strip(), body))
    return result


def classify(subject, body):
    match = SUBJECT_RE.match(subject)
    if not match:
        return "other", None, subject, bool(BREAKING_RE.search(body))
    kind = match["type"].lower()
    breaking = bool(match["bang"]) or bool(BREAKING_RE.search(body))
    return kind, (match["scope"] or "").strip() or None, match["desc"].strip(), breaking


def bump(base, entries):
    major, minor, patch = base
    if any(entry[3] for entry in entries):
        return (major + 1, 0, 0), "major"
    if any(entry[0] == "feat" for entry in entries):
        return (major, minor + 1, 0), "minor"
    return (major, minor, patch + 1), "patch"


def notes_markdown(entries):
    groups = {key: [] for key, _ in SECTIONS}
    for kind, scope, desc, breaking in entries:
        if kind in SKIPPED_TYPES and not breaking:
            continue
        key = kind if kind in groups else "other"
        line = "- "
        if breaking:
            line += "**BREAKING** "
        if scope:
            line += f"**{scope}:** "
        line += desc
        if line not in groups[key]:
            groups[key].append(line)
    blocks = [f"### {title}\n" + "\n".join(groups[key]) for key, title in SECTIONS if groups[key]]
    return "\n\n".join(blocks) if blocks else "- Maintenance release (build, CI and documentation changes)."


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--notes", help="write the grouped markdown changelog to this file")
    parser.add_argument("--github-output", action="store_true", help="append outputs to $GITHUB_OUTPUT")
    parser.add_argument("--rev", default="HEAD", help="commit to version (default HEAD)")
    args = parser.parse_args()

    head_tags = version_tags(args.rev, points_at=True)
    already_tagged = bool(head_tags)
    if already_tagged:
        version = head_tags[0][0]
        older = [tag for tag in version_tags(args.rev) if tag[0] < version]
        previous = older[0][1] if older else None
        entries = [classify(s, b) for _, s, b in commits(f"{previous}..{args.rev}")] if previous else []
        kind = "existing"
    else:
        reachable = version_tags(args.rev)
        if reachable:
            previous = reachable[0][1]
            entries = [classify(s, b) for _, s, b in commits(f"{previous}..{args.rev}")]
            version, kind = bump(reachable[0][0], entries)
        else:
            root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "VERSION")
            with open(root, encoding="utf-8") as handle:
                version = parse_tag("v" + handle.read().strip())
            if not version:
                sys.exit("VERSION must contain X.Y.Z")
            previous, entries, kind = None, [], "baseline"

    text = ".".join(str(part) for part in version)
    notes = notes_markdown(entries) if entries else "- Initial versioned release."

    if args.notes:
        with open(args.notes, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(notes + "\n")

    if args.github_output:
        path = os.environ.get("GITHUB_OUTPUT")
        if not path:
            sys.exit("GITHUB_OUTPUT is not set")
        with open(path, "a", encoding="utf-8", newline="\n") as handle:
            handle.write(f"version={text}\n")
            handle.write(f"tag=v{text}\n")
            handle.write(f"previous_tag={previous or ''}\n")
            handle.write(f"bump={kind}\n")
            handle.write(f"already_tagged={'true' if already_tagged else 'false'}\n")

    print(f"{text} ({kind}, since {previous or 'nothing'}, {len(entries)} commits)", file=sys.stderr)
    print(text)


if __name__ == "__main__":
    main()
