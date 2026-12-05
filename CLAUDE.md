# claim-fraud-platform — standing rules for Claude Code

This repo is **public**. Everything committed here can be read by anyone.

## Project facts
- Monorepo: Go services (one `go.work` module per service under
  `services/`, plus `pkg/telemetry`) and Java 25 (Temurin) services on
  Maven (`address-normalization-svc`, `claimant-id-hashing-svc`,
  `policy-lookup-svc`). Build and test per module as RUNBOOK.md documents —
  never `go test ./...` from the repo root.
- Architecture: DESIGN.md. Rationale: DECISIONS.md. The repo is also source
  material for a system-design article, so record real design rationale in
  DECISIONS.md as it happens, not just the end state.
- CI (`.github/workflows/ci.yml`) runs `go vet`/`go test` and `mvn test` per
  module on every push and PR. Use the `verify-changes` skill to check a
  change end to end before committing.

## Hard constraints
- **The API test console is confidential.** In anything committed (docs,
  comments, commit messages, PR descriptions, review reports), refer to it
  only as "the API test console, the tool we use for end-to-end REST and
  gRPC testing". Never name or describe its project, technology stack,
  frameworks, libraries, internal files, internal API routes, how its
  features work, or how it is built. Private usage notes live in the
  gitignored `.claude/local/`, and nothing from there may be copied into a
  tracked file. A pre-commit hook blocks known terms; judgment covers the
  rest.
- After any cloud deploy (`infra/terraform/`) used for validation, flag
  teardown as soon as testing wraps up, without being asked.

## Reviews
- Code reviews: the `code-improver` agent. Documentation reviews
  (confidentiality, accuracy, consistency): the `docs-reviewer` agent.
- Save every review report to
  `docs/reviews/code-review-YYYY-MM-DD[-topic].md` before summarizing it.
  Start it with a `> **Status:**` line tracking fixed and open findings,
  linked to the PRs that fixed them. Since reports are public, a
  confidentiality finding cites only file and line, never the leaked text.
