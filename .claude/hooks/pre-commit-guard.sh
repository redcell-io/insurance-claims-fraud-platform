#!/usr/bin/env bash
# PreToolUse hook (matcher: Bash) for Claude Code. Blocks Claude's own
# `git commit`, `gh pr create` and `gh pr edit` when the staged changes or
# the command itself (commit message, PR title/body) contain:
#   1. something that looks like a secret (AWS key ID, private key), or
#   2. a term listed in .claude/local/confidential-terms.txt — the
#      gitignored list of details that must never reach this public repo.
#      The list lives outside the repo on purpose: naming the terms here
#      would disclose them.
#
# Claude Code passes the tool call as JSON on stdin. Exit 2 blocks the call
# and shows stderr to Claude; exit 0 lets it through.
#
# Limits: only added lines of the *staged* diff are checked, so files staged
# in the same command (`git add x && git commit`) are not seen — stage first,
# commit in a separate call. Commits made by hand outside Claude Code are not
# checked either.

input=$(cat)
if command -v jq >/dev/null 2>&1; then
  cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty')
else
  cmd=$input # no jq: scan the raw JSON, which still contains the command
fi

is_commit=0
case "$cmd" in
  *"gh pr create"*|*"gh pr edit"*) ;;
  *) printf '%s' "$cmd" | grep -qE '(^|[;&|("[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit' || exit 0
     is_commit=1 ;;
esac

root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel)}"

# "path<TAB>line" for every line added in the staged diff, plus the command
# text itself (commit message, PR body) under the pseudo-path "(command)".
added=$(printf '(command)\t%s\n' "$cmd")
if [ "$is_commit" = 1 ]; then
  added+=$'\n'$(git -C "$root" diff --cached -U0 --no-color |
    awk '/^\+\+\+ b\// { f = substr($0, 7); next }
         /^\+/        { print f "\t" substr($0, 2) }')
fi

if printf '%s\n' "$added" | grep -qE 'AKIA[0-9A-Z]{16}|BEGIN (RSA|OPENSSH|EC|DSA) PRIVATE KEY'; then
  echo "pre-commit-guard: staged changes or command text contain what looks like a secret. Blocked." >&2
  exit 2
fi

terms="$root/.claude/local/confidential-terms.txt"
[ -f "$terms" ] || exit 0
patterns=$(grep -vE '^[[:space:]]*(#|$)' "$terms" | tr -d '\r' | tr '[:upper:]' '[:lower:]')
[ -z "$patterns" ] && exit 0

# Case-insensitive by lowercasing both sides: Git for Windows ships grep 3.0,
# which aborts on `-i` combined with `-F -f`. Paths keep their case.
matched=$(printf '%s\n' "$added" |
  awk -F'\t' '{ print $1 "\t" tolower(substr($0, length($1) + 2)) }' |
  grep -wF -f <(printf '%s\n' "$patterns"))
rc=$?
if [ "$rc" -gt 1 ]; then # grep crashed or errored: fail closed
  echo "pre-commit-guard: term check failed (grep exit $rc). Blocked; fix the hook before committing." >&2
  exit 2
fi
hits=$(printf '%s\n' "$matched" | cut -f1 | sort -u | grep -v '^$')
if [ -n "$hits" ]; then
  {
    echo "pre-commit-guard: staged changes or command text mention confidential API test"
    echo "console details (terms from .claude/local/confidential-terms.txt). Blocked. Found in:"
    printf '%s\n' "$hits" | sed 's/^/  /'
    echo "Describe the console only as \"the API test console, the tool we use for"
    echo "end-to-end REST and gRPC testing\" (CLAUDE.md, Hard constraints)."
  } >&2
  exit 2
fi
exit 0
