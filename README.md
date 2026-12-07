# Insurance Fraud-Detection Platform

Multi-tenant insurance claims fraud/risk-scoring platform. See [DESIGN.md](DESIGN.md)
for the full architecture, [DECISIONS.md](DECISIONS.md) for why it's being
built in this order and what's been simplified at each layer,
[docs/dag-request-flow.md](docs/dag-request-flow.md) for a file-by-file trace
of what calls what for a single claim submission,
[docs/manual-test-cases.md](docs/manual-test-cases.md) for reusable
REST/gRPC test cases (request/response/expected-result, re-runnable via a
console tool or raw curl), and
**[RUNBOOK.md](RUNBOOK.md) for how to build, run, test, and troubleshoot it**.

## Status

Walking skeleton done. Layer 2a (Tenant Config Service + config-driven DAG
execution engine, replacing the hardcoded tenant and hardcoded DAG) done.
Done with **all three Java enrichment services** from DESIGN.md §4:
Claimant ID Hashing and Policy Lookup joined Address Normalization in the
DAG's "enrichment" group — both thin slices (static-salt hash, fixture-backed
lookup). The `publish` stage now does a **real Kafka publish** (Redpanda via
`docker-compose.yml`, JSON to `claims.realtime`, `on_failure: skip`),
replacing the log-only stub — see [DECISIONS.md](DECISIONS.md) #15 for why
JSON rather than Protobuf + schema registry. Model Service now returns a
**real, deterministic, feature-driven score** (not a hardcoded value) via
a hand-weighted formula, not ONNX/ML yet — see
[DECISIONS.md](DECISIONS.md) #16. Structured JSON logging plus DAG-node
timeout/retry enforcement landed next (resilience/observability, thin
slice — [DECISIONS.md](DECISIONS.md) #17), followed by **Prometheus RED
metrics** — every service exposes `/metrics`, scraped by a new
`prometheus` container — see [DECISIONS.md](DECISIONS.md) #18.
All 7 services are now **fully containerized** for a demo-grade VM
deploy (`docker-compose.deploy.yml`, a Dockerfile per service —
[DECISIONS.md](DECISIONS.md) #19), with a cold-reconnect/idle-timeout
502 fixed along the way (#20). **Terraform scaffolding for the actual
OCI deployment** now exists under
[infra/terraform/oci/](infra/terraform/oci/README.md) — provisions the
VM + networking, with images built locally and pushed to OCIR rather
than built on the VM (see [DECISIONS.md](DECISIONS.md) #21) — but
hasn't been applied against a real OCI account yet. OpenTelemetry
tracing/Jaeger and Grafana dashboards are still deferred. See
[DECISIONS.md](DECISIONS.md) for the rest of what's still deferred
(batch flow, real ONNX/ML inference, and layer 2's own remaining scope:
Postgres, transactional outbox, Kafka cache invalidation, JSON Schema
validation, API-key auth). A `.claude/skills/verify-changes/` skill now
formalizes running unit/integration/console tests on a change, and
surfaced real test-coverage gaps (`claims-gateway`/`tenant-config-svc`
have zero unit tests, the integration catalog is happy-path only) —
see [DECISIONS.md](DECISIONS.md) #24 for the tracked backlog.

## Repo layout

```
claim-fraud-platform/
├── DESIGN.md                       # architecture design doc
├── DECISIONS.md                     # running log of build decisions + rationale
├── RUNBOOK.md                        # how to build, run, test, troubleshoot
├── docker-compose.yml               # local dev infra: broker + prometheus (host-native services)
├── docker-compose.deploy.yml         # fully-containerized stack (demo-grade VM deploy, builds locally)
├── docker-compose.deploy.images.yml  # override: pre-built OCIR images instead of build: (used on the VM)
├── docker-compose.deploy.console.yml # override: co-locates the API test console on the VM (DECISIONS.md #26)
├── .github/workflows/ci.yml          # go vet/go test + mvn test per module on every push and PR
├── infra/terraform/                  # Terraform: one VM + networking per cloud (no per-service Dockerfiles here — they live in services/*/)
│   ├── oci/                         # OCI (DECISIONS.md #21; blocked on Ampere A1 capacity)
│   ├── azure/                       # Azure (built, not yet applied)
│   ├── aws/                         # AWS: bootstrap/ (state backend) + environments/{dev,staging,prod}/
│   ├── modules/aws-single-instance/ # shared module the three AWS environments call
│   └── shared.tfvars.example        # SSH key + OCIR credentials shared across clouds
├── scripts/
│   ├── start-all.sh                 # host-native dev loop — all 7 services
│   ├── build-and-push-oci.sh        # builds all 7 images (arm64, or amd64 via PLATFORM), pushes to OCIR
│   ├── teardown-cloud.sh            # terraform destroy for a given cloud/environment
│   └── *watchdog*.ps1               # optional local watchdog that destroys forgotten cloud deploys
├── proto/                           # shared .proto contracts (single source of truth)
├── config/                          # tenant + DAG config YAML (shared, not nested in a service)
│   ├── tenants.yaml
│   ├── prometheus.yml               # scrape config: host-native dev loop (host.docker.internal)
│   ├── prometheus.docker.yml        # scrape config: docker-compose.deploy.yml (compose service names)
│   └── dag/{tenant_id}/{product}/{event_type}.yaml
├── pkg/telemetry/                   # shared Go logging + gRPC interceptors + Prometheus metrics
├── services/
│   ├── claims-gateway/              # Go — REST ingress, REST→gRPC bridge
│   ├── orchestration-service/       # Go — executes the config-driven enrichment DAG
│   ├── tenant-config-svc/           # Go — tenant status + DAG version resolution
│   ├── claimant-id-hashing-svc/     # Java 25 / Spring Boot / Maven — enrichment
│   ├── address-normalization-svc/   # Java 25 / Spring Boot / Maven — enrichment
│   ├── policy-lookup-svc/           # Java 25 / Spring Boot / Maven — enrichment
│   └── model-service/               # rules-based fraud-scoring (not ML yet)
│       # each service/*/Dockerfile builds that service for docker-compose.deploy.yml
└── docs/                            # manual test catalog, review reports (docs/reviews/)
```

A React frontend is part of the target design (DESIGN.md §2) but not
started; there is no `frontend/` folder yet.

## Prerequisites

- Go 1.25+ (the local SDK must actually be ≥1.25, not just auto-toolchained)
- Java 25 (Temurin) + Maven 3.9+
- Docker (for the Kafka broker via `docker-compose.yml`; Postgres not wired
  in yet)

## Running, testing, troubleshooting

See **[RUNBOOK.md](RUNBOOK.md)** — build/regenerate-proto steps, the run
order for all seven services, a smoke-test curl, how to run the Go and Java
test suites, and fixes for the gotchas already hit while building this
(gopls/toolchain mismatch, Spring Boot gRPC daemon-thread exit).
