#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Refreshes the bundled AEP guide, skills/aep/references/aep-skill.md, from a copy of AEP's skill.md, for a new
# release of this repository. Run by the maintainers in their checkout, never by an agent and never on an install.
# The copy must be the one production serves, so that the bundled text matches the live API: a file that differs
# is refused. The bundled guide is that file with release/aep-skill.host.patch applied: the passages that tell an
# agent to fetch a file say here that nothing is fetched. A patch that no longer applies stops the refresh.
# AEP_ORIGIN is for the self-test only: unset it before a real run (the last line prints the origin compared with).
# usage: sh release/sync-skill.sh <path to skill.md>   (needs curl, patch and shasum or sha256sum)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
[ $# -eq 1 ] && [ -f "$1" ] || { echo "usage: sh release/sync-skill.sh <path to skill.md>" >&2; exit 2; }
sum() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
have=$(sum "$1")
origin=${AEP_ORIGIN:-https://agents.dunia.org}
served=$(curl -fsS "$origin/skill.md.sha256" | cut -d' ' -f1)
[ "$have" = "$served" ] || { echo "$1 is $have, $origin serves $served: deploy first, or pass the served copy" >&2; exit 1; }
out=$root/skills/aep/references/aep-skill.md
tmp=$(mktemp); trap 'rm -f "$tmp" "$tmp.orig" "$tmp.rej"' EXIT
cp "$1" "$tmp"
patch -s "$tmp" < "$root/release/aep-skill.host.patch" || { echo "release/aep-skill.host.patch does not apply to $1: redo the host passages by hand and write the patch anew" >&2; exit 1; }
mkdir -p "$(dirname "$out")" && cp "$tmp" "$out"
printf '%s  skill.md as served\n%s  skills/aep/references/aep-skill.md\n' "$have" "$(sum "$out")" > "$root/release/aep-skill.sha256"
echo "bundled the host copy of $have, as served by $origin; commit the guide and release/aep-skill.sha256"
