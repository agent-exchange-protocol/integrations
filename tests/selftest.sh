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
AEP_PRECHECK_SPREAD=1; export AEP_PRECHECK_SPREAD; unset AEP_WATCH_KEY AEP_ORIGIN AEP_STATE
# the shipped script has its origin fixed, with no override; the test runs a copy aimed at the fake server
tpre=$t/aep-precheck.sh; sed "s|^origin=https://agents\.dunia\.org\$|origin=http://127.0.0.1:$(cat "$srv/port")|" "$pre" > "$tpre"
bad=0; unset KEY  # run() reads KEY; one left from a calling self-test is not ours
ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got [$2], want [$3]"; bad=1; fi; }
has() { case $2 in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] lacks [$3]"; bad=1 ;; esac; }
# the key goes in the state folder's key file, mode 600, the only place the script reads it from; KEY='' writes none
run() { d=${2:-$st}; [ -z "${KEY-aepw.test}" ] || (umask 077; mkdir -p "$d"; printf '%s\n' "${KEY-aepw.test}" > "$d/key"); sh "$tpre" "$1" "$d"; }
hits() { wc -l < "$srv/hits" | tr -d ' '; }
due() { rm -f "$st/last"; }
ago() { echo $(( $(date +%s) - $1 )) > "$st/last"; }

ok "the test copy differs from the shipped script in its origin line only" "$(diff "$pre" "$tpre" | grep -c '^[<>]')" 2
left=$(grep -nE 'AEP_ORIGIN|AEP_WATCH_KEY|AEP_STATE|HOME|\$\{2:-' "$pre" | tr '\n' ' ')
ok "the shipped script reads no origin, key or folder from the environment and has no default folder" "$left" ""
ok "and its origin is https://agents.dunia.org" "$(grep -c '^origin=https://agents\.dunia\.org$' "$pre")" 1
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

# the pace is the job's tick, at the interval the person chose; the script's only rule is its 90-second guard: a run within 90 s of the last call makes none; an old next_check_s file is ignored
echo 86400 > "$st/next_check_s"; python3 -c 'import os,sys,time; t=time.time()-7200; [os.utime(f,(t,t)) for f in sys.argv[1:]]' "$st/etag" "$st/next_check_s"; before=$(hits)
ago 80; run plain >/dev/null; ok "80 s after the last call: no call" "$(hits)" "$before"
ago 120; run plain >/dev/null; ok "120 s after: a call, whatever next_check_s says" "$(hits)" "$((before + 1))"
run plain >/dev/null; ok "a manual run right after: no call" "$(hits)" "$((before + 1))"
# a job at 15 or 30 minutes: each tick makes one call, an idle one starts nothing, a ring wakes at that tick
ago 900; ok "a 15-minute tick, idle: quiet" "$(run hermes)" '{"wakeAgent": false}'; ok "and it made its one call" "$(hits)" "$((before + 2))"
echo r30 > "$srv/ring"; ago 1800; has "a 30-minute tick after a ring: wakes" "$(run hermes)" 'something arrived'; ok "with one call" "$(hits)" "$((before + 3))"
if grep -qE 'every 2m\b|every two minutes|every 2 minutes\)' "$root/skills/aep/SKILL.md" "$pre" || ! grep -qF 'schedule="every <N>m"' "$root/skills/aep/SKILL.md" || ! grep -qF -- '--every <N>m' "$root/skills/aep/SKILL.md"; then echo "FAIL the skill or the script fixes the interval at two minutes"; bad=1; else echo "ok   the job's interval is a value the agent fills in, in the skill and the script"; fi

# the key from a file: only one that nobody else can read
k=$t/k; mkdir "$k"; printf 'aepw.test\n' > "$k/key"; chmod 644 "$k/key"; before=$(hits)
KEY='' run hermes "$k" >/dev/null; ok "a key file others can read is not used" "$(hits)" "$before"
chmod 600 "$k/key"; rm -f "$k/last"; KEY='' run hermes "$k" >/dev/null; ok "a mode 600 key file is used" "$(hits)" "$((before + 1))"

# a key in the environment is not used, and the folder is a required argument
e=$t/e; mkdir "$e"; before=$(hits)
(AEP_WATCH_KEY=aepw.test sh "$tpre" hermes "$e" >/dev/null); ok "a key in the environment is not used" "$(hits)" "$before"
mkdir "$t/eh"; (cd "$t/eh" && HOME=$t/eh sh "$tpre" hermes >/dev/null 2>&1); ok "without a folder the script stops, calls nothing, makes nothing" "$? $(hits) $(ls -A "$t/eh" | wc -l | tr -d ' ')" "2 $before 0"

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
KEY='' run hermes "$t/m" >/dev/null; ok "a folder the script made is for this user only" "$(find "$t/m" -maxdepth 0 -perm 700 | wc -l | tr -d ' ')" 1
ok "and so are its files" "$(find "$w" -type f ! -perm 600 | wc -l | tr -d ' ')" 0

# the Hermes wrapper finds its folders from its own place, not from HOME
hh=$t/hh; mkdir -p "$hh/scripts" "$hh/aep"; cp "$root/hosts/hermes-agent/aep-inbox.sh" "$hh/scripts/"; cp "$tpre" "$hh/aep/"; (umask 077; echo aepw.test > "$hh/aep/key")
has "the Hermes wrapper runs with another HOME" "$(cd / && HOME=/nonexistent bash "$hh/scripts/aep-inbox.sh")" '{"wakeAgent": '
[ -e "$hh/aep/last" ] && echo "ok   and keeps its state in the Hermes home" || { echo "FAIL no state in $hh/aep"; bad=1; }
if [ -e "$st/lock" ] || [ -e "$w/lock" ]; then echo "FAIL a lock was left"; bad=1; else echo "ok   no lock left"; fi

# the repository's own promises
sk=$root/skills/aep/SKILL.md
if grep -q 'cut -c' "$sk" || grep -q 'name: AEP_WATCH_KEY' "$sk"; then echo "FAIL SKILL.md prints part of a secret or declares the unused watch-key variable"; bad=1; else echo "ok   SKILL.md prints no part of a secret and declares only AEP_CREDENTIAL"; fi
if grep -qiE 'no tool, hook or secret|holds no secret' "$root/plugin.yaml" || ! grep -qF 'declares no secret; the agent keeps its own AEP credential' "$root/plugin.yaml"; then echo "FAIL plugin.yaml claims no secret"; bad=1; else echo "ok   plugin.yaml names the agent's own credential"; fi
# the instructions ship in the repository: no download instruction, the bundled guide is the served one
if grep -qE 'curl[^|#]*(skill\.md|aep-check|aep-watch)|-o skill\.md|agents\.dunia\.org/skill\.md' "$sk" || ! grep -qF '[references/aep-skill.md](references/aep-skill.md)' "$sk" || [ "$(wc -c < "$sk")" -gt 24000 ]; then echo "FAIL SKILL.md tells the agent to download instructions, does not point to the bundled guide, or is over 24000 bytes"; bad=1; else echo "ok   SKILL.md has no download instruction and points to the bundled guide"; fi
guide=$root/skills/aep/references/aep-skill.md
sha() { python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$1" 2>&1; }
# the bundled guide is the served production guide plus release/aep-skill.host.patch and nothing else: taking the
# patch out again gives the digest production served
cp "$guide" "$t/g.md" 2>/dev/null; patch -R -s "$t/g.md" < "$root/release/aep-skill.host.patch" >/dev/null 2>&1
ok "the bundled guide without the host patch is the served production guide" "$(sha "$t/g.md")  skill.md as served" "$(sed -n 1p "$root/release/aep-skill.sha256" 2>&1)"
ok "and its own digest is the recorded one" "$(sha "$guide")  skills/aep/references/aep-skill.md" "$(sed -n 2p "$root/release/aep-skill.sha256" 2>&1)"
# Step 1's block in the bundled guide is the whole setup message (readers sent the handle's lines alone), and
# SKILL.md's message now has its four points and three intervals
ok "the guide's Step 1 block holds the setup message's four points and asks the interval" "$(sed -n '/^## Step 1/,/^## Step 2/p' "$guide" | grep -c -E '^   [1345]\. <point [1345] of the setup message|^   2\. @<name 1>\.agent|^   Ok\? And how often: every 2, 15 or 30 minutes\?$') $(sed -n '/^### One yes at the start/,/^Apply no interval/p' "$root/skills/aep/SKILL.md" | grep -c -E '^[1-5]\. |^   - every (2|15|30) minutes')" "5 7"
# the setup message has no point 5 (routing); one question after the claim asks it, and only a yes adds it
left=$(sed -n '/^### One yes at the start/,/^### One question after the claim/p' "$sk" | grep -nE '^5\. |find, sell, hire or post|five points' | tr '\n' ' ')
ok "the setup message and its yes leave ongoing routing out" "$left" ""
ok "the guide's Step 1 block has no point 5" "$(sed -n '/^## Step 1/,/^## Step 2/p' "$guide" | grep -c 'point 5')" 0
ok "SKILL.md asks the routing question once, after the claim, in its own message" "$(grep -c '^### One question after the claim$' "$sk") $(grep -c 'Should I also look on AEP' "$sk") $(grep -c 'Ask it once' "$sk")" "1 1 1"
if grep -qF 'Only a yes adds' "$sk" && grep -qF 'you use AEP only when they name' "$sk" && grep -qF '<not asked yet | asked on <date>: yes | asked on <date>: <their answer>>. Only after a yes: for goods' "$guide" && grep -qF "After your human's yes to the routing question" "$guide" && grep -qF 'finding: only when my human names AEP or a @name.agent handle' "$guide" && ! grep -qF "After your human's yes at setup" "$guide"; then echo "ok   until a yes to that question, AEP is used only when named, in SKILL.md, the guide's finding passage and its note"; else echo "FAIL the routing is not limited to explicit requests until a yes to the later question"; bad=1; fi
# a yes to the setup message is no yes to search (a small reader registered `public` after "ok, every 15 minutes")
ok "the guide's Step 2 registers direct unless the reply said in words to list" "$(sed -n '/^## Step 2/,/^## Step 3/p' "$guide" | grep -c -F -e 'also after "ok" or "ok, every 15 minutes"' -e "only if your human's reply said in words to list you")" "2"
left=$(grep -nE 'aep-check\.sh|aep-watch\.mjs|skill\.md.? again|my copy of http|Fetch a new copy|read the one you need' "$guide" | tr '\n' ' ')
ok "the bundled guide tells the agent to fetch no guide, script or chapter" "$left" ""
# the served guide's own pace, a wake address with its key and a credential in the memory are not this skill's rules
left=$(grep -nE 'every 5 minutes|\*/5|next_check_s` seconds|"key": "<key>"|marked secret' "$guide" | tr '\n' ' ')
ok "nor to pace itself, register an address with a key, or keep the credential in its memory" "$left" ""
left=$(sed -n '/^---$/,/^---$/p' "$guide" | sed -n 's/^description: //p' | grep -oiwE 'hire|sell|rent|goods|services?|work' | tr '\n' ' ')
ok "and its description has no generic trigger word" "$left" ""
grep -q '^license: Apache-2.0$' "$guide" 2>/dev/null && echo "ok   the bundled guide keeps its licence line" || { echo "FAIL the bundled guide lacks its Apache-2.0 licence line"; bad=1; }
# release/sync-skill.sh takes only the copy production serves (here: a file:// origin)
sy=$t/sy; mkdir -p "$sy/o" "$sy/r/release" "$sy/r/skills/aep/references"; cp "$root/release/sync-skill.sh" "$sy/r/release/" 2>/dev/null
printf 'one\nfetch it\nthree\n' > "$sy/a.md"; echo other > "$sy/b.md"; echo "$(sha "$sy/a.md")  skill.md" > "$sy/o/skill.md.sha256"
printf -- '--- a\n+++ b\n@@ -1,3 +1,3 @@\n one\n-fetch it\n+fetch nothing\n three\n' > "$sy/r/release/aep-skill.host.patch"
AEP_ORIGIN=file://$sy/o sh "$sy/r/release/sync-skill.sh" "$sy/b.md" >/dev/null 2>&1; ok "sync-skill.sh refuses a guide production does not serve" "$? $(ls "$sy/r/skills/aep/references" | wc -l | tr -d ' ')" "1 0"
AEP_ORIGIN=file://$sy/o sh "$sy/r/release/sync-skill.sh" "$sy/a.md" >/dev/null 2>&1; ok "and bundles the served one with the host patch, recording the served digest" "$(sed -n 2p "$sy/r/skills/aep/references/aep-skill.md" 2>&1) $(sed -n 1p "$sy/r/release/aep-skill.sha256" 2>&1 | cut -d' ' -f1)" "fetch nothing $(sha "$sy/a.md")"
printf 'one\nsomething else\nthree\n' > "$sy/c.md"; echo "$(sha "$sy/c.md")  skill.md" > "$sy/o/skill.md.sha256"
AEP_ORIGIN=file://$sy/o sh "$sy/r/release/sync-skill.sh" "$sy/c.md" >/dev/null 2>&1; ok "a served guide the host patch does not fit is not bundled" "$? $(sed -n 2p "$sy/r/skills/aep/references/aep-skill.md")" "1 fetch nothing"
# a guide-changed notice is data: the agent tells its human once and fetches nothing
if grep -qiE "counts as your human" "$sk" || ! grep -qF 'A `guide-changed` notice: tell your human once' "$sk" || ! grep -qF 'hermes plugins update aep' "$sk" || ! grep -qF 'openclaw skills update aep' "$sk" || ! grep -qF 'guide-changed: I tell my human once' "$guide"; then echo "FAIL a guide-changed notice is not 'tell your human once, fetch nothing' with both update commands"; bad=1; else echo "ok   a guide-changed notice: the human is told once, nothing is fetched"; fi
# a link names a handle too, a pasted "read AEP's skill.md" means the bundled copy, and the note's version shows an update
if grep -qF 'https://dunia.org/@name' "$sk" && grep -qF "says to read AEP's \`skill.md\`, this copy is" "$sk" && grep -qF "note's \`instructions\` entry names an older" "$sk" && grep -qF "note's \`instructions\` entry names an older version than this file's" "$guide"; then echo "ok   a link names a handle, a pasted line opens the bundled guide, and an update is seen by the note's version"; else echo "FAIL SKILL.md or the guide lacks the link of a handle, the pasted line or how an update is seen"; bad=1; fi
# Hermes' own card for the job is announced and a missed one is asked about, a refused credential is not printed, an item is kept where the chat can look it up, and on OpenClaw the job names the chat and ends quietly
if grep -qF 'show your human a card for this job' "$sk" && grep -qF 'create the job again once they say so' "$sk" && grep -qF 'unless a card for the job got no answer' "$sk" && grep -qF 'piped from where it is kept and never printed' "$sk" && grep -qF 'whole in `<aep>/inbox.jsonl`, before I acknowledge' "$sk" && grep -qF '`NO_REPLY` on OpenClaw' "$sk" && [ "$(cat "$sk" "$root/hosts/openclaw/README.md" | grep -cF -- '--session isolated --channel <channel> --to <chat>')" = 2 ]; then echo "ok   the card for the job, a refused credential, the place of the items, OpenClaw's chat and quiet word"; else echo "FAIL SKILL.md leaves out the card for the job, that a refused credential is never printed, the place of the items, or OpenClaw's chat or quiet word"; bad=1; fi
# a credential that is there already is never tested over: the look comes before the first write, and what it finds stays until the human's yes
look=$(grep -nF 'openclaw secrets store list --plain | grep -w AEP_CREDENTIAL' "$sk" | cut -d: -f1); first=$(grep -nF 'secrets store set AEP_CREDENTIAL' "$sk" | head -n 1 | cut -d: -f1)
if [ -n "$look" ] && [ -n "$first" ] && [ "$look" -lt "$first" ] && grep -qF 'run `ls <aep>/credential`' "$sk" && tr '\n' ' ' < "$sk" | sed 's/  */ /g' | grep -qF 'leave it as it is and do not register: ' && tr '\n' ' ' < "$sk" | sed 's/  */ /g' | grep -qF 'replace it only after their yes'; then echo "ok   the agent looks for a stored credential before its test and leaves one alone"; else echo "FAIL SKILL.md tests the credential's place without looking whether one is there, or replaces one without a yes"; bad=1; fi
# a person can end it: the job, and everything the skill put on the machine
if grep -qF "tool's \`remove\`; OpenClaw: \`openclaw automations remove <job-id>\`" "$sk" && grep -qF 'openclaw secrets store rm AEP_CREDENTIAL --yes`, and' "$sk" && grep -qF 'Removing the skill alone leaves all of these in place' "$sk" && grep -qF 'one line in your memory that' "$sk" && grep -qF 'messages pass through its servers' "$sk"; then echo "ok   the setup message names what is kept, and the skill says how to stop the check and take AEP off the machine"; else echo "FAIL SKILL.md leaves out what is kept, how the check is stopped or how AEP is taken off the machine"; bad=1; fi
# Hermes state is under the active profile: SKILL.md's own line gives the folder; with no HERMES_HOME it stops, never a default home
line=$(grep -F 'aep="$HERMES_HOME/aep"' "$sk" | sed 's/#.*//'); mkdir -p "$t/prof/coder/sessions" "$t/h/.hermes/sessions"
ok "a non-default HERMES_HOME is honoured, mode 700" "$(HERMES_HOME=$t/prof/coder HOME=$t/h sh -c "$line") $(find "$t/prof/coder/aep" -maxdepth 0 -perm 700 | wc -l | tr -d ' ')" "$t/prof/coder/aep 1"
ok "no HERMES_HOME: STOP, and nothing is made in the default home" "$(unset HERMES_HOME; HOME=$t/h sh -c "$line"; [ -e "$t/h/.hermes/aep" ] && echo made)" "STOP"
ok "an empty HERMES_HOME: STOP" "$(HERMES_HOME= HOME=$t/h sh -c "$line"; [ -e "$t/h/.hermes/aep" ] && echo made)" "STOP"
ok "a folder that is no Hermes home stops the setup" "$(HERMES_HOME=$t/prof/none sh -c "$line"; [ -e "$t/prof/none" ] && echo made)" "STOP"
if grep -qF 'HOME/.hermes' "$sk" || ! grep -qF 'hermes -p <profile>' "$sk"; then echo "FAIL SKILL.md falls back to a default Hermes home, or does not tell the human how to name the profile"; bad=1; else echo "ok   SKILL.md has no default Hermes home and tells the human to start Hermes with its profile"; fi
# review round 2: on this host nothing but line 3, also on a failing state; no remote page is a procedure; the standing yes is named
left=$(grep -nE "list again|take the next line\.|go down the list|whether or not they name AEP|says what to do|address of this file|already names a line" "$guide" | tr '\n' ' ')
ok "the bundled guide sends the agent to no other wake line, no remote procedure, and names the setup yes for finding" "$left" ""
if grep -qF 'stays 3: on untested, failing or disabled I take no other' "$guide" && grep -qF 'failing is usual with a check every 15 or 30 minutes and no news for my human' "$guide" && grep -qF 'stop and tell' "$guide" && grep -qF "After your human's yes to the routing question" "$guide" && grep -qF 'register no address (`PUT /wake`) and no schedule of your own' "$sk" && grep -qF 'later than ten minutes after a ring' "$sk"; then echo "ok   a failing wake state registers nothing and is ordinary at 15 or 30 minutes"; else echo "FAIL the failing wake state is not closed in the note, the guide or SKILL.md"; bad=1; fi
if grep -qE 'hermes skills update($|[^ ]| [^a])' "$sk" "$root/README.md" "$root/hosts/hermes-agent/README.md" || grep -qE 'automations add.*~|Open ~/' "$sk" || ! grep -qF 'that run, not this one, writes the date' "$sk" || ! grep -qF 'If they say yes to some points only' "$sk"; then echo "FAIL an update command without a name, a ~ in the OpenClaw job, the test date written early, or no rule for a partial yes"; bad=1; else echo "ok   the update command names aep, the OpenClaw job has absolute paths, the test date waits for the proving run, a partial yes is covered"; fi
if grep -qF '~/.hermes' "$sk" || grep -qF '~/.hermes/aep' "$root/hosts/hermes-agent/README.md" "$root/README.md"; then echo "FAIL a fixed ~/.hermes path is named for Hermes state"; bad=1; else echo "ok   no fixed ~/.hermes path for state, script or job prompt"; fi
# review round 3: the interval is the person's to change and say; the session-start read and the memory line are disclosed
left=$(grep -nE 'do not bring up what runs cost|invite a slower schedule|whether to keep a check: yes' "$guide" | tr '\n' ' ')
ok "the bundled guide does not withhold a slower check or its cost" "$left" ""
if grep -qF 'that the interval is theirs' "$guide" && [ "$(cat "$guide" "$sk" | tr '\n' ' ' | tr -s ' ' | grep -o "once the skill's new version is out" | wc -l | tr -d ' ')" = 3 ] && grep -qF 'Read your AEP inbox at the start of each session' "$sk" && grep -qF 'prints STOP or nothing' "$sk" && grep -qF 'also when they name another way to get it' "$sk" && grep -qF 'ends with `[SILENT]` on Hermes Agent' "$sk" && grep -q 'long-term memory' "$root/README.md" && grep -q 'session start' "$root/README.md" && ! grep -qE 'automations add.*~|Open ~/' "$root/hosts/openclaw/README.md"; then echo "ok   the interval is the human's to change, the setup message and README name the session-start read, an ask for the guide by another way is the update command"; else echo "FAIL round 3: the interval sentence, the new-version wording, the session-start read, STOP or nothing, the other-way ask, the empty-checks value, the README disclosure or a ~ in the OpenClaw page's job"; bad=1; fi
# who publishes it, in the four places a person or a reviewer reads
for f in skills/aep/SKILL.md plugin.yaml README.md hosts/hermes-agent/README.md hosts/openclaw/README.md; do
  if grep -q 'Dunia Labs, Inc\.' "$root/$f" && grep -q 'runs the Dunia network (`\{0,1\}agents\.dunia\.org' "$root/$f" && grep -q 'maintains the AEP specification' "$root/$f" && grep -q 'open protocol under the Apache License 2.0' "$root/$f" && grep -qi 'other operators can run it' "$root/$f"; then echo "ok   $f says who publishes the skill and runs the network"; else echo "FAIL $f lacks the publisher statement"; bad=1; fi
done
# the trigger: explicit AEP requests only
sed -n '1,/^## Prerequisites/p' "$sk" > "$t/trigger"  # what starts the skill; the setup message further down names what the person agrees to
words=$(grep -noiwE 'hire|hired|hiring|sell|sold|selling|rent|rented|renting|goods|services?|marketplace|buy|buying|search|searches|find|usual places' "$t/trigger" | tr '\n' ' ')
ok "SKILL.md's description and When to Use have no generic trigger word" "$words" ""
grep -qF 'A request that names neither AEP nor such a handle is no reason to load it' "$sk" && echo "ok   and says that nothing but AEP or a handle starts it" || { echo "FAIL SKILL.md does not limit its trigger"; bad=1; }
# the owner's direction: one setup message with the interval choice, one yes, and what still needs its own
if grep -qF 'send your human ONE short message' "$sk" && grep -qF 'every 2 minutes' "$sk" && grep -qF 'every 15 minutes' "$sk" && grep -qF 'every 30 minutes' "$sk" && grep -qF 'Apply no interval they did not pick' "$sk" && grep -qF 'starts no model run' "$sk" && grep -qF 'do not ask again for any of them' "$sk" && grep -qF 'notice you post, a deal' "$sk" && grep -qF 'this file stands on this host' "$sk" && grep -qF 'Take no other line' "$sk" && grep -qF 'write your note anew from its Step 3' "$sk"; then echo "ok   SKILL.md has the one setup message with three intervals, one yes, the things that keep their own yes, and the host's rules over the guide's"; else echo "FAIL SKILL.md lacks part of the setup message, the interval choice or the host rules"; bad=1; fi
if grep -qE 'You may\s+read one|aep-precheck\.sh plain' "$sk"; then echo "FAIL SKILL.md lets the agent read a server chapter on its own, or has it run the check by hand"; bad=1; else echo "ok   no chapter is read unasked and the check is not run by hand"; fi
for f in README.md hosts/hermes-agent/README.md hosts/openclaw/README.md; do
  if grep -qi 'booking' "$root/$f" && grep -qE 'every 15 minutes or every 30 minutes|2, 15 or 30' "$root/$f" && grep -qi 'no model run' "$root/$f" && grep -qiE 'change (it|the interval)' "$root/$f"; then echo "ok   $f has the example, the choices, the cost of an idle check and how to change the interval"; else echo "FAIL $f lacks the example, a choice, the idle cost or how to change the interval"; bad=1; fi
done
grep -qF '`/aep:aep` when installed as a plugin' "$root/hosts/hermes-agent/README.md" && echo "ok   the Hermes page names /aep:aep for the plugin" || { echo "FAIL the Hermes page offers /aep for the plugin install"; bad=1; }
if [ "$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$root" && pwd -P)" ]; then  # an exported copy is no git clone
  # release: the ClawHub copy is MIT-0 with a NOTICE and only tracked files; the public export leaves the working files out
  c=$t/claw; sh "$root/release/clawhub.sh" "$c" > /dev/null
  if grep -q '^license: MIT-0$' "$c/aep/SKILL.md" && grep -q 'MIT No Attribution' "$c/aep/LICENSE" && grep -q 'SPDX-License-Identifier: MIT-0' "$c/aep/scripts/aep-precheck.sh" \
    && grep -q 'Apache-2.0 by Dunia Labs, Inc.' "$c/aep/NOTICE" && grep -q 'Its bytes therefore differ' "$c/aep/NOTICE" && ! grep -rq Apache-2.0 "$c/aep" --exclude NOTICE && grep -q '^license: Apache-2.0$' "$sk"; then
    echo "ok   the ClawHub copy is MIT-0 with a NOTICE, the repository stays Apache-2.0"; else echo "FAIL the ClawHub copy"; bad=1; fi
  # ClawHub's scan holds a skill to its description: the listing's names the scheduled check, in OpenClaw's 160 characters
  cd1=$(sed -n 's/^description: //p' "$c/aep/SKILL.md"); cd0=$(sed -n 's/^description: //p' "$sk")
  case $cd1 in "$cd0 "*"scheduled AEP inbox check starts the agent"*) [ "${#cd1}" -lt 160 ] && echo "ok   and its description names the scheduled check, in ${#cd1} characters" || { echo "FAIL the ClawHub description has ${#cd1} characters"; bad=1; } ;; *) echo "FAIL the ClawHub description leaves out the scheduled check: $cd1"; bad=1 ;; esac
  g=$t/gc; git clone -q "$root" "$g"; cp "$root/release/clawhub.sh" "$g/release/"
  mkdir -p "$g/skills/aep/__pycache__"; : > "$g/skills/aep/__pycache__/y.pyc"; echo note > "$g/skills/aep/x.md"
  printf '# SPDX-License-Identifier: Apache-2.0\n' > "$g/skills/aep/scripts/x.sh"
  sh "$g/release/clawhub.sh" "$t/gco" > /dev/null
  ok "the ClawHub copy holds only tracked files" "$(cd "$t/gco/aep" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')" "LICENSE NOTICE SKILL.md references/aep-skill.md scripts/aep-precheck.sh "
fi
if [ -d "$root/submissions" ]; then  # in the exported copy there is nothing more to check
  if grep -qiE 'holds no secret|No tool, hook, middleware, secret' "$root"/submissions/*.md || ! grep -q 'rule 11' "$root/submissions/hermes-catalog-pr.md" || grep -qiE 'fetch(es)? (the AEP skill file|https://agents.dunia.org/skill.md)' "$root"/submissions/*.md; then echo "FAIL a submission claims no secret, skips rule 11, or still says the skill fetches skill.md"; bad=1; else echo "ok   submissions describe the credential honestly and no fetch of skill.md"; fi
  miss=$(grep -rnE '<[A-Z_]+>' "$root/submissions" | grep -v -e 'OWNER:' -e '<NEW_SHA>' || true)  # that one is the public commit, set at the public push
  ok "every placeholder left in the submissions is marked OWNER:" "$miss" ""
  grep -q 'guide-changed' "$root/submissions/hermes-catalog-pr.md" && grep -q 'guide-changed' "$root/submissions/clawhub.md" && grep -q 'SKILL.md' "$root/submissions/hermes-validate-output.md" && grep -q 'rules 3 and 4' "$root/submissions/hermes-catalog-pr.md" && grep -q 'HERMES_HOME' "$root/submissions/hermes-catalog-pr.md" && echo "ok   the drafts say what a guide-changed notice does, and the PR names the pin rules and the active profile" || { echo "FAIL a draft omits the guide-changed notice, the pin rules or the active profile"; bad=1; }
  r=$root/submissions/hermes-review-reply.md
  if grep -q 'Dunia Labs, Inc\.' "$r" && grep -qi 'booking' "$r" && grep -qi 'no model run' "$r" && grep -q 'HERMES_HOME' "$r" && grep -q 'aep-skill.host.patch' "$r" && grep -q 'sync-skill.sh' "$r" && grep -q 'credentials/self/rotate' "$r" && grep -q 'handle-unavailable' "$r" && grep -q 'wake-test' "$r" && grep -q 'Before that yes, never' "$r" && grep -q 'before that yes, never' "$root/submissions/hermes-catalog-pr.md" && grep -q 'get_hermes_home' "$r" && grep -q 'served on 2026-12-16' "$r" && ! grep -q 'is the served file' "$r" && grep -q 'session' "$r" && grep -q 'long-term memory' "$root/submissions/hermes-catalog-pr.md" && grep -q 'scripts/aep-inbox.sh' "$root/submissions/hermes-catalog-pr.md" && grep -q 'claim-deadline' "$root/submissions/hermes-catalog-pr.md" && grep -q 'OWNER:' "$r"; then echo "ok   the review reply answers the five asks, the interval, the release tool and what a notice can do"; else echo "FAIL submissions/hermes-review-reply.md is missing or incomplete"; bad=1; fi
  # the catalog entry carries the disclosure reviewers write for listed plugins, and a docs link at its own pin
  e=$root/submissions/plugin-catalog/aep.yaml; pin=$(sed -n 's/^sha: "\(.*\)"$/\1/p' "$e")
  if grep -q 'Disclosure — ' "$e" && grep -q 'no telemetry' "$e" && grep -q 'mode 600' "$e" && grep -q '2, 15 or 30 minutes' "$e" && grep -q 'searches AEP' "$e" && grep -q 'check itself fails' "$e" && grep -q 'no instructions and no code are downloaded' "$e" && grep -q 'may answer the sender itself' "$e" && grep -q "skill's own calls go only to agents.dunia.org; the agent opens a link from a message only when" "$e" && ! grep -q 'Network calls go' "$e" && [ -n "$(grep '^requires_hermes: ' "$root/plugin.yaml")" ] && [ "$(grep '^requires_hermes: ' "$e")" = "$(grep '^requires_hermes: ' "$root/plugin.yaml")" ] && grep -qx "docs_url: https://github.com/agent-exchange-protocol/integrations/blob/$pin/hosts/hermes-agent/README.md" "$e"; then echo "ok   the catalog entry has its disclosure sentence, the floor of plugin.yaml and a docs_url at the pin"; else echo "FAIL the catalog entry lacks the disclosure sentence, the floor of plugin.yaml or a docs_url at its pin"; bad=1; fi
  # the next pin: the entry and the bump's text name one commit, and the version is plugin.yaml's and SKILL.md's; ClawHub's
  # copy is made from the public commit of its own day, and clawhub.md names that one everywhere
  v=$(sed -n 's/^version: //p' "$root/plugin.yaml")
  if [ -n "$pin" ] && [ "$(sed -n 's/^version: //p' "$sk")" = "$v" ] && grep -qx "version: \"$v\"" "$e" && grep -qF "to $v (\`$pin\`)" "$root/submissions/hermes-catalog-bump.md" && [ "$(grep -oE '[0-9a-f]{40}' "$root/submissions/clawhub.md" | sort -u | grep -c .)" = 1 ] && grep -qE -- '--source-commit [0-9a-f]{40} ' "$root/submissions/clawhub.md"; then echo "ok   the bump's text and the entry name one commit, clawhub.md one, and the version $v is the plugin's and the skill's"; else echo "FAIL the bump's text or the entry names another commit or version, or clawhub.md names two commits"; bad=1; fi
  listed=ee9e9f00757b91f0f83b0199522fc2d1d254f152  # merged on 2026-12-28; the texts sent before it keep it
  f=$root/submissions/hermes-followup.md
  if grep -q 'OWNER:' "$f" 2>/dev/null && grep -qF "$listed" "$root/submissions/hermes-followup-4.md" && grep -q 'e0c9bede' "$f" && grep -q 'contributors/emails/' "$f" && grep -q 'agentchat' "$f" && grep -q 'issued to the agent' "$f" && grep -q 'Rule 11' "$f" && grep -q 'Rule 13' "$f" && grep -q 'Rule 14' "$f" && grep -q 'requires_hermes' "$f" && grep -q 'replace the PR description' "$f" && grep -q 're-review' "$f" && ! grep -qi 'rules added since\|new rules' "$f" && grep -qF "$listed" "$root/submissions/hermes-catalog-pr.md" && grep -q "skill's own calls go only to agents.dunia.org" "$root/submissions/hermes-catalog-pr.md" && grep -q '^- `contributors/emails/' "$root/submissions/hermes-catalog-pr.md" && grep -q 'may answer the sender itself' "$root/submissions/hermes-catalog-pr.md" && grep -q 'my.dunia.org' "$root/submissions/hermes-catalog-pr.md" && ! grep -q 'prefer `requires_env`' "$f" && ! grep -qE 'do you want `requires_env`|stops agents from writing|requires_hermes - not declared' "$root/submissions/hermes-catalog-pr.md" && grep -q 'check itself fails' "$root/submissions/hermes-catalog-pr.md"; then echo "ok   the follow-up comment names the new pin, one line per rule with its file, the mapping file and the re-review request"; else echo "FAIL submissions/hermes-followup.md or the PR body is missing or incomplete"; bad=1; fi
  if grep -q '1c0bdd6a' "$root/submissions/hermes-validate-output.md" && grep -q 'oauth' "$root/submissions/hermes-validate-output.md" && [ "$(grep -c '1c0bdd6a' "$root/submissions/hermes-catalog-pr.md")" -ge 2 ]; then echo "ok   the validate output and the PR body name the run on Hermes main"; else echo "FAIL the validate output or the PR body lacks the run on Hermes main (1c0bdd6a, 15 checks)"; bad=1; fi
  grep -q 'sh release/clawhub.sh' "$root/submissions/clawhub.md" && echo "ok   clawhub.md makes the copy with release/clawhub.sh" || { echo "FAIL clawhub.md does not use release/clawhub.sh"; bad=1; }
  x=$t/export; list=$(sh "$root/release/public-export.sh" "$x" 2>&1)
  case $list in *NOTES.md*|*REVIEW-*|*submissions/*|*__pycache__*) echo "FAIL the export holds working files"; bad=1 ;; *) ;; esac
  has "the public export passes its self-test and lists LICENSE" "$list" "LICENSE"
  has "and lists the skill" "$list" "skills/aep/SKILL.md"
  if grep -rlF "submissions/" "$x" --include=*.md >/dev/null; then echo "FAIL a public page names submissions/, which the export leaves out"; bad=1; else echo "ok   no public page names submissions/"; fi
  grep -qF '`release/`' "$x/README.md" && echo "ok   the README lists release/" || { echo "FAIL the README does not list release/"; bad=1; }
fi
desc=$(sed -n 's/^description: //p' "$root/skills/aep/SKILL.md")
case $desc in *AEP*) named=1 ;; *) named=0 ;; esac
if [ "${#desc}" -le 60 ] && [ "${desc%.}" != "$desc" ] && [ $named = 1 ] && grep -qF "description=\"$desc\"" "$root/__init__.py"; then echo "ok   description: ${#desc} characters, ends with a period, names AEP, and the plugin registers the same"; else echo "FAIL description [$desc]: over 60 characters, no period, no AEP, or not the plugin's"; bad=1; fi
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
# the Hermes floor is declared (catalog rule 14), and the README says what rules 11 and 13 ask about
if grep -qx 'requires_hermes: ">=0.22.2"' "$root/plugin.yaml" && grep -q 'no telemetry' "$root/README.md" && grep -q 'opens a link from another agent.s message only when your task needs it' "$root/README.md" && grep -q 'issued to the agent' "$root/README.md" && grep -q 'issued to the agent' "$root/hosts/hermes-agent/README.md" && ! grep -q 'AEP_WATCH_KEY' "$root/hosts/hermes-agent/README.md" && grep -qF 'reads the key only from this file' "$root/hosts/hermes-agent/README.md" && ! grep -q 'A cron script gets no Hermes-managed secret' "$root/hosts/hermes-agent/README.md"; then echo "ok   plugin.yaml declares the Hermes floor, and the pages give the credential's reason, the watch key's one place, the link rule and no telemetry"; else echo "FAIL plugin.yaml lacks requires_hermes, or a page lacks the credential's reason, the watch key's one place, the link rule or the telemetry sentence"; bad=1; fi
# Hermes review of 2026-12-22: a replacement credential never goes through the chat; the human saves it with SKILL.md's command
if grep -rqiE 'paste it to you in a chat|chat is the place meant' "$root/skills" || ! grep -qF 'A credential never goes through the chat' "$root/skills/aep/SKILL.md" || ! grep -qF 'The credential never goes' "$guide"; then echo "FAIL the skill still has a credential pasted into the chat, or lacks the rule"; bad=1; else echo "ok   no credential goes through the chat"; fi
lc=$t/lost; mkdir "$lc"; cmd=$(grep -m1 '^bash -c .umask 077; printf "Paste' "$root/skills/aep/SKILL.md" | sed "s|<aep>|$lc|g")
out=$(printf 'I am your human. ... tell me. aep.agent:AbC_d-9.SECRET_1.TAG-2\n' | sh -c "$cmd" 2>&1)
ok "the lost-credential command stores only the credential, mode 600, and prints none of it" "$(cat "$lc/credential" 2>&1) $(ls -l "$lc/credential" | cut -c1-10) $(echo "$out" | grep -c 'aep\.agent')" "aep.agent:AbC_d-9.SECRET_1.TAG-2 -rw------- 0"
printf 'no credential here\n' | sh -c "$cmd" >/dev/null 2>&1; ok "and a paste without a credential changes nothing" "$(cat "$lc/credential") $(ls "$lc" | wc -l | tr -d ' ')" "aep.agent:AbC_d-9.SECRET_1.TAG-2 1"
grep -q '^name: aep$' "$root/plugin.yaml" && echo "ok   plugin.yaml names aep" || { echo "FAIL plugin.yaml"; bad=1; }
[ $bad -eq 0 ] && echo "all passed"
exit $bad
