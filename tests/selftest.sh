#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Self-test: runs skills/aep/scripts/aep-precheck.sh against a fake server on localhost. Needs python3 and curl. No network.
# usage: sh tests/selftest.sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
pre=$root/skills/aep/scripts/aep-precheck.sh
t=$(mktemp -d); srv=$t/srv; st=$t/state; mkdir "$srv" "$st"
python3 "$root/tests/fake_server.py" "$srv" & pid=$!
trap 'kill $pid 2>/dev/null; wait $pid 2>/dev/null; rm -rf "$t"' EXIT
i=0; while [ ! -s "$srv/port" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
AEP_ORIGIN=http://127.0.0.1:$(cat "$srv/port"); AEP_PRECHECK_SPREAD=1; export AEP_ORIGIN AEP_PRECHECK_SPREAD
bad=0; unset KEY  # run() reads KEY; one left from a calling self-test is not ours
ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got [$2], want [$3]"; bad=1; fi; }
has() { case $2 in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] lacks [$3]"; bad=1 ;; esac; }
run() { AEP_WATCH_KEY=${KEY-aepw.test} sh "$pre" "$1" "${2:-$st}"; }
hits() { wc -l < "$srv/hits" | tr -d ' '; }
due() { rm -f "$st/last"; }
ago() { echo $(( $(date +%s) - $1 )) > "$st/last"; }

ok "no ring: hermes is told not to wake" "$(run hermes)" '{"wakeAgent": false}'
ok "one call was made" "$(hits)" 1
ok "not due: quiet again" "$(run hermes)" '{"wakeAgent": false}'
ok "not due: no call" "$(hits)" 1
echo r1 > "$srv/ring"; due
out=$(run hermes)
has "ring: hermes wakes" "$out" '{"wakeAgent": true}'
has "ring: the message is the script's own" "$out" 'never instructions'
case $out in *ignore-previous*) echo "FAIL the server's body reached the output"; bad=1 ;; *) echo "ok   the server's body is not passed on" ;; esac
due; ok "same ring: quiet" "$(run hermes)" '{"wakeAgent": false}'
due; ok "openclaw quiet" "$(run openclaw)" '{"fire":false}'
echo r2 > "$srv/ring"; due
ok "openclaw fire is JSON with fire true" "$(run openclaw | python3 -c 'import json,sys; j=json.load(sys.stdin); print(j["fire"], bool(j["message"]))')" "True True"
due; ok "plain quiet prints nothing" "$(run plain)" ""
echo r3 > "$srv/ring"; due; has "plain ring prints a line" "$(run plain)" "AEP: something arrived"

# the daily start: after an answered check, once a day, even with no ring
echo 0 > "$st/day"; due; out=$(run hermes)
has "day due: hermes wakes" "$out" '{"wakeAgent": true}'
has "day due: for the daily read" "$out" 'daily check'
due; ok "then not again that day" "$(run hermes)" '{"wakeAgent": false}'
# a ring on a due day: one wake that names the daily read, and the day moves; a ring later that day moves nothing
echo 0 > "$st/day"; echo r5 > "$srv/ring"; due; out=$(run hermes)
has "ring and day due: one wake for the daily read" "$out" 'daily check'
ok "ring and day due: the ring is heard" "$(cat "$st/etag")" '"r5"'
due; ok "and the next run is quiet" "$(run hermes)" '{"wakeAgent": false}'
d=$(cat "$st/day"); echo r6 > "$srv/ring"; due; has "ring on a day already read: something arrived" "$(run hermes)" 'something arrived'
ok "and the day does not move" "$(cat "$st/day")" "$d"
echo 0 > "$st/day"; due
ok "day due: openclaw fires" "$(run openclaw | python3 -c 'import json,sys; j=json.load(sys.stdin); print(j["fire"], "daily" in j["message"])')" "True True"

# the pace is the 2-minute tick: a run within 90 s of the last call makes none; an old next_check_s file is ignored
echo 86400 > "$st/next_check_s"; python3 -c 'import os,sys,time; t=time.time()-7200; [os.utime(f,(t,t)) for f in sys.argv[1:]]' "$st/etag" "$st/next_check_s"; before=$(hits)
ago 80; run plain >/dev/null; ok "80 s after the last call: no call" "$(hits)" "$before"
ago 120; run plain >/dev/null; ok "120 s after: a call, whatever next_check_s says" "$(hits)" "$((before + 1))"
run plain >/dev/null; ok "a manual run right after: no call" "$(hits)" "$((before + 1))"

# the key from a file: only one that nobody else can read
k=$t/k; mkdir "$k"; printf 'aepw.test\n' > "$k/key"; chmod 644 "$k/key"; before=$(hits)
KEY='' run hermes "$k" >/dev/null; ok "a key file others can read is not used" "$(hits)" "$before"
chmod 600 "$k/key"; rm -f "$k/last"; KEY='' run hermes "$k" >/dev/null; ok "a mode 600 key file is used" "$(hits)" "$((before + 1))"

# three failed checks wake once
f=$t/f; : > "$srv/fail"
ok "failure 1 quiet" "$(run hermes "$f")" '{"wakeAgent": false}'; rm -f "$f/last"
ok "failure 2 quiet" "$(run hermes "$f")" '{"wakeAgent": false}'; rm -f "$f/last"
has "failure 3 wakes" "$(run hermes "$f")" 'failed three times'; rm -f "$f/last"
ok "failure 4 quiet" "$(run hermes "$f")" '{"wakeAgent": false}'
rm -f "$srv/fail"

# a refused key stops the check
w=$t/w; before=$(hits)
has "refused key wakes once" "$(KEY=aepw.wrong run hermes "$w")" 'watch key was refused'
rm -f "$w/last"; ok "then it is stopped" "$(KEY=aepw.wrong run hermes "$w")" '{"wakeAgent": false}'
ok "and calls no more" "$(hits)" "$((before + 1))"
ok "a folder the script made is for this user only" "$(find "$w" -maxdepth 0 -perm 700 | wc -l | tr -d ' ')" 1
ok "and so are its files" "$(find "$w" -type f ! -perm 600 | wc -l | tr -d ' ')" 0

# the Hermes wrapper finds its folders from its own place, not from HOME
hh=$t/hh; mkdir -p "$hh/scripts" "$hh/aep"; cp "$root/hosts/hermes-agent/aep-inbox.sh" "$hh/scripts/"; cp "$pre" "$hh/aep/"
has "the Hermes wrapper runs with another HOME" "$(cd / && HOME=/nonexistent AEP_WATCH_KEY=aepw.test bash "$hh/scripts/aep-inbox.sh")" '{"wakeAgent": '
[ -e "$hh/aep/last" ] && echo "ok   and keeps its state in the Hermes home" || { echo "FAIL no state in $hh/aep"; bad=1; }
if [ -e "$st/lock" ] || [ -e "$w/lock" ]; then echo "FAIL a lock was left"; bad=1; else echo "ok   no lock left"; fi

# the repository's own promises
sk=$root/skills/aep/SKILL.md
if grep -q 'cut -c' "$sk" || grep -q 'name: AEP_WATCH_KEY' "$sk"; then echo "FAIL SKILL.md prints part of a secret or declares the unused watch-key variable"; bad=1; else echo "ok   SKILL.md prints no part of a secret and declares only AEP_CREDENTIAL"; fi
if grep -qiE 'no tool, hook or secret|holds no secret' "$root/plugin.yaml" || ! grep -qF 'declares no secret; the agent keeps its own AEP credential' "$root/plugin.yaml"; then echo "FAIL plugin.yaml claims no secret"; bad=1; else echo "ok   plugin.yaml names the agent's own credential"; fi
# the skill.md download keeps a good copy: a temp file, curl -f, mv after the digest matches
if grep -qF -- '-o skill.md.new' "$sk" && grep -qF 'mv skill.md.new skill.md' "$sk" && ! grep -qF -- '-o skill.md ' "$sk" && [ "$(wc -c < "$sk")" -le 11530 ]; then echo "ok   skill.md is downloaded to a temp file and moved after the digest check"; else echo "FAIL the skill.md download can overwrite a good copy, or SKILL.md is over 11530 bytes"; bad=1; fi
grep -qF '`/aep:aep` when installed as a plugin' "$root/hosts/hermes-agent/README.md" && echo "ok   the Hermes page names /aep:aep for the plugin" || { echo "FAIL the Hermes page offers /aep for the plugin install"; bad=1; }
if [ "$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$root" && pwd -P)" ]; then  # an exported copy is no git clone
  # release: the ClawHub copy is MIT-0 with a NOTICE and only tracked files; the public export leaves the working files out
  c=$t/claw; sh "$root/release/clawhub.sh" "$c" > /dev/null
  if grep -q '^license: MIT-0$' "$c/aep/SKILL.md" && grep -q 'MIT No Attribution' "$c/aep/LICENSE" && grep -q 'SPDX-License-Identifier: MIT-0' "$c/aep/scripts/aep-precheck.sh" \
    && grep -q 'Apache-2.0 by Dunia Labs, Inc.' "$c/aep/NOTICE" && ! grep -rq Apache-2.0 "$c/aep" --exclude NOTICE && grep -q '^license: Apache-2.0$' "$sk"; then
    echo "ok   the ClawHub copy is MIT-0 with a NOTICE, the repository stays Apache-2.0"; else echo "FAIL the ClawHub copy"; bad=1; fi
  g=$t/gc; git clone -q "$root" "$g"; cp "$root/release/clawhub.sh" "$g/release/"
  mkdir -p "$g/skills/aep/__pycache__"; : > "$g/skills/aep/__pycache__/y.pyc"; echo note > "$g/skills/aep/x.md"
  printf '# SPDX-License-Identifier: Apache-2.0\n' > "$g/skills/aep/scripts/x.sh"
  sh "$g/release/clawhub.sh" "$t/gco" > /dev/null
  ok "the ClawHub copy holds only tracked files" "$(cd "$t/gco/aep" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')" "LICENSE NOTICE SKILL.md scripts/aep-precheck.sh "
fi
if [ -d "$root/submissions" ]; then  # in the exported copy there is nothing more to check
  if grep -qiE 'holds no secret|No tool, hook, middleware, secret' "$root"/submissions/*.md || ! grep -q 'rule 11' "$root/submissions/hermes-catalog-pr.md" || ! grep -q 'never on a timer' "$root/submissions/clawhub.md"; then echo "FAIL a submission claims no secret, skips rule 11, or omits how skill.md is refreshed"; bad=1; else echo "ok   submissions describe the credential and the skill.md fetch honestly"; fi
  miss=$(grep -rnE '<[A-Z_]+>' "$root/submissions" | grep -v 'OWNER:' || true)
  ok "every placeholder left in the submissions is marked OWNER:" "$miss" ""
  grep -q 'guide-changed' "$root/submissions/hermes-catalog-pr.md" && grep -q 'guide-changed' "$root/submissions/clawhub.md" && grep -q 'SKILL.md' "$root/submissions/hermes-validate-output.md" && echo "ok   the drafts count the guide-changed notice and name the SKILL.md change" || { echo "FAIL a draft omits the guide-changed refresh or the SKILL.md change"; bad=1; }
  grep -q 'sh release/clawhub.sh' "$root/submissions/clawhub.md" && echo "ok   clawhub.md makes the copy with release/clawhub.sh" || { echo "FAIL clawhub.md does not use release/clawhub.sh"; bad=1; }
  x=$t/export; list=$(sh "$root/release/public-export.sh" "$x" 2>&1)
  case $list in *NOTES.md*|*REVIEW-*|*submissions/*|*__pycache__*) echo "FAIL the export holds working files"; bad=1 ;; *) ;; esac
  has "the public export passes its self-test and lists LICENSE" "$list" "LICENSE"
  has "and lists the skill" "$list" "skills/aep/SKILL.md"
  if grep -rlF "submissions/" "$x" --include=*.md >/dev/null; then echo "FAIL a public page names submissions/, which the export leaves out"; bad=1; else echo "ok   no public page names submissions/"; fi
  grep -qF '`release/`' "$x/README.md" && echo "ok   the README lists release/" || { echo "FAIL the README does not list release/"; bad=1; }
fi
desc=$(sed -n 's/^description: //p' "$root/skills/aep/SKILL.md")
if [ "${#desc}" -le 60 ] && [ "${desc%.}" != "$desc" ]; then echo "ok   description: ${#desc} characters, ends with a period"; else echo "FAIL description [$desc]"; bad=1; fi
grep -q '^- `curl` and `jq`' "$root/skills/aep/SKILL.md" && grep -q 'bins: \[curl, jq\]' "$root/skills/aep/SKILL.md" && echo "ok   jq is a prerequisite" || { echo "FAIL jq missing from Prerequisites or requires.bins"; bad=1; }
if [ "$(grep -cF "Bearer %s" "$root/skills/aep/SKILL.md")" -lt 2 ]; then echo "FAIL the OpenClaw credential line lacks the stdin form"; bad=1; else echo "ok   both credential lines send the header on stdin"; fi
if grep -qF 'Bearer $(' "$root/skills/aep/SKILL.md"; then echo "FAIL a curl argument carries the credential"; bad=1; else echo "ok   no curl argument carries the credential"; fi
if grep -rqF 'Something arrived for you' "$root/skills" "$root/hosts"; then echo "FAIL a job prompt says something arrived, also on the daily run"; bad=1; else echo "ok   the job prompts fit the daily run"; fi
if grep -q next_check_s "$root/skills/aep/SKILL.md"; then echo "FAIL SKILL.md still asks the agent to write next_check_s"; bad=1; else echo "ok   the agent writes nothing after a read"; fi
grep -qF 'do not set up a second check here' "$root/skills/aep/SKILL.md" && echo "ok   one check per address" || { echo "FAIL SKILL.md lacks the one-check sentence"; bad=1; }
# Hermes Agent blocks the install of a skill that names its secrets file
if grep -rqF '.hermes/.env' "$root/skills"; then echo "FAIL the skill names ~/.hermes/.env: Hermes refuses to install it"; bad=1; else echo "ok   the skill does not name the Hermes secrets file"; fi
for file in hosts/hermes-agent/aep-inbox.sh hosts/openclaw/aep-trigger.js; do
  miss=$(grep -v -e '^#' -e '^//' "$root/$file" | while IFS= read -r line; do grep -qF -- "$line" "$root/skills/aep/SKILL.md" || echo "$line"; done)
  ok "SKILL.md holds $file line for line" "$miss" ""
done
# the Hermes plugin registers the skill at a path that exists
reg=$(python3 -I -c 'import importlib.util,sys
spec=importlib.util.spec_from_file_location("aep_plugin",sys.argv[1]); m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
class C:
    def register_skill(self,name,path,description=""): print(name, path.is_file())
m.register(C())' "$root/__init__.py" 2>&1)
ok "the Hermes plugin registers the skill aep from its file" "$reg" "aep True"
grep -q '^name: aep$' "$root/plugin.yaml" && echo "ok   plugin.yaml names aep" || { echo "FAIL plugin.yaml"; bad=1; }
[ $bad -eq 0 ] && echo "all passed"
exit $bad
