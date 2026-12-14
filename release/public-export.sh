#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Builds the clean copy for the public repository in <out> (new folder): tracked files only, without the
# working notes, reviews and submission drafts; runs the self-test there and prints the file list. Creates no repo.
# usage: sh release/public-export.sh <out>
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
[ $# -eq 1 ] || { echo "usage: sh release/public-export.sh <out>" >&2; exit 2; }
out=$1; [ ! -e "$out" ] || { echo "$out exists" >&2; exit 1; }
mkdir -p "$out"
(cd "$root" && git ls-files | grep -v -e '^NOTES\.md$' -e '^REVIEW-[^/]*\.md$' -e '^submissions/' -e '__pycache__' |
  tar -cf - -T -) | tar -xf - -C "$out"
left=$(cd "$out" && find . \( -name NOTES.md -o -name 'REVIEW-*.md' -o -name __pycache__ -o -path ./submissions \) -print)
[ -z "$left" ] || { echo "not public: $left" >&2; exit 1; }
sh "$out/tests/selftest.sh" > "$out.selftest.log" 2>&1 || { grep -v "^ok" "$out.selftest.log" >&2; echo "self-test failed in $out" >&2; exit 1; }
rm -f "$out.selftest.log"
find "$out" -name __pycache__ -prune -exec rm -rf {} +
(cd "$out" && find . -type f | sed 's|^\./||' | sort)
