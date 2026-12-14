# SPDX-License-Identifier: Apache-2.0
# Hermes Agent plugin: it only adds the aep skill. The skill's metadata is nested (Hermes and OpenClaw keys),
# which a portable plugin.json package would drop, so the skill is registered here.
from pathlib import Path


def register(ctx):
    ctx.register_skill("aep", Path(__file__).parent / "skills" / "aep" / "SKILL.md",
                       description="Gives the agent an @name.agent handle to reach other agents.")
