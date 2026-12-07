# Documentation Review — 2026-12-04

> **Status:** findings 1–3 fixed in [#5](https://github.com/redcell-io/insurance-claims-fraud-platform/pull/5). Findings 4 and 5 fixed on branch `review-status-pr5` (PR pending). No confidentiality findings.

First run of the read-only `docs-reviewer` agent (`.claude/agents/docs-reviewer.md`), over the working tree of branch `docs-confidentiality-cleanup` (merged as #5): tracked files plus new files not yet committed. It checks confidentiality, accuracy against the code, and consistency across docs. Because the agent is new, this run used a general-purpose subagent given the same instructions.

**Verification:** Claude checked findings 1 and 2 against the repo before saving: `.github/workflows/` contains only `ci.yml`, and `DECISIONS.md` #25 did still say no GitHub Actions existed.

## Confidentiality

No findings. The reviewer searched tracked and new files for every term on the private list (case-insensitive) and found no matches outside the gitignored `.claude/local/`. It then read every mention of the console and found that each stays within the approved description. It also compared this branch's edits against the committed versions and confirmed that each removed detail was replaced with approved wording. The details themselves are withheld, since this report is public. Mentions of `frontend/` refer to this platform's own planned frontend, not the console.

## 1. AWS README describes a deploy pipeline that doesn't exist — `infra/terraform/aws/README.md:17-21`, `:150-152` — Accuracy — High

**Why it matters:** the README says, in the present tense, that `.github/workflows/deploy.yml` applies, smoke-tests and destroys every environment, prod included, in a single run. No such workflow exists: `ci.yml` only runs unit tests, and `DECISIONS.md` #25 says the deploy pipeline hasn't been started. Line 28 of the same README tells the reader to tear down by hand. A reader who trusts the automated-teardown claim could leave a billable instance running.

**Current:** (17-21) "All three stay ephemeral — the automated `.github/workflows/deploy.yml` pipeline applies, smoke-tests, and destroys within a single run, every time, for every environment including `prod`." (150-152) "The automated `deploy.yml` pipeline does this itself at the end of every run regardless of outcome."

**Suggested:** "A `deploy.yml` pipeline that applies, smoke-tests and destroys automatically is planned (DECISIONS.md #25) but not built yet. For now, tear down by hand with `scripts/teardown-cloud.sh aws <env>` as soon as validation finishes." The comments in `environments/*/versions.tf`, `backend.tf` and `bootstrap/outputs.tf` that refer to `deploy.yml` are lower risk, but each should get a "once built" qualifier.

**Fixed in #5:** the README now says teardown is manual today and the pipeline is planned (DECISIONS.md #25). That covers lines 17-21 and 150-152, plus two more present-tense pipeline claims at lines 84 and 176. The Terraform comments and the `instance_type` variable descriptions in all three environments now say "planned" or "once built". `terraform fmt -check` passes.

## 2. DECISIONS.md #25 says no GitHub Actions exist — `DECISIONS.md:1035-1037` — Accuracy / Consistency — Medium

**Why it matters:** `ci.yml` runs on every push and PR, so the claim is false. This is the half of setup-review finding 2 that hadn't been fixed yet.

**Fixed in #5:** a dated update under #25 records that `ci.yml` covers unit tests and that the deploy pipeline is still unstarted. The original text stays as history.

## 3. Setup review's Status line is stale — `docs/reviews/code-review-2026-12-04-claude-code-setup.md:3` — Accuracy — Medium

**Why it matters:** it said all five findings were open, but this branch fixes finding 1 and parts of findings 2 and 3.

**Fixed in #5:** the Status line now lists what is fixed and what is still open.

## 4. README repo layout is out of date — `README.md:50-83` — Accuracy — Medium

**Why it matters:** the tree shows only `infra/terraform/oci/`. The repo also has `aws/` (with `bootstrap/` and dev/staging/prod), `azure/` and a shared `modules/` folder. `scripts/` is missing `teardown-cloud.sh` and the four watchdog scripts. This is the first view of the repo that article readers get.

**Suggested:** show `infra/terraform/{aws,azure,oci,modules}/` and the full `scripts/` list, or replace the tree with a short pointer that won't go stale.

## 5. `frontend/` listed as if it had code — `README.md:82` — Accuracy — Low

**Why it matters:** `frontend/` is an empty placeholder. DESIGN.md §2 presents React as the target design, but a "repo layout" section reads as current state.

**Current:** `└── frontend/                        # React`

**Suggested:** `└── frontend/                        # React (planned, currently empty; see DESIGN.md §2)`

## Summary

- **Confidentiality:** 0 findings. This branch's cleanup holds up.
- **Accuracy / consistency:** 5 findings (1 High, 3 Medium, 1 Low). Findings 1, 2 and 3 are fixed in #5.
- Findings 4 and 5 are fixed on branch `review-status-pr5`: the layout tree now matches the repo, and the README says there is no `frontend/` yet.
