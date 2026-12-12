#!/bin/sh
# Fake `opencode run` that streams three chunks 1s apart, so tests can
# observe state mid-stream (e.g. the loader staying at the bottom).
printf '%s\n' '{"sessionID":"sesMulti"}'
printf '%s\n' '{"type":"text","part":{"text":"chunk-one "}}'
sleep 1
printf '%s\n' '{"type":"text","part":{"text":"chunk-two "}}'
sleep 1
printf '%s\n' '{"type":"text","part":{"text":"chunk-three"}}'
