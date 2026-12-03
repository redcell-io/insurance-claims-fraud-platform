# Runbook

Operational reference: how to build, run, test, and stop this platform.
Kept up to date as new services land — when a new service/test suite is
added, extend this file rather than leaving instructions only in chat
history or a commit message.

For *why* it's built this way, see [DESIGN.md](DESIGN.md) (target
architecture) and [DECISIONS.md](DECISIONS.md) (build decisions +
rationale). For *what calls what*, see
[docs/dag-request-flow.md](docs/dag-request-flow.md). For a reusable,
re-runnable set of REST/gRPC test cases (per-endpoint request/response/
expected-result), see [docs/manual-test-cases.md](docs/manual-test-cases.md).

## Prerequisites

- Go 1.25+ — the local SDK must actually **be** ≥1.25, not just
  auto-toolchained. `go build`/`go run` mask an older local SDK via
  `GOTOOLCHAIN=auto`, but `gopls` doesn't (see Troubleshooting below).
- Java 25 (Temurin) + Maven 3.9+
- Docker (for the Kafka broker and the Prometheus container, both via
  `docker-compose.yml` — see step 4a. Postgres isn't wired in yet.)

## 1. Regenerate protobuf stubs

Only needed after editing a `.proto` file under `proto/`:

```sh
cd proto
./generate.sh   # or: bash generate.sh
```

Requires `tools/protoc/bin/protoc.exe` (portable, gitignored — see
`proto/generate.sh`'s header comment for how it got there) and
`protoc-gen-go`/`protoc-gen-go-grpc` on `PATH` (`$(go env GOPATH)/bin`,
which the script adds itself). Java stubs are generated separately, at
Maven build time, by each Java service's own `pom.xml`.

## 2. Build & vet every Go module

Go workspaces (`go.work`) require this **per module** — `go build ./...`
from the repo root fails (`directory prefix . does not contain modules
listed in go.work`), since the repo root itself isn't a workspace member.
Either `cd` into each module or path-prefix from the root:

```sh
cd pkg/telemetry                     && go build ./... && go vet ./...
cd ../../services/tenant-config-svc  && go build ./... && go vet ./...
cd ../claims-gateway                 && go build ./... && go vet ./...
cd ../orchestration-service           && go build ./... && go vet ./...
cd ../model-service                    && go build ./... && go vet ./...
```

All five should exit with no output. `pkg/telemetry` is the shared
JSON-logging/gRPC-interceptor module every Go service imports (see step
5's note on log format) — not independently deployable like the other
four, but still its own `go.work` member, same as `proto/gen/go`.

## 3. Run unit tests

**Go** — currently only `orchestration-service/internal/dag` has real tests
(config/executor logic: `on_failure`, `enabled_for`, staged execution,
plus per-node `timeout_ms` enforcement and `max_retries` retry behavior).
Extend this list as more packages get tests:

```sh
cd services/orchestration-service
go test ./... -v
```

**Java** — pure logic in each enrichment service:

```sh
cd services/address-normalization-svc && mvn test
cd ../claimant-id-hashing-svc && mvn test
cd ../policy-lookup-svc && mvn test
```

## 4. Run the full stack

### 4a. Kafka broker + Prometheus (via docker-compose)

Start this **before** Orchestration, or its publish calls just fail-soft
(`on_failure: skip` on the `publish` node — see DECISIONS.md #15):

```sh
docker compose up -d
```

This starts two containers:

- **Redpanda broker**, listening on **`localhost:19092`** — deliberately
  not the conventional `9092`, which address-normalization-svc's own
  gRPC server already owns in this repo (`9091`-`9196` below are all
  gRPC/metrics; `19092` is the one Kafka port in the mix).
- **Prometheus** (`claimfraud-prometheus`, DECISIONS.md #18), UI/API on
  **`localhost:9090`**, scraping all 7 services' `/metrics` endpoints
  every 15s per `config/prometheus.yml`. It targets
  `host.docker.internal:<port>` since the services run directly on the
  host, not as containers — Docker Desktop (Windows/Mac) resolves that
  automatically; on Linux add `extra_hosts:
  ["host.docker.internal:host-gateway"]` to the `prometheus` service in
  `docker-compose.yml` first. The services don't need to be up yet for
  Prometheus itself to start, but their targets show as `down` on
  `http://localhost:9090/targets` until they are (see step 5).

`docker compose down` to stop both; no volumes on either, so topic data
and any scraped Prometheus history don't persist across a `down`.

### 4b. The seven services

Two ways to do this — same end state, pick whichever fits:

**Option A: scripted (`scripts/start-all.sh`)**

```sh
./scripts/start-all.sh          # prompts before killing anything
./scripts/start-all.sh -y       # or --yes, skips the prompt
```

Starts all seven in the order below, each backgrounded with its own log
under `logs/<service-name>.log` (tail with `tail -f logs/*.log`). If any of
the seven ports is already bound (e.g. leftovers from an earlier session),
it lists exactly what's using them (port, service, PID, process name) and
asks for confirmation before killing those processes and continuing.
Doesn't touch the Kafka broker (step 4a) or the test console — start those
separately.

**Option B: manual, one terminal per service**

Gives you a live log/Ctrl+C per service in its own terminal, which the
script's backgrounded/logged-to-file model doesn't. Same order, same
reasoning either way — tenant-config-svc first since both ClaimsGateway and
Orchestration depend on it (each service dials its downstream addresses
lazily, so a couple seconds' head start is enough, it doesn't have to be
exact):

```sh
# 1. Tenant Config Service (Go) — gRPC :9094, metrics :9194
cd services/tenant-config-svc && go run ./cmd/tenantconfig

# 2. Model Service (Go, rules-based scoring — not ML) — gRPC :9093, metrics :9193
cd services/model-service && go run ./cmd/model

# 3. Claimant ID Hashing (Java 25 / Spring Boot) — gRPC :9095, metrics :9195
cd services/claimant-id-hashing-svc && mvn spring-boot:run

# 4. Address Normalization (Java 25 / Spring Boot) — gRPC :9092, metrics :9192
cd services/address-normalization-svc && mvn spring-boot:run

# 5. Policy Lookup (Java 25 / Spring Boot) — gRPC :9096, metrics :9196
cd services/policy-lookup-svc && mvn spring-boot:run

# 6. Orchestration Service (Go) — gRPC :9091, metrics :9191, calls #1-#5 + the Kafka broker
cd services/orchestration-service && go run ./cmd/orchestration

# 7. ClaimsGateway (Go) — REST :8080 (also serves /metrics on the same port), calls #1 and #6
cd services/claims-gateway && go run ./cmd/gateway
```

Every service's `/metrics` port is its gRPC port **+100** (claims-gateway
is the one exception — it has no separate metrics port, since `/metrics`
rides on its existing REST `:8080` mux). DECISIONS.md #18 has the full
rationale; see step 5 below for how to check them.

Ports and downstream addresses are configurable via env vars
(`TENANT_CONFIG_ADDR`/`TENANT_CONFIG_GRPC_ADDR`, `MODEL_GRPC_ADDR`,
`ADDRESS_NORMALIZATION_ADDR`/`app.grpc.port`,
`CLAIMANT_ID_HASHING_ADDR`/`app.grpc.port`,
`POLICY_LOOKUP_ADDR`/`app.grpc.port`, `KAFKA_BROKER_ADDR` (default
`localhost:19092`), `ORCHESTRATION_GRPC_ADDR`/`ORCHESTRATION_ADDR`,
`GATEWAY_HTTP_ADDR`, `DAG_CONFIG_DIR`, `TENANTS_FILE`,
`*_METRICS_ADDR` per Go service / `app.metrics.port` per Java service) —
see each service's `main.go`/`application.yml` for defaults.

## 5. Smoke test

```sh
curl -s -X POST http://localhost:8080/v1/claims \
  -H "Content-Type: application/json" \
  -d '{
    "claim_id": "clm-0001",
    "product": "auto",
    "event_type": "claim.fnol",
    "policy_number": "POL-123456",
    "claimant_name": "Jane Doe",
    "raw_address": "123 Main St, Springfield, IL 62704"
  }'
```

Expected response:

```json
{"claim_id":"clm-0001","correlation_id":"<generated>","status":"scored","normalized_address":"123 MAIN ST, SPRINGFIELD, IL, 62704, US","fraud_score":0.05,"model_version":"rules-v1"}
```

Every service's logs (all 7, plus the `logs/*.log` files
`scripts/start-all.sh` writes) are now one structured JSON object per
line — `service`, `correlation_id`, `tenant_id` (when known), `msg`,
plus whatever fields that log call added, e.g. `node`/`on_failure` for a
DAG node failure. Previously plain `log.Printf` text (Go) or nothing at
all (the 3 Java enrichment services and tenant-config-svc, which used to
log zero lines on any path — see DECISIONS.md's entry for this
observability pass). `tail -f logs/*.log | jq .` (or any JSON-aware log
viewer) reads better than raw `tail -f` now.

Orchestration's logs will show `claimant_id_hash`, `address_normalize`, and
`policy_lookup` all running (see [docs/dag-request-flow.md](docs/dag-request-flow.md))
— if any of the three new/existing enrichment services isn't up yet, the DAG
config's `on_failure` policy decides what happens: `claimant_id_hash` is
`fail_fast` (whole request fails), `address_normalize` is `skip`, and
`policy_lookup` is `degrade` (both of the latter two let the request
continue with `status: degraded`) — each is retried once first
(`max_retries: 1` in `claim.fnol.yaml`) before `on_failure` applies. The
`publish` node (real Kafka publish to `claims.realtime` as of
DECISIONS.md #15) is `on_failure: skip` too — if the broker from step 4a
isn't up, the log will show a `"msg":"dag node failed, continuing"` line
with `"node":"publish","on_failure":"skip"`, and the response comes back
`status: "degraded"` rather than failing outright. Every downstream call
is also now bounded by `timeout_ms` (`context.WithTimeout`, previously
parsed from YAML but never enforced) instead of being able to hang
indefinitely — see [docs/manual-test-cases.md](docs/manual-test-cases.md)
TC-11 for a live demonstration.

To confirm a scored claim actually reached the broker, either consume
`claims.realtime` directly (`docker exec claimfraud-broker rpk topic
consume claims.realtime --brokers localhost:9092 --offset start`, run
*inside* the container — the broker's advertised listener is
`localhost:19092`, which only resolves correctly from the host, not from
inside its own container) or via the test console's Kafka panel
(`localhost:19092`, `claims.realtime`, Avro decode off — see
[docs/manual-test-cases.md](docs/manual-test-cases.md) TC-10).

`GET http://localhost:8080/healthz` is also available on the gateway.

### Checking metrics (DECISIONS.md #18)

Each service exposes `/metrics` in Prometheus exposition format on its
gRPC-port-+100 (claims-gateway: same port as REST, `:8080`) — e.g.:

```sh
curl -s http://localhost:9191/metrics | grep grpc_requests_total   # orchestration-service
```

After a claim or two have gone through, this shows per-method/tenant/status
counters, e.g. `grpc_requests_total{method="/orchestration.v1.OrchestrationService/ProcessClaim",status="ok",tenant_id="acme_insurance"} 1`.
`grpc_request_duration_seconds` (a histogram, same labels minus `status`)
is also present.

With the `prometheus` container up (step 4a), `http://localhost:9090/targets`
should show all 7 jobs as `UP` once the services are listening — if one
shows `DOWN`, the service either isn't running yet or its metrics port
differs from `config/prometheus.yml`'s (check the env var/`app.metrics.port`
override). `http://localhost:9090/graph` lets you run a PromQL query
directly, e.g. `rate(grpc_requests_total[1m])`.

ClaimsGateway currently always resolves the same hardcoded tenant id
(`acme_insurance` — real API-key-based resolution is deferred, see
[DECISIONS.md](DECISIONS.md) #9), but does so via a real gRPC call to
tenant-config-svc rather than assuming it's active. `config/tenants.yaml`
also seeds a second, `suspended` tenant purely to exercise that gate. There
isn't yet a way to hit it via the REST API without temporarily editing
`hardcodedTenantID` in
[claims.go](services/claims-gateway/internal/handler/claims.go), restarting
ClaimsGateway, confirming the `403`, then reverting — that's how it was
verified when this layer was built (see [DECISIONS.md](DECISIONS.md) #9);
`tenant_id` still isn't a client-supplied field.

## 6. Stopping everything

**If you used Option B** (manual terminals): Ctrl+C each of the 7 terminals.

**If you used Option A** (`scripts/start-all.sh`): the seven processes are
backgrounded, not attached to a terminal — either re-run
`./scripts/start-all.sh`, which detects all seven still listening and
offers to kill them before relaunching (say no if you just want them
stopped), or kill them directly:

```sh
powershell.exe -NoProfile -Command "Get-NetTCPConnection -LocalPort 9091,9092,9093,9094,9095,9096,8080 -State Listen | Select-Object -ExpandProperty OwningProcess -Unique | ForEach-Object { Stop-Process -Id $_ -Force }"
```

Either way, finish with `docker compose down` for the broker and
Prometheus container from step 4a.
Nothing here restarts itself or holds external state beyond the broker's
own topic data (no DB writes), so there's no other cleanup step — just
don't leave stray `go run`/`mvn spring-boot:run` processes (or the broker
container) running before switching branches or rebuilding.

## 7. Running the full stack fully containerized (DECISIONS.md #19)

An alternative to steps 4-6 above: `docker compose -f
docker-compose.deploy.yml up -d --build` builds all 7 services as
containers (each has its own `services/<name>/Dockerfile`) alongside
the broker and Prometheus, wired together on one compose network.
Useful for proving the stack is actually deployable (e.g. to a VM)
rather than just runnable on this dev machine.

**Mutually exclusive with steps 4-6** — both claim the same host ports
(8080, 9091-9096, 9191-9196, 19092, 9090). Stop whichever is running
(step 6 above, or `docker compose -f docker-compose.deploy.yml down`)
before starting the other.

**Before running it the first time**: `proto/gen/go` must already exist
on disk (step 1) — it's gitignored, so a fresh clone won't have it, and
the Go services' Dockerfiles will fail without it.

Smoke test is the same `POST /v1/claims` as step 5, just against
`localhost:8080` same as always — the container boundary doesn't change
the client-facing address. Give the Java services a few extra seconds
to finish their Spring Boot startup before the first request, same
WarmUp caveat as TC-11/TC-12 (`DeadlineExceeded` on a too-early request
isn't a bug, just the dial-time warm-up timeout losing the race with a
slower-booting JVM container).

**A second, separate instance of this same symptom shows up after the
stack has been left running idle for a while** (confirmed at ~20 hours;
unconfirmed how short a gap triggers it) — the first `POST /v1/claims`
after a long idle gap can fail with `DeadlineExceeded` the same way,
even though every container has been `Up` and healthy the whole time.
**Don't just retry — it isn't reliably self-healing.** Two retries in a
row both failed the same way in testing; what actually cleared it was
`docker compose -f docker-compose.deploy.yml restart`. Root cause looks
like two compounding things, not purely a network reconnect: (1) the
orchestration-service's gRPC channel to the idle downstream needs to
re-establish, and (2) genuine JVM cold-start latency on the Java
services' own side — one observed request took **101ms server-side** to
process (`claimant-id-hashing-svc`'s own log, request-received to
request-completed), ~2.5x the DAG's `claimant_id_hash` node timeout
(`timeout_ms: 40`) with no network involved at that point. Not yet
root-caused further or fixed; `docker compose ... restart` is the
reliable workaround for now.

## 8. Local cloud-deploy watchdog (Windows only)

A standing problem across every cloud deploy this repo has done: a
real, paid instance left running after testing wraps up, forgotten
about for hours. `scripts/watchdog-check.ps1` is a local, Windows-only
safety net for exactly that — **it never runs in CI/CD and is never
tied to any specific deploy; it just periodically checks whether any
of OCI/Azure/AWS still have live Terraform-managed resources at all.**

**What it does, each time it runs:**
- Nothing live, nothing previously tracked → does nothing, logs
  nothing.
- Newly detected live → starts a clock (`.watchdog/<cloud>/first_seen.txt`,
  gitignored, local-only).
- Live for ≥60 minutes → sends a Windows toast notification and marks
  that a prompt went out.
- Live for ≥90 minutes with no acknowledgment since that prompt → sends
  a final toast and runs `terraform destroy -auto-approve` for that
  cloud, reusing whatever credentials are already configured on the
  machine (no new credentials are created or stored for this).
- A `.watchdog/<cloud>/protect.flag` file (create it yourself, an empty
  file is enough) opts that cloud out of all of the above entirely —
  useful for a deployment you deliberately want to leave running.

**To keep something running past the 60-minute prompt**, run
`./scripts/watchdog-keep-alive.ps1 <aws|oci|azure>` — resets the clock
for another full cycle instead of letting it reach 90 minutes.

**One-time setup required — this script will silently fail to notify
you without it:**
1. `Install-Module -Name BurntToast -Scope CurrentUser -Force`, run by
   you in your own PowerShell terminal (not something to script/automate
   — installing packages is a step you run yourself). The script's own
   native-WinRT toast attempt (no extra module) was tried first and
   **does not reliably work** — the API call succeeds with no error,
   but nothing actually displays, because plain `powershell.exe` has no
   properly registered app identity for Windows to deliver a toast
   under. `BurntToast` handles that registration correctly; there's no
   simpler dependency-free alternative that was found to actually work.
2. **Keep Windows' Do Not Disturb (Focus Assist) turned off** on
   whatever machine runs this. Confirmed by hand: DND silently swallows
   these toast notifications with zero error and zero trace in the
   script's own log — a quiet log is not proof a notification reached
   you. Also confirmed: "PowerShell" does not appear as an option in
   Focus Assist's own priority-apps allowlist on this machine, so
   there's no bypass-exception fix available here either — DND simply
   needs to be off.

**Runs automatically** once registered — `scripts/register-watchdog-task.ps1`
sets up a Windows Task Scheduler job (run this yourself, once; it's a
standing system change, same category as the `BurntToast` install) that
fires once at every logon plus every 15 minutes after that, "only when
user is logged on" (not "whether user is logged on or not" — toasts
need an interactive desktop session). `scripts/unregister-watchdog-task.ps1`
removes it again. Verify it's registered and actually running with:
```powershell
Get-ScheduledTask -TaskName "ClaimFraudPlatform-CloudWatchdog" | Get-ScheduledTaskInfo
```
`LastTaskResult: 0` means its last run succeeded (an empty
`.watchdog/watchdog.log` after that is normal, not a bug — the script
only logs when there's actually something to report, i.e. live
resources detected or cleared).

Two real bugs worth knowing about if this registration is ever touched
again: `[TimeSpan]::MaxValue` for "repeat forever" overflows Task
Scheduler's own XML duration schema and gets rejected outright, so
`register-watchdog-task.ps1` uses `New-TimeSpan -Days 3650` (10 years,
functionally indefinite) instead; and a bare `$env:USERNAME` with no
machine/domain qualifier silently registers with an **empty** `UserId`
that `Register-ScheduledTask` then rejects — it needs the fully
qualified `$env:COMPUTERNAME\$env:USERNAME` form for a local account.

## Troubleshooting

- **VS Code "Go to Definition" doesn't work / gopls errors like `go.work
  requires go >= X.Y.Z (running go A.B.C)`:** your locally *installed* Go
  SDK is older than what `go.work` declares. `go build`/`go run` mask this
  via `GOTOOLCHAIN=auto` (auto-downloads a matching toolchain per
  invocation), but `gopls` does not. Fix: actually upgrade the local SDK
  (don't just rely on auto-toolchain), then restart gopls / reload the VS
  Code window. Check the real local version with `go version` run *outside*
  any directory containing a go.work/go.mod file, to bypass the auto-switch.

- **A Java gRPC service (e.g. address-normalization-svc,
  claimant-id-hashing-svc, policy-lookup-svc) starts, logs "Started
  Application," then the process exits immediately:** a manually-started
  gRPC server in a non-web Spring Boot app needs a non-daemon thread to keep
  the JVM alive — see
  [GrpcServerLifecycle.java](services/address-normalization-svc/src/main/java/io/redcell/addressnorm/grpc/GrpcServerLifecycle.java)
  (each of the three Java services has its own copy of this same class) for
  how this is handled; apply the same pattern to any new Java enrichment
  service wired the same way.

- **`go build ./...` / `go vet ./...` from the repo root fails with
  `directory prefix . does not contain modules listed in go.work`:** expected
  — see step 2, run per module instead.

- **`rpk topic describe`/`consume` run via `docker exec claimfraud-broker
  ...` fails to dial, or hangs, with something like `dial tcp
  [::1]:19092: connect: connection refused`:** the broker's advertised
  listener is `localhost:19092`, which only resolves correctly from the
  *host* (where the Docker port mapping lives) — from *inside* the
  container's own network namespace, `localhost:19092` doesn't exist
  (only `localhost:9092` does). `rpk topic list` works fine in-container
  (metadata-only), but anything needing a leader connection (`describe
  -p`, `consume`) follows the advertised address and breaks. Either point
  `rpk` at `localhost:9092` (the container-internal port) when running it
  *inside* the container via `docker exec`, or verify from the host
  instead — a real client (Orchestration, the test console, or a
  throwaway `kafka-go` consumer) connecting to `localhost:19092` from the
  host works correctly, since that's the address it's actually advertised
  for.

- **Prometheus targets all show `DOWN` on `http://localhost:9090/targets`,
  on Linux:** `config/prometheus.yml` points at `host.docker.internal`,
  which Docker Desktop (Windows/Mac) resolves out of the box but plain
  Docker Engine on Linux doesn't. Add `extra_hosts:
  ["host.docker.internal:host-gateway"]` to the `prometheus` service in
  `docker-compose.yml`, then `docker compose up -d` again. Not needed on
  this repo's dev environment (Windows), so left out by default — see
  DECISIONS.md #18.

- **Redpanda broker container is up (`docker compose ps` shows it
  running) but Orchestration's publish calls fail-soft
  (`on_failure=skip`) or Kafka clients can't connect at all:** check
  whether it's actually stuck in a restart loop rather than genuinely
  healthy — `docker inspect claimfraud-broker --format '{{.RestartCount}}'`
  (seen a `RestartCount` in the thousands, e.g. `1122`, from a single bad
  start). A high/climbing `RestartCount` means the container keeps
  crashing and respawning under `docker compose`'s restart policy, which
  can look "running" in `docker compose ps` at any given instant while
  never actually staying up long enough to serve traffic. Fix:
  `docker compose down && docker compose up -d` (a plain `docker restart`
  isn't enough — start clean). No volumes are configured, so topic data
  doesn't persist across the `down` either way (see step 4a).

- **`terraform init` (in `infra/terraform/oci/`) fails with `could not
  connect to registry.terraform.io ... wsarecv: An existing connection
  was forcibly closed by the remote host`:** this machine's IPv6 path to
  that host is broken (confirmed via `curl -4 https://registry.terraform.io`
  succeeding while `curl -6` fails outright) — a local-network quirk, not
  a problem with the `.tf` files. `curl` (plain, dual-stack) falls back to
  IPv4 automatically and works fine; Terraform's Go dialer doesn't recover
  from this particular failure mode (the IPv6 TCP connect succeeds, only
  the follow-up TLS handshake gets reset, which is past the point Go's
  Happy-Eyeballs fallback protects against), so it hard-fails instead.

  **Fix — pin that one hostname to its IPv4 address in the hosts file**
  (needs an actually-elevated PowerShell: `Win+X` → "Terminal (Admin)" /
  "Windows PowerShell (Admin)", not just a window with "admin" in the
  title — verify with `net session >$null 2>&1; if ($?) { "ELEVATED" }
  else { "NOT ELEVATED" }` before proceeding):
  ```powershell
  # find a current IPv4 address first — CloudFront-backed, so it can rotate:
  nslookup -type=A registry.terraform.io
  Add-Content -Path "$env:SystemRoot\System32\drivers\etc\hosts" `
    -Value "<that IPv4 address> registry.terraform.io" -Encoding utf8
  ```
  Safe even if the pinned IP later goes stale — TLS certificate validation
  still applies, so a wrong/stale IP just fails the connection again, it
  can't silently redirect you to an impostor host.

  **Only needed for `terraform init`/`init -upgrade`** — once it succeeds,
  the provider binary is cached under `infra/terraform/oci/.terraform/`
  and pinned in `.terraform.lock.hcl`, so ordinary `validate`/`plan`/
  `apply`/`destroy` never re-contact the registry. **Revert once done**
  (delete the hosts entry — it's one line, remove it with any text editor
  or `Set-Content` rewriting the file without that line) rather than
  leaving it indefinitely; re-add it the same way if `.terraform/` ever
  gets wiped or a provider version bumps.

- **`az login --use-device-code` keeps failing with `AADSTS70016:
  Authorization is pending` even though the device-code page was
  reached and signed into in a browser:** this is what happens when the
  CLI's polling loop is driven from a non-interactive wrapper (a script,
  an agent's background tool call) rather than a real interactive
  terminal — repeatedly failed this way even left running 10+ minutes.
  **Fix: run plain `az login` (no `--use-device-code`) directly in your
  own interactive terminal instead** — it opens the normal account/
  tenant picker and completes immediately. Related: `winget install -e
  --id Microsoft.AzureCLI` needs an interactive session too (its UAC
  elevation prompt fails silently, exit code 1602, if nothing can click
  "Yes"), and a terminal already open before the install won't see `az`
  on `PATH` until you open a new one (Windows updates the system `PATH`
  registry value, but a running shell keeps its own stale copy — don't
  mistake that for the install having failed). See
  `infra/terraform/azure/README.md`'s "Prerequisites" for the full
  writeup.

- **The co-located API test console's UI loads a blank white page when
  browsed at a cloud instance's public IP** (e.g.
  `http://<instance-ip>:8090`), even though `curl`-ing the same URL
  returns a normal `200` with real HTML/JS/CSS (confirmed via
  `curl -sI`/`curl -s` against the page and its assets — not a
  networking or deploy problem). Opening the browser's DevTools Console
  shows `TypeError: a browser crypto API is not a function`. **Root cause**:
  browsers only expose `a browser crypto API` in a *secure context* —
  HTTPS, or the literal hostname `localhost`/`127.0.0.1` — never plain
  HTTP to a public IP. The console's frontend calls it on load and
  crashes before rendering anything.

  **Fix — SSH-tunnel the port so the browser sees `localhost` instead of
  the public IP:**
  ```
  ssh -i ~/.ssh/claimfraud_cloud_rsa -L 8090:localhost:8090 ubuntu@<instance-ip>
  ```
  then browse `http://localhost:8090` (not the public IP) in that same
  session. The `-L 8090:localhost:8090` is a local port forward: your
  machine listens on `8090` and relays anything that connects there,
  over the encrypted SSH connection, to `localhost:8090` as seen from
  the instance's side — the browser never talks to the public IP
  directly, so its secure-context check passes. The tunnel only lasts
  as long as that SSH session stays open. `-i` must point at this
  deploy's actual private key (`~/.ssh/claimfraud_cloud_rsa`, not
  whatever key SSH would otherwise try by default) or the connection
  fails with `Permission denied (publickey)` before this even comes up.
  Unrelated endpoints on the same instance (Prometheus, `claims-gateway`'s
  REST API hit with the right HTTP method) aren't affected — this is
  specific to this one frontend calling this one browser API.

- **The co-located API test console's saved/imported requests all fail
  on this cloud deployment** — gRPC calls show `dialing target: context
  deadline exceeded`, REST calls show `dial tcp [::1]:8080: connect:
  connection refused`, and the Kafka panel shows `client has run out of
  available brokers to talk to`. **Root cause**: these saved requests
  target `localhost:<port>` for every service, which is only correct in
  local, host-native dev — where the console and every
  claim-fraud-platform service are all plain processes sharing one
  machine's loopback interface. On this cloud deployment every service,
  **and the console itself**, is its own separate container on the same
  compose network (`docker-compose.deploy.yml` +
  `docker-compose.deploy.console.yml`), so `localhost` inside the
  console's container resolves to the console container alone — not to
  any sibling service.

  **Fix — replace `localhost` with each service's compose service name**
  (same names/ports as `docker-compose.deploy.yml`) in every
  Target/URL/Brokers field before invoking:

  | Field was... | Change to |
  |---|---|
  | `localhost:8080` (ClaimsGateway REST) | `claims-gateway:8080` |
  | `localhost:9091` (Orchestration gRPC) | `orchestration-service:9091` |
  | `localhost:9092` (AddressNormalization gRPC) | `address-normalization-svc:9092` |
  | `localhost:9093` (ModelService gRPC) | `model-service:9093` |
  | `localhost:9094` (TenantConfig gRPC) | `tenant-config-svc:9094` |
  | `localhost:9095` (ClaimantIdHashing gRPC) | `claimant-id-hashing-svc:9095` |
  | `localhost:9096` (PolicyLookup gRPC) | `policy-lookup-svc:9096` |
  | Kafka **Brokers**: `localhost:9092` or `localhost:19092` | `broker:9092` — the container-internal listener; `19092` is the *host*-facing one, irrelevant here since the console isn't on the host |

  Also set the Kafka panel's **Topics** field to the real topic name,
  `claims.realtime` (DECISIONS.md #15) — any placeholder value left over
  from the UI's own default won't match anything actually being
  published. **Click Connect before submitting a claim, not after** —
  the consumer only picks up messages from the topic's latest offset
  going forward, so a claim submitted before connecting never appears.
  A plain hostname typo (e.g. `brokert:9092`) produces the same class of
  DNS-resolution error — double-check spelling before assuming the
  network/listener setup itself is wrong.

- **The console's Docker log-tailing source fails immediately** with
  `exec: "docker": executable file not found in $PATH` (both on "list
  containers" and on actually starting a tail), on this cloud
  deployment. **Fixed — two separate gaps, both resolved:**
  1. The console's own container had no access to the host's Docker
     socket at all. Fixed in this repo:
     `docker-compose.deploy.console.yml` mounts
     `/var/run/docker.sock:/var/run/docker.sock:ro` and sets
     `group_add: ["${DOCKER_GID}"]` — the container's non-root user has
     no access to the socket from the mount alone, since it isn't a
     member of the host's `docker` group by default. `DOCKER_GID` is
     computed fresh at boot (`getent group docker | cut -d: -f3`, in
     every cloud's `cloud-init.yaml.tftpl`), not hardcoded, since the
     actual GID isn't guaranteed stable across hosts/distros (confirmed
     998 on this AWS instance — don't assume that value elsewhere).
  2. This feature also needs an actual `docker` CLI binary reachable
     from inside the console's own container, which its image didn't
     provide. Fixed with a change in the console's own, separate
     project (made with explicit user approval, read-first per the
     standing rule never to touch that repo unassisted) — its image now
     includes one.
  **Both confirmed working live** against the AWS deployment: `docker
  exec <console-container> docker ps` lists every sibling container,
  and starting a tail against `claimfraud-deploy-orchestration-service`
  streamed real log lines matching a claim submitted through the same
  console. If this still fails after a fresh deploy, check both halves
  independently — socket+group access first (`docker exec
  claimfraud-deploy-test-console docker ps` should list containers, not
  error), then whether the console's own image actually has the fix
  (depends on which image tag got pulled).
