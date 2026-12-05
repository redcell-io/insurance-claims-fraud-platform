---
name: verify-changes
description: Run this verification workflow whenever a change to claim-fraud-platform needs checking before it ships — before a commit, before a PR, or whenever asked to "run the tests," "verify this change," "is this safe to merge," or similar. It runs unit tests per service, the project's integration test catalog (docs/manual-test-cases.md), the same catalog driven through the separate API test console when one is reachable, and a close read of the diff that catches tests weakened just to make something pass rather than the real issue being fixed. Prefer this over running `go test`/`mvn test` in isolation whenever the request is about whether a change is actually correct, not just about one specific test.
---

# Verify a change to claim-fraud-platform

Unit tests (Step 2) also run automatically on every push and PR via
`.github/workflows/ci.yml`, so this skill's unit-test step is for local
confidence before committing. CI does not cover the integration catalog
(Step 3), the API console layer (Step 4), or the diff review for
weakened tests (Step 5) — those remain this skill's real job. Its job is
to answer one question honestly: **is this change actually correct**,
not just "did the tests I remembered to run pass."

That "actually correct" framing matters more than it sounds. A test
suite that always reports green is worse than no test suite, because it
actively hides the thing it exists to catch. The diff-review step below
exists for exactly that reason — it's not optional ceremony, it's the
part of this skill that keeps the rest of it honest.

## Step 1 — Determine scope

Run `git diff` (against `main`, or whatever base the invocation
specifies) and `git status` to see what actually changed. Note which
services are touched (by directory) and whether any test files
themselves changed — that second fact drives Step 5.

## Step 2 — Unit tests, per service, not repo-wide

Run each module separately, the way RUNBOOK.md documents it (not a
blanket `go test ./...` from the repo root, which doesn't work across
`go.work` modules anyway):

- Go (one module per directory in `go.work`): `tenant-config-svc`,
  `claims-gateway`, `model-service`, `orchestration-service` — `go test
  ./... -v` in each.
- Java: `mvn test` in each of `address-normalization-svc`,
  `claimant-id-hashing-svc`, `policy-lookup-svc`.

**Report "no test files" honestly where that's true.** As of this
writing, `tenant-config-svc` has no `_test.go` files at all, and
several packages in other modules have none either — `go test` will say so plainly ("no test files"). That is
a real fact about current coverage, not a pass, and not a skill bug to
paper over. Don't let a module with zero tests silently read as "all
tests passed" in the final report.

## Step 3 — Integration tests, from the existing catalog

`docs/manual-test-cases.md` already defines the project's integration
test suite — it's just been run by hand, one case at a time, until now.
It documents 15 cases (TC-01 through TC-12, plus TC-01b, TC-02b and TC-03b), each
with a fixed structure: Protocol / Endpoint / Port / Proto file /
Payload / Expected response. **Read that file fresh each run** rather
than relying on a copy of its contents here — it's the single source of
truth for what "correct" means for each endpoint, and it changes
independently of this skill.

Against a running stack (local `docker-compose.yml` + `scripts/
start-all.sh` by default, or a specified target host for a deployed
stack), execute each case's documented curl/raw-API equivalent and
compare the actual response to the documented expected shape. Capture
the real request and response for the report — "ran it, looked fine" is
not evidence; the request/response pair is.

If a case's own "Last verified" note already flags it as stale relative
to current code (several do, as of this writing), treat that as useful
context, not as license to skip re-verifying it now.

## Step 4 — API console tests

The API test console — the tool we use for end-to-end REST and gRPC
testing — can also drive these same endpoints, including the cases that
are awkward with plain curl (multi-file proto gRPC calls, Kafka
consumption). **This skill never describes or reveals the console's
technology stack, internal API, how it is built, or any other detail
that could help reverse-engineer it** (see CLAUDE.md, "Hard
constraints"). That applies to everything this skill produces: its
output, any report, any file it writes. The repo is public.

How to drive the console is kept out of the repo, in the gitignored
`.claude/local/api-console.md`. If that file exists and the console is
reachable (check before assuming — it may not be running), follow it to
run the same TC catalog through the console. If the file is missing,
treat the console layer as unavailable.

If the console isn't reachable, say so plainly in the report and fall
back to Step 3's direct results for those cases — don't block the whole
report on the console being up, but don't silently skip this layer
either.

## Step 5 — Diff review for weakened tests

If `git diff` (Step 1) shows any test file changed — `*_test.go`, Java
`*Test.java`, or `docs/manual-test-cases.md`'s own expected values —
read that diff closely, not just skim it. Look for the difference
between "the test was fixed because the requirement changed for a real
reason" and "the test was loosened so a broken change would pass." In
practice, that means watching for:

- An assertion removed or weakened (an exact-match check that became a
  looser one, a count check that became `>= 0`, etc.) with no comment or
  commit context explaining a real behavior change.
- An expected value edited to match whatever the new code now produces,
  rather than the code being fixed to match the originally-correct
  expectation — this is the single most common way a regression slips
  through a test suite that still shows green.
- A test skipped, commented out, or marked disabled (`t.Skip()`,
  `@Disabled`) without a tracked reason.
- A timeout or retry threshold widened without a stated infrastructure
  cause tied to it (compare against this repo's own precedent:
  DECISIONS.md #20's timeout changes are a good example of a timeout
  change that *was* properly justified — a real, cited cause, not just
  "tests were flaky so I loosened it").

This step needs judgment, not a grep pattern — a genuinely improved test
and a quietly weakened one can look very similar in a diff. When in
doubt, flag it as a finding for a human to confirm either way, rather
than silently deciding it's fine.

## Step 6 — Report

Structure the final report as:

```
# Verification report

## Scope
<what changed, which services/modules touched>

## Unit tests
<per-module: pass/fail/no-test-files, with the actual test output>

## Integration tests (docs/manual-test-cases.md)
<per TC case: pass/fail, with the actual request + response>

## API console tests
<per TC case exercised this way: pass/fail, with request + response,
or "console not reachable" if applicable>

## Findings — possible test weakening
<empty if none; otherwise each finding: what changed, why it looks
weakened rather than fixed, and the specific diff location>

## Overall
<PASS only if every layer passed AND no unresolved findings; otherwise
FAIL, with the specific reason>
```

Evidence, not adjectives — "TC-01: PASS, `curl ... → 200,
{"status":"scored",...}`" is a report; "TC-01 passed" is a claim.
