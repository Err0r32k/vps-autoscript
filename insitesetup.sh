#!/usr/bin/env bash
# Compatibility alias: every install entrypoint uses insiteinstall.sh.
set -Eeuo pipefail
URL="https://raw.githubusercontent.com/Err0r32k/vps-autoscript/main/insiteinstall.sh"
command -v curl >/dev/null 2>&1 || { echo "ERROR: curl is required." >&2; exit 1; }
curl --fail --location --silent --show-error --retry 3 --retry-all-errors "$URL" | bash -s -- "$@"
