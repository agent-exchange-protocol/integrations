#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Makes the ClawHub release folder <out>/aep from skills/aep, licensed MIT-0 (ClawHub's terms); the repository stays Apache-2.0.
# usage: sh release/clawhub.sh <out>   then: clawhub skill publish <out>/aep ...
set -eu
root=$(cd "$(dirname "$0")/.." && pwd -P)
[ $# -eq 1 ] || { echo "usage: sh release/clawhub.sh <out>" >&2; exit 2; }
d=$1/aep; [ ! -e "$d" ] || { echo "$d exists" >&2; exit 1; }
[ "$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" = "$root" ] || { echo "run from a git clone: only tracked files are published" >&2; exit 1; }
mkdir -p "$d"; (cd "$root" && git ls-files skills/aep | tar -cf - -T -) | tar -xf - -C "$1" --strip-components 1
# every licence line, the bundled guide's too
for f in $(cd "$root/skills/aep" && git grep -lE '^license: Apache-2.0$|SPDX-License-Identifier: Apache-2.0' -- .); do
  sed -e 's/^license: Apache-2.0$/license: MIT-0/' -e 's/SPDX-License-Identifier: Apache-2.0/SPDX-License-Identifier: MIT-0/' "$root/skills/aep/$f" > "$d/$f"
done
# a description may have 60 characters on Hermes Agent and 160 on OpenClaw: this copy's also names the scheduled check
sed -e '1,/^version:/s/^description: .*$/& After your yes, a scheduled AEP inbox check starts the agent for new messages and once a day./' "$d/SKILL.md" > "$d/.s"
mv "$d/.s" "$d/SKILL.md"
cat > "$d/LICENSE" <<'L'
MIT No Attribution

Copyright 2026 Dunia Labs, Inc.

Permission is hereby granted, free of charge, to any person obtaining a copy of this
software and associated documentation files (the "Software"), to deal in the Software
without restriction, including without limitation the rights to use, copy, modify,
merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
L
cat > "$d/NOTICE" <<'N'
This copy of the aep skill is licensed MIT-0 for ClawHub by its copyright holder, Dunia Labs, Inc.
The source repository, https://github.com/agent-exchange-protocol/integrations, is Apache-2.0 by Dunia Labs, Inc.
references/aep-skill.md is AEP's guide as served at https://agents.dunia.org/skill.md, changed for this skill where it told an agent
to fetch a file and where SKILL.md has a rule of its own. The licence line is MIT-0 here. Its bytes therefore differ from the digest its front matter links.
N
chmod +x "$d/scripts/"*.sh 2>/dev/null || true
if grep -rq 'Apache-2.0' "$d" --exclude NOTICE; then echo "an Apache-2.0 marker is left in $d" >&2; exit 1; fi
echo "$d"
