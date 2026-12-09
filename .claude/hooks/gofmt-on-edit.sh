#!/usr/bin/env bash
# PostToolUse hook (matcher: Edit|Write) for Claude Code. Runs `gofmt -w`
# on any .go file Claude just edited or wrote, so formatting never depends
# on remembering to run it. Never blocks: a missing gofmt or a file that
# doesn't parse yet just leaves the file as it is (go vet in CI still
# catches real problems).

input=$(cat)
if command -v jq >/dev/null 2>&1; then
  f=$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty')
else
  f=$(printf '%s' "$input" | sed -n 's/.*"file_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
fi

case "$f" in
  *.go) command -v gofmt >/dev/null 2>&1 && gofmt -w "$f" 2>/dev/null ;;
esac
exit 0
