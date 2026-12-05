# infra/terraform/aws

Provisions a single EC2 `t3.medium` (x86_64, 4GB) and runs the full
claim-fraud-platform deploy stack on it — a third path alongside
`infra/terraform/oci/` (blocked on Ampere A1 capacity) and
`infra/terraform/azure/` (built, access currently unavailable). See
DECISIONS.md's entry on this for the full rationale.

**Split into three environments** (`dev`/`staging`/`prod`,
`environments/{dev,staging,prod}/`), each a thin root module calling
the shared `infra/terraform/modules/aws-single-instance/` module with
its own `display_name_prefix` and S3 state key — see DECISIONS.md for
why. All three are identically shaped today (same instance type, same
everything except naming/state); that's deliberate for this first pass,
not an oversight.

**All three are meant to stay ephemeral**, `prod` included: apply,
verify, destroy. "Prod" here means "the most-gated environment"
(strictest approval requirement, once a pipeline enforces one), not a
persistent, continuously-running service. **Today teardown is manual**
(see "Tearing down" below). A `.github/workflows/deploy.yml` pipeline
that applies, smoke-tests and destroys within a single run is planned
(DECISIONS.md #25) but not built yet. The only workflow that exists,
`ci.yml`, runs unit tests and never touches cloud resources.

**This is a real, paid instance — not free-tier.** `t2.micro`/
`t3.micro` (the free-tier-eligible sizes) only have 1GB RAM, the same
resource-starvation risk already rejected for GCP's e2-micro at the
very start of this effort (the full stack measures ~800MB+ RSS at idle
alone). `t3.medium` is a deliberate tradeoff: a small, real cost in
exchange for actually fitting. **Verify it works, then tear it down
immediately** with `scripts/teardown-cloud.sh aws <dev|staging|prod>` —
that's the real cost-control mechanism here, not an afterthought.

Scope is deliberately narrow, same as the other two clouds: this
provisions **networking + the VM only**. The application layer is
`docker-compose.deploy.yml` (DECISIONS.md #19), shipped to the instance
via cloud-init rather than a git clone.

**Reuses OCIR, not an AWS-native registry** — same decision as Azure,
but this VM is x86_64, not arm64, so it pulls a *separate* image set
(tag `latest-amd64`, built via `PLATFORM=linux/amd64 IMAGE_TAG=latest-amd64
scripts/build-and-push-oci.sh`) rather than reusing the arm64 set
untouched. Still the same single script, same registry — no Elastic
Container Registry, no second build pipeline.

## Prerequisites

1. **A dedicated, scoped AWS CLI profile** — this deployment creates and
   destroys real paid resources, so it runs as its own narrowly-scoped
   IAM user (`AmazonEC2FullAccess` only) rather than any broader
   personal/admin credentials:
   ```bash
   aws iam create-user --user-name claimsfraud-terraform
   aws iam attach-user-policy --user-name claimsfraud-terraform \
     --policy-arn arn:aws:iam::aws:policy/AmazonEC2FullAccess
   aws iam create-access-key --user-name claimsfraud-terraform
   # write the resulting key into a named profile, NOT the default:
   aws configure set aws_access_key_id <key> --profile claimfraud
   aws configure set aws_secret_access_key <secret> --profile claimfraud
   aws configure set region us-east-1 --profile claimfraud
   ```
   Verify with `aws sts get-caller-identity --profile claimfraud` —
   confirm the ARN shows `claimsfraud-terraform`, not whichever user
   created it. This same profile also needs permission to read/write
   the state bucket and lock table from step 2 below — `AmazonEC2FullAccess`
   alone won't cover S3/DynamoDB; attach `AmazonS3FullAccess` and
   `AmazonDynamoDBFullAccess` too, or a tighter custom policy scoped to
   just the `claimfraud-tfstate-*` bucket/table if you want to be more
   precise.
2. **Bootstrap the remote state backend — once, ever, by hand, never by
   CI:**
   ```bash
   cd infra/terraform/aws/bootstrap
   cp terraform.tfvars.example terraform.tfvars
   terraform init
   terraform apply -var-file=terraform.tfvars
   terraform output state_bucket_name   # paste into ../backend.hcl below
   terraform output lock_table_name
   cd ..
   cp backend.hcl.example backend.hcl   # gitignored — fill in the two values above
   ```
   This creates one S3 bucket (versioned, encrypted, public access
   blocked) and one DynamoDB table, shared across all three
   environments — only each environment's own state *key* differs. See
   `bootstrap/main.tf`'s own comment for why remote state matters even
   though every environment is torn down after each use.
3. **The same SSH keypair and OCIR credentials already set up for
   `infra/terraform/oci`/`azure`** — all live in `../shared.tfvars`, not
   duplicated here.
4. **The x86_64 image set already pushed to OCIR** (see "Usage" below)
   — AWS pulls `:latest-amd64`, a different tag than the other two
   clouds' `:latest` (arm64).
5. **`terraform`** (already on `PATH` in this repo).

## Usage

Pick an environment (`dev`, `staging`, or `prod` — all identically
shaped today):

```bash
cd infra/terraform/aws/environments/dev
cp ../../../shared.tfvars.example ../../../shared.tfvars   # if you haven't already — shared across clouds
cp terraform.tfvars.example terraform.tfvars                # this environment's own values; gitignored
terraform init -backend-config=../../backend.hcl
terraform plan -var-file=../../../shared.tfvars -var-file=terraform.tfvars    # review before applying — this creates real, BILLABLE resources
terraform apply -var-file=../../../shared.tfvars -var-file=terraform.tfvars
```

If the x86_64 image set isn't on OCIR yet, build and push it first, from
the repo root:
```bash
proto/generate.sh   # proto/gen/go must exist before building — see DECISIONS.md #19
PLATFORM=linux/amd64 IMAGE_TAG=latest-amd64 \
  OCIR_REGION=... OCIR_NAMESPACE=... \
  ./scripts/build-and-push-oci.sh
```

`terraform output` prints the instance's public IP, a ready-to-paste
`ssh_command`, and reminds you of the REST/Prometheus URLs. Give
cloud-init a minute or two after `apply` finishes — `ssh` in and `sudo
tail -f /var/log/cloud-init-output.log` to watch it install Docker, log
into OCIR, and bring the stack up.

**Verify** with TC-01 from `docs/manual-test-cases.md`, against the
instance's public IP instead of `localhost`:

```bash
curl -s -X POST http://<instance_public_ip>:8080/v1/claims \
  -H "Content-Type: application/json" \
  -d '{"claim_id":"clm-aws-1","product":"auto","event_type":"claim.fnol","policy_number":"POL-123456","claimant_name":"Jane Doe","raw_address":"123 Main St, Springfield, IL 62704"}'
```

**API test console**: also runs co-located on this instance
(`docker-compose.deploy.console.yml`, port 8090, DECISIONS.md #26) — its
own project/image, referenced here only by tag. Browse
`http://localhost:8090` through an SSH tunnel, not the public IP
directly — see RUNBOOK.md's Troubleshooting section for why (a browser
secure-context restriction) and for the full set of gotchas specific to
testing against this co-located deployment (compose service names
instead of `localhost` in every saved request, Kafka broker/topic
fields, Docker log tailing).

## Tearing down — do this promptly, this is a paid instance

```bash
scripts/teardown-cloud.sh aws dev   # or staging / prod
```
(or directly: `terraform destroy -var-file=../../../shared.tfvars
-var-file=terraform.tfvars`, from inside that environment's own
directory — the backend must already be initialized first, same as
"Usage" above). Either way, confirm afterward with `terraform state
list` — should be empty. Nothing tears this down automatically yet:
the planned `deploy.yml` pipeline (DECISIONS.md #25) will destroy at
the end of every run, but until it exists, teardown is on you. The
local cloud-deploy watchdog (`scripts/register-watchdog-task.ps1`) is
a backstop only, and it's disabled by default.

## What's deliberately not here (demo-grade, same framing as the other two clouds)

- **No per-environment infrastructure differentiation beyond naming and
  state** — `dev`/`staging`/`prod` are identically shaped (same
  instance type, same everything) in this first version. Sizing them
  differently (e.g. a bigger instance for `staging`/`prod`) is a
  natural, small follow-up once this skeleton exists, not bundled in
  here.
- **No TLS, no domain** — the REST API and Prometheus UI are plain HTTP
  on a bare public IP.
- **No Elastic IP** — `associate_public_ip_address = true` on the
  instance is sufficient and avoids the idle-EIP-cost risk a forgotten
  Elastic IP would introduce for something meant to be short-lived.
- **No managed-identity/instance-profile auth for OCIR** — the auth
  token sits in plaintext in the rendered `user_data` (readable from the
  instance's own metadata service), same accepted tradeoff as the other
  two clouds. Not something an IAM instance profile would help with
  here anyway, since OCIR isn't an AWS-native registry.
- **No healthchecks on `depends_on`** — same race the other two clouds'
  READMEs document: a claim submitted seconds after boot can hit
  `DeadlineExceeded` while the Java services are still starting. Give it
  a minute.
- **No GitHub OIDC AWS role federation** — the planned deploy pipeline
  is designed to authenticate with static IAM user access keys stored
  as GitHub Secrets, not short-lived OIDC-issued credentials. A genuine production-grade
  improvement, deliberately deferred as "demo-grade, not
  production-hardened" for this first version.
