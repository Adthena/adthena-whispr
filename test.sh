#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
Scripts/compile -warnings-as-errors -typecheck Sources/*.swift &
typecheck=$!
Scripts/compile Sources/{Core,Costs,Credentials,Listening,Microphone,Transcription,Updates}.swift Tests/Checks.swift -o .build/checks
wait "$typecheck"
.build/checks
