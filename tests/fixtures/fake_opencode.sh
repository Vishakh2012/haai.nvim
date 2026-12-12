#!/bin/sh
# Fake `opencode run` for tests: logs argv (one per line, prefixed by a
# ---CALL--- marker) to $HAAI_FAKE_LOG, then emits one session + one
# text event in opencode's JSON-lines format.
if [ -n "${HAAI_FAKE_LOG:-}" ]; then
    printf '%s\n' "---CALL---" >> "$HAAI_FAKE_LOG"
    for a in "$@"; do printf '%s\n' "$a" >> "$HAAI_FAKE_LOG"; done
fi
printf '%s\n' '{"sessionID":"sesTest"}'
printf '%s\n' '{"type":"text","part":{"text":"fake-answer"}}'
