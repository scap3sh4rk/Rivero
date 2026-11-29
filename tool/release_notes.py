#!/usr/bin/env python3
"""Fills .github/release-notes.md with what changed since the last release.

What's new = the subjects of this release's feat/fix commits (since the
previous v* tag), as plain sentences: "feat(cards): a card's bill is its
statement" -> "A card's bill is its statement". Used by the Release workflow;
run locally to preview: python3 tool/release_notes.py /tmp/notes.md
"""
import re
import subprocess
import sys


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True).stdout.strip()


def main(out):
    prev = git("describe", "--tags", "--abbrev=0", "--match", "v*", "HEAD^")
    span = f"{prev}..HEAD" if prev else "HEAD"
    bullets = []
    for subject in git("log", "--no-merges", "--format=%s", span).splitlines():
        m = re.match(r"^(feat|fix)(\([^)]*\))?!?:\s*(.+)$", subject)
        if not m:
            continue  # chore, docs, ci, test: not for users
        text = m.group(3).strip()
        text = text[0].upper() + text[1:]
        if text not in bullets:
            bullets.append(text)
    whats_new = "\n".join(f"- {b}" for b in bullets) or "- Fixes and polish."
    with open(".github/release-notes.md", encoding="utf-8") as f:
        notes = f.read()
    with open(out, "w", encoding="utf-8") as f:
        f.write(notes.replace("<!-- WHATS_NEW -->", whats_new))


if __name__ == "__main__":
    main(sys.argv[1])
