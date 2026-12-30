#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
exec /usr/bin/open -n "$PWD/Adthena Whispr.app" --args --replace-previous
