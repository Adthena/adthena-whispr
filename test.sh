#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
Scripts/compile -warnings-as-errors -typecheck Sources/*.swift
Scripts/compile Sources/{Core,Costs,Credentials,Microphone,Transcription}.swift Tests/Checks.swift -o .build/checks
.build/checks
