#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
exec /usr/bin/open -n "$PWD/WhisprKai.app" --args --replace-previous
