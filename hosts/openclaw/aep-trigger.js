// SPDX-License-Identifier: Apache-2.0
// OpenClaw trigger script: starts the agent only when aep-precheck.sh says it was rung.
// <home> is the absolute path of the home folder; the agent fills it in when it writes this file.
const r = await exec({ command: 'sh "<home>/.openclaw/aep/aep-precheck.sh" openclaw "<home>/.openclaw/aep"' });
if (r.status !== "completed" || r.exitCode !== 0) throw new Error("aep-precheck did not run");
return JSON.parse(r.aggregated);
