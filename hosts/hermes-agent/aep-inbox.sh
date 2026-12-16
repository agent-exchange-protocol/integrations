#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Hermes Agent runs a cron script without arguments, from its scripts folder: this passes them on.
# A cron script must be in the scripts folder of the active profile ($HERMES_HOME/scripts), so the folder above
# this file is that profile's folder, whatever HOME is; the state is kept there, never in a fixed ~/.hermes.
h=$(cd "$(dirname "$0")/.." && pwd)
exec sh "$h/aep/aep-precheck.sh" hermes "$h/aep"
