#!/bin/bash
# With the app not running, the bridge must leave the question to the agent: for Claude Code and Codex it prints nothing, for
# Antigravity "force_ask". It always ends with 0. Anything else could count as an answer.
#
#     scripts/check_bridge.sh path/to/island-hook
set -u
hook=$1
nowhere=$(mktemp -d)/nobody.sock
failed=0

check() { # agent, request, what has to be printed
  local printed code
  printed=$(printf '%s' "$2" | "$hook" --agent "$1" --socket "$nowhere")
  code=$?
  if [ "$code" = 0 ] && [ "$printed" = "$3" ]; then
    echo "ok: $1"
  else
    echo "FAILED: $1 ended with $code and printed: $printed"
    failed=1
  fi
}

[ -x "$hook" ] || { echo "There is no bridge at $hook"; exit 1; }
request='{"hook_event_name":"PermissionRequest","session_id":"a","cwd":"/work","tool_name":"Bash","tool_input":{"command":"ls"}}'
for agent in claude codex; do
  check "$agent" "$request" ""
  check "$agent" "not JSON" ""
done
check antigravity '{"toolCall":{"name":"run_command","args":{"CommandLine":"ls"}}}' '{"decision":"force_ask"}'
check antigravity "not JSON" '{"decision":"force_ask"}'
exit $failed
