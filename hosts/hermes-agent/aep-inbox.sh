#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Hermes Agent runs a cron script without arguments, from its scripts folder: this passes them on.
# The folder above this file is the Hermes home, whatever HOME is in the script's environment.
h=$(cd "$(dirname "$0")/.." && pwd)
exec sh "$h/aep/aep-precheck.sh" hermes "$h/aep"
