#!/usr/bin/env bash
# Run the headless test suite. Requires Neovim >= 0.11 on PATH.
# Exits non-zero if any check fails.
set -euo pipefail
cd "$(dirname "$0")/.."

export HAAI_ROOT="$PWD"
export HAAI_FAKE_LOG="$(mktemp)"
trap 'rm -f "$HAAI_FAKE_LOG"' EXIT

nvim --headless -u NONE -i NONE -n -S tests/spec.lua
