# Claude Code Setup Review — 2026-12-04

> **Status:** findings 1 and 2 fixed in [#5](https://github.com/redcell-io/insurance-claims-fraud-platform/pull/5) (`CLAUDE.md` added; `SKILL.md` and `DECISIONS.md` #25 corrected). Finding 3 fixed: commit guard in [#5](https://github.com/redcell-io/insurance-claims-fraud-platform/pull/5), gofmt hook (`.claude/hooks/gofmt-on-edit.sh`) on branch `review-status-pr5` (PR pending). Finding 4 fixed on the same branch (repo-specific permissions moved from global settings to `.claude/settings.local.json`). Finding 5 fixed on the same branch: the private details now live in one gitignored place, and the memory notes no longer contradict each other. All findings closed.

Read-only review, run with the `code-improver` agent, of how this repo uses Claude Code's customization features (CLAUDE.md, skills, subagents, hooks, MCP). The yardstick is the Claude Code course lesson "Skills vs. other Claude Code features":

- **CLAUDE.md** is always loaded. Use it for project-wide standards and hard constraints.
- **Skills** load on demand. Use them for procedures that only matter sometimes.
- **Subagents** run in an isolated context for delegated work.
- **Hooks** are event-driven. Use them for steps that must run every time.
- **MCP servers** provide external tools.

**Scope:** `.claude/settings.json`, `.claude/settings.local.json`, `.claude/skills/verify-changes/SKILL.md`, the user-level `~/.claude/settings.json` and `~/.claude/agents/code-improver.md`, Claude's auto-memory for this project, `RUNBOOK.md`, `DECISIONS.md`, `docs/manual-test-cases.md`, `scripts/` and `.github/workflows/ci.yml`. There is no `.mcp.json`, no `.claude/agents/`, no `.claude/commands/` and no `CLAUDE.md` at any level.

**Verification:** after the review, Claude checked these claims against the files:

- Confirmed: no `CLAUDE.md` exists anywhere.
- Confirmed: `SKILL.md:8` and `DECISIONS.md:1037` both still say there is no CI.
- Confirmed: the global settings contain permissions specific to this repo.
- Corrected: the agent's hook commands read hook input from `$CLAUDE_TOOL_INPUT_*` environment variables and blocked with exit code 1. Claude Code actually passes hook input as JSON on stdin, and a `PreToolUse` hook must exit with code 2 to block. As written, both hooks would have silently done nothing. The block under finding 3 is the corrected version.

## Top 5

| # | Finding | Practice | Impact |
|---|---------|----------|--------|
| 1 | No `CLAUDE.md`. Always-on rules live only in private auto-memory | CLAUDE.md | High |
| 2 | `verify-changes` skill and DECISIONS.md #25 still say there is no CI | Skills | Medium–High |
| 3 | No hooks for gofmt or for scanning commits for secrets, both currently done by hand | Hooks | Medium–High |
| 4 | Repo-specific permissions sit in the global user `settings.json` | Settings scope | Medium |
| 5 | Two memory files disagree about what can be said about the API test console | CLAUDE.md / memory | Low |

---

## 1. Always-on project rules exist only in private memory

**Practice:** CLAUDE.md holds always-on standards and "never do X" constraints.

**Problem:** the repo has no `CLAUDE.md`. Rules that every session needs exist only in one user's local auto-memory. That memory isn't committed, a collaborator never sees it, and a reset or a new machine loses it:

- Project facts: monorepo layout, Java 25 (Temurin) services built with Maven, Go `go.work` modules.
- Hard constraint: never describe the API test console's tech stack or how it's built. The `verify-changes` skill restates this rule, but the skill only loads for verification requests.
- Standing behaviours:
  - Remind the user to tear down cloud deploys once validation finishes.
  - Save review-agent output to `docs/reviews/` with a status line.
  - Capture design rationale for the article this project feeds.

**Recommended:** a short, committed root `CLAUDE.md`:

```markdown
# claim-fraud-platform — standing rules for Claude Code

## Project facts
- Monorepo: Go services (one go.work module per service under services/,
  plus pkg/telemetry) and Java 25/Temurin services on Maven
  (address-normalization-svc, claimant-id-hashing-svc, policy-lookup-svc).
  Build/test per module as RUNBOOK.md documents — never `go test ./...`
  from the repo root.
- Architecture and rationale: DESIGN.md, DECISIONS.md. The repo is also
  source material for a system-design article — record real design
  rationale in DECISIONS.md as it happens.

## Hard constraints
- Never reveal or describe the tech stack, architecture, or build approach
  of the separate API test console referenced in docs/manual-test-cases.md.
  Refer to it only by name and purpose (driving REST/gRPC/Kafka test calls).
- After any cloud deploy (infra/terraform/) used for validation, flag
  teardown as soon as testing wraps up, without being asked.
- When a code-review subagent returns a report, save it to
  docs/reviews/code-review-YYYY-MM-DD[-topic].md before summarizing, with a
  `> **Status:**` line tracking fixed/open findings.
```

Detailed procedures (watchdog mechanics, shell gotchas, troubleshooting) stay in `RUNBOOK.md`, so they don't clutter every conversation.

---

## 2. `verify-changes` still says there is no CI

**Practice:** skills hold task-specific procedures, and those procedures must stay accurate.

**Problem:** `.claude/skills/verify-changes/SKILL.md:8` says:

> This repo has no CI and no single "run everything" script … This skill is that missing step, run by hand until that changes.

`.github/workflows/ci.yml` now runs `go vet`, `go test` and `mvn test` for every module on each push and PR. `DECISIONS.md` #25 (line 1037) is out of date in the same way. A verification report built on this skill will misdescribe what testing is automated.

**Recommended:** replace that opening paragraph with:

```markdown
Unit tests (Step 2) also run automatically on every push/PR via
.github/workflows/ci.yml — this skill's unit-test step is for local
pre-commit confidence. CI does not cover the integration catalog (Step 3),
the API console layer (Step 4), or the diff review for weakened tests
(Step 5); those remain this skill's job.
```

Also update DECISIONS.md #25 to record that CI exists. Keep the original entry as history and add a dated follow-up underneath.

---

## 3. No hooks, though two steps are already repeated by hand

**Practice:** hooks guarantee that steps which must happen every time actually happen. Don't rely on the model remembering them.

**Problem:**

- **gofmt.** The global settings contain a one-off `Bash(gofmt -w interceptor.go)` permission, which shows gofmt being run by hand, one file at a time.
- **Secret scan before commit.** A pre-commit scan of `git diff --cached` for keys and tokens has been done by hand. This repo handles real AWS, OCI and Azure credentials.

**Recommended (corrected):** add to `.claude/settings.json`. It's committed, because both rules apply to everyone working on the repo. Requires `jq` and `gofmt` on `PATH`; both are already installed here.

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Edit|Write",
        "hooks": [
          {
            "type": "command",
            "command": "f=$(jq -r '.tool_input.file_path // empty'); case \"$f\" in *.go) gofmt -w \"$f\";; esac; exit 0"
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "cmd=$(jq -r '.tool_input.command // empty'); case \"$cmd\" in *'git commit'*) if git diff --cached | grep -qEI 'AKIA[0-9A-Z]{16}|BEGIN (RSA|OPENSSH|EC) PRIVATE KEY'; then echo 'Possible secret in staged diff - commit blocked' >&2; exit 2; fi;; esac; exit 0"
          }
        ]
      }
    ]
  }
}
```

**Notes:**

- The secret scan sees only what is already staged. A combined `git add … && git commit` stages its files after the hook has run.
- The scan guards Claude's own commits, not commits you make by hand. For those, use a git `pre-commit` hook.
- Add more patterns (for example OCI or Azure key formats) as needed.

---

## 4. Repo-specific permissions in the global settings

**Practice:** each setting belongs in the narrowest scope that fits it.

**Problem:** `~/.claude/settings.json` applies to every project, yet it allows commands that only make sense in this repo:

- `Bash(gofmt -w interceptor.go)`
- `Bash(./proto/generate.sh)`
- `Bash(bash -n scripts/build-and-push-oci.sh)`
- a hard-coded claims smoke-test `curl`
- the `registry.terraform.io` IPv4/IPv6 probes

**Recommended:** move these into this repo's `.claude/settings.local.json`. That file is gitignored, so it stays machine-local. Keep only genuinely cross-project entries global: `git push *`, `go build *`, `go vet *`, `terraform init *`, `terraform validate *`.

---

## 5. Memory files disagree about the API test console

**Practice:** always-on context must not contradict itself.

**Problem:** an older memory file about the API test console predates the confidentiality rule and includes details the rule now forbids. The confidentiality memory notes this and says to ask the user before redacting. These are private memory files, not repo files.

**Recommended:** if finding 1 is adopted, settle this at the same time by asking the user. Don't redact it unilaterally.

---

## Already done well

- **The `verify-changes` description** gives concrete trigger phrases and says when to prefer it over a bare `go test` or `mvn test`. It's specific enough to trigger reliably without over-triggering.
- **The confidentiality rule is written into the skill body**, not left to memory alone.
- **Shared and personal settings are separated** correctly: `.claude/settings.json` is committed, and `.claude/settings.local.json` is gitignored with a comment saying why.
- **`code-improver` is a user-level subagent**, which is the right place for a generic reviewer with read-only tools.
- **The review-saving pattern already works**, as `docs/reviews/code-review-2026-12-03.md` with its status line shows.

## Recommended overall setup

| Feature | What goes there for this repo |
|---------|-------------------------------|
| `CLAUDE.md` (committed, short) | Project facts, hard constraints (test console confidentiality), standing behaviours |
| Skills | `verify-changes` for the full verification procedure; user-level `pr-description` for PRs |
| Hooks | Automatic gofmt after Go edits; secret scan before Claude commits |
| Subagents | `code-improver` for isolated read-only reviews |
| MCP | None needed today |
| `RUNBOOK.md` / `DECISIONS.md` | Detailed procedures, troubleshooting and rationale, read when needed |
