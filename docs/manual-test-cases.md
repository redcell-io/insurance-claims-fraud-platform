# Manual test cases — REST, gRPC and Kafka verification

Reusable test cases for claim-fraud-platform's REST, gRPC and Kafka surface.
They are normally run with the API test console, the tool we use for
end-to-end REST and gRPC testing. Each one can also be run with `curl`, any
gRPC client, or a Kafka consumer. Re-run this whole file after any change to
an enrichment service, the DAG config, or Orchestration's dispatch logic,
instead of working out the same calls from scratch each time.

For *why* the platform is built this way, see [DESIGN.md](../DESIGN.md)
and [DECISIONS.md](../DECISIONS.md). For the curl-only smoke test and the
full run order, see [RUNBOOK.md](../RUNBOOK.md).

## Prerequisites

1. All 7 claim-fraud-platform processes running ([RUNBOOK.md](../RUNBOOK.md)
   step 4b), **plus the Kafka broker from step 4a** (`docker compose up -d`)
   for TC-10, or **the `prometheus` container** (same command) for TC-12.
   Kafka connection details:

   | Setting | Value |
   |---|---|
   | Brokers | `localhost:19092` |
   | Topic | `claims.realtime` |
   | Encoding | plain JSON. No Avro or schema registry (see [DECISIONS.md](../DECISIONS.md) #15) |

   Start consuming *before* submitting a claim. A consumer that starts at
   the topic's latest offset won't see a message produced before it
   connected. Full walkthrough: TC-10 below.
2. Optional but useful: tail each service's log. `scripts/start-all.sh`
   writes one file per service. Use absolute paths if your tool resolves
   relative paths somewhere else.

   | Service | Log path |
   |---|---|
   | claims-gateway | `<repo>\logs\claims-gateway.log` |
   | orchestration-service | `<repo>\logs\orchestration-service.log` |
   | tenant-config-svc | `<repo>\logs\tenant-config-svc.log` |
   | model-service | `<repo>\logs\model-service.log` |
   | claimant-id-hashing-svc | `<repo>\logs\claimant-id-hashing-svc.log` |
   | address-normalization-svc | `<repo>\logs\address-normalization-svc.log` |
   | policy-lookup-svc | `<repo>\logs\policy-lookup-svc.log` |

   Start the services before you start tailing, so the files exist.
   `orchestration-service.log` is the most useful single log: it records
   the Kafka publish and every `on_failure` outcome on every request.
   ClaimsGateway logs only on its error paths and on rejected request
   bodies. A successful request leaving no line there is expected.
3. The API test console, if you're using it, must run on a port other than
   `8080`, which ClaimsGateway owns. This repo assumes `8090`. How to run
   the console is documented outside this repo.

## How to read each test case

Every test case states the same fields, in this order:

- **Protocol**: `REST`, `gRPC` or `Kafka`.
- **Endpoint**: the exact gRPC service/method, or HTTP method and path.
- **Port**: the literal `host:port` to target. It is always written out,
  never "same as TC-NN".
- **Proto file**: which `.proto` file(s) a gRPC client needs. gRPC only.
- **Payload**: the exact JSON body to send.
- **Expected response**: what a healthy run returns.
- **Last verified**: the most recent run's actual result and date, so this
  file doubles as a running log.

---

## TC-01 — ClaimsGateway REST, full chain (happy path)

Proves the whole request chain: ClaimsGateway → Orchestration → (claimant
ID hash + address normalization + policy lookup) → Model Service → Kafka
publish.

**Protocol**: REST

**Endpoint**: `POST /v1/claims` (ClaimsGateway), header
`Content-Type: application/json`

**Port**: `localhost:8080`

**Payload**:
```json
{"claim_id":"clm-console-001","product":"auto","event_type":"claim.fnol","policy_number":"POL-123456","claimant_name":"Jane Doe","raw_address":"123 Main St, Springfield, IL 62704"}
```

curl equivalent:
```sh
curl -s -X POST http://localhost:8080/v1/claims -H 'Content-Type: application/json' \
  -d '{"claim_id":"clm-console-001","product":"auto","event_type":"claim.fnol","policy_number":"POL-123456","claimant_name":"Jane Doe","raw_address":"123 Main St, Springfield, IL 62704"}'
```

**Expected response**: `200`, `status:"scored"`, `fraud_score:0.05`,
`model_version:"rules-v1"`,
`normalized_address:"123 MAIN ST, SPRINGFIELD, IL, 62704, US"`. Before
DECISIONS.md #16 this was `0.42`/`"stub-v0"`. Model Service now computes
a real, deterministic score, and `0.05` is what this claim's inputs work
out to (see `internal/scoring/scoring.go`).

**Last verified**: 2026-12-04, via both the API test console and curl,
against a build that includes the code-review fixes (PR #3): `200`,
`status:"scored"`, `fraud_score:0.05`, `model_version:"rules-v1"`. ✅ Exact
match. Earlier runs: 2026-09-18 (curl, `1.73s`, exact match, the first run
after #16); 2026-09-13, 09-11 and 09-10 (all matched the `0.42` stub in
place at the time).

---

## TC-01b — ClaimsGateway REST, malformed or oversized body

Confirms the gateway rejects bad bodies cleanly. Client-facing errors must
be generic: the parser's details go to the gateway log, not to the
response. Bodies are capped at 64 KiB (PR #3).

**Protocol**: REST

**Endpoint**: `POST /v1/claims`

**Port**: `localhost:8080`

**Payload**: either a type mismatch, `{"claim_id": 123}`, or any body over
64 KiB (e.g. a `claim_id` padded to 70,000 characters).

**Expected response**: `400`,
`{"error":"invalid or oversized request body"}`, with no parser details
in the body. `logs/claims-gateway.log` gets a `WARN "invalid claim request
body"` line whose `error` field has the detail (e.g. `http: request body
too large` for the oversized case).

**Last verified**: 2026-12-04, curl against the PR #3 build: both cases
returned `400` with the generic message, and both `WARN` lines appeared in
the gateway log. ✅ Builds from before PR #3 echo the raw parser error
instead.

---

## TC-02 — tenant-config-svc: `GetTenant`

**Protocol**: gRPC

**Endpoint**: `tenantconfig.v1.TenantConfigService/GetTenant`

**Port**: `localhost:9094`

**Proto file**: `proto/tenantconfig/v1/tenant_config.proto`

**Payload**:
```json
{"tenant_id": "acme_insurance"}
```

**Expected response**: `{tenantId:"acme_insurance", displayName:"Acme
Insurance Co", status:"active"}`.

**Last verified**: 2026-09-11. Exact match. ✅

---

## TC-02b — tenant-config-svc: `GetTenant`, unknown tenant

Confirms an unrecognized `tenant_id` returns a clean gRPC error, not an
empty success. See `internal/server/tenantconfig.go`'s
`status.Errorf(codes.NotFound, ...)`.

**Protocol**: gRPC

**Endpoint**: `tenantconfig.v1.TenantConfigService/GetTenant`

**Port**: `localhost:9094`

**Proto file**: `proto/tenantconfig/v1/tenant_config.proto`

**Payload**:
```json
{"tenant_id": "acme_insuranc"}
```
(typo'd: one character short of the real `acme_insurance`)

**Expected response**: `rpc error: code = NotFound desc = tenant
"acme_insuranc" not found`. Since DECISIONS.md #17, tenant-config-svc also
logs a `WARN "get tenant: not found"` line carrying the request's
correlation ID. Before #17 it logged nothing on any path.

**Last verified**: 2026-09-14, with a different unknown ID: got the
expected `NotFound`. ✅ That run predates #17, so the new log line hasn't
been checked live yet.

---

## TC-03 — tenant-config-svc: `GetDagVersion`

**Protocol**: gRPC

**Endpoint**: `tenantconfig.v1.TenantConfigService/GetDagVersion`

**Port**: `localhost:9094`

**Proto file**: `proto/tenantconfig/v1/tenant_config.proto`

**Payload**:
```json
{"tenant_id": "acme_insurance", "product": "auto"}
```

**Expected response**: `{"version": 4}`. This matches
`config/tenants.yaml`'s `dag_versions.auto`, which went from 3 to 4 when
`max_retries` was added to `claim.fnol.yaml`'s enrichment nodes (DECISIONS.md
#17).

**Last verified**: 2026-09-14: `{"version":3}`, correct at the time. ✅
**Stale**: predates the 3→4 bump and hasn't been re-run since.

---

## TC-03b — tenant-config-svc: `GetDagVersion`, missing `product`

Confirms an incomplete request returns a clean gRPC error, not an empty
success or a crash.

**Protocol**: gRPC

**Endpoint**: `tenantconfig.v1.TenantConfigService/GetDagVersion`

**Port**: `localhost:9094`

**Proto file**: `proto/tenantconfig/v1/tenant_config.proto`

**Payload**:
```json
{"tenant_id": "acme_insurance"}
```
(`product` omitted. proto3 defaults it to `""` rather than rejecting the
request.)

**Expected response**: `rpc error: code = NotFound desc = no dag version
configured for tenant "acme_insurance" product ""`. Since DECISIONS.md #17
the server also logs a `WARN "get dag version: not found"` line.

**Last verified**: 2026-09-14. Exact error text. ✅

---

## TC-04 — address-normalization-svc: `Normalize`

**Protocol**: gRPC

**Endpoint**: `addressnorm.v1.AddressNormalizationService/Normalize`

**Port**: `localhost:9092`

**Proto file**: `proto/addressnorm/v1/address_normalization.proto`

**Payload**:
```json
{"correlation_id": "console-test-1", "raw_address": "123 Main St, Springfield, IL 62704"}
```

**Expected response**: a normalized address breakdown with `valid:true`.

**Last verified**: 2026-09-15: exact match,
`{"normalizedAddress":"123 MAIN ST, SPRINGFIELD, IL, 62704, US",
"line1":"123 MAIN ST","city":"SPRINGFIELD","state":"IL",
"postalCode":"62704","country":"US","valid":true}`. ✅

---

## TC-05 — claimant-id-hashing-svc: `HashClaimantId`

**Protocol**: gRPC

**Endpoint**: `claimantidhash.v1.ClaimantIdHashingService/HashClaimantId`

**Port**: `localhost:9095`

**Proto file**: `proto/claimantidhash/v1/claimant_id_hashing.proto`

**Payload**:
```json
{"correlation_id": "console-test-1", "claimant_name": "Jane Doe"}
```

**Expected response**: a 64-hex-character SHA-256 hash in
`claimantIdHash`, the same on every call with the same `claimant_name`.
Case and whitespace are normalized first (see
[DECISIONS.md](../DECISIONS.md) #12).

**Last verified**: 2026-09-18:
`7b9d77204ff21b167f8936bf0deefef40eee95574b6c9432fa890e5b6135065f`,
identical to the 2026-09-11 and 2026-09-10 runs. ✅

---

## TC-06 — policy-lookup-svc: `LookupPolicy`, known policy

**Protocol**: gRPC

**Endpoint**: `policylookup.v1.PolicyLookupService/LookupPolicy`

**Port**: `localhost:9096`

**Proto file**: `proto/policylookup/v1/policy_lookup.proto`

**Payload**:
```json
{"correlation_id": "console-test-1", "policy_number": "POL-123456"}
```

**Expected response**: `{"found":true, "status":"active",
"coverageType":"full"}`.

**Last verified**: 2026-09-15. Exact match. ✅

---

## TC-07 — policy-lookup-svc: `LookupPolicy`, unknown policy

Confirms an unrecognized policy number is a normal *response*, not an RPC
error. See [DECISIONS.md](../DECISIONS.md) #13.

**Protocol**: gRPC

**Endpoint**: `policylookup.v1.PolicyLookupService/LookupPolicy`

**Port**: `localhost:9096`

**Proto file**: `proto/policylookup/v1/policy_lookup.proto`

**Payload**:
```json
{"correlation_id": "console-test-2", "policy_number": "POL-BOGUS-999"}
```

**Expected response**: `found` absent or false, `status:"unknown"`, no RPC
error. Any policy number missing from `PolicyLookup.java`'s
`KNOWN_POLICIES` behaves the same way.

**Last verified**: 2026-09-15, with `policy_number: "POL"`:
`{"status":"unknown"}`, no error. ✅

---

## TC-08 — model-service: `Score`

**Protocol**: gRPC

**Endpoint**: `model.v1.ModelService/Score`

**Port**: `localhost:9093`

**Proto file**: `proto/model/v1/model.proto`

**Payload**:
```json
{"correlation_id": "console-test-1", "features": {"tenant_id": "acme_insurance"}}
```

**Expected response**: `{"score":0.50, "modelVersion":"rules-v1"}`. Only
`tenant_id` is set, so every formula default applies, and each default is
the riskiest value (DESIGN.md §9, "trained-in defaults, not nulls"):
`0.05` base + `0.30` (no `policy_status`) + `0.05` (no
`policy_coverage_type`) + `0.10` (no `address_valid`) = `0.50`. Before
DECISIONS.md #16 this returned the `0.42`/`stub-v0` stub.

**Last verified**: 2026-09-18: `score:0.5, model_version:"rules-v1"`. ✅

---

## TC-09 — OrchestrationService: `ProcessClaim` via direct gRPC

Exercises Orchestration's real DAG logic directly, not through TC-01's
REST path. `claims.v1.ClaimEvent` deliberately has no `tenant_id` field.
The tenant travels as `x-tenant-id` gRPC metadata, which ClaimsGateway's
interceptor normally adds (see [DESIGN.md](../DESIGN.md) §8), so a direct
call must set that metadata itself.

**Protocol**: gRPC

**Endpoint**: `orchestration.v1.OrchestrationService/ProcessClaim`

**Port**: `localhost:9091`

**Proto file**: `proto/orchestration/v1/orchestration.proto`, which imports
`proto/claims/v1/claims.proto`. Load both, with `orchestration.proto` as
the entry file.

**Metadata** (sent as gRPC headers, not in the request body):
```
x-tenant-id: acme_insurance
x-correlation-id: tc09-test-1
```

**Payload**:
```json
{"claim": {"claim_id": "clm-console-002", "product": "auto", "event_type": "claim.fnol", "policy_number": "POL-123456", "claimant_name": "Jane Doe", "raw_address": "123 Main St, Springfield, IL 62704"}}
```

**Expected response**: the same result as TC-01: `status:"scored"`,
`fraud_score:0.05`, `model_version:"rules-v1"`, with `correlationId`
echoing the metadata value.

**Last verified**: 2026-12-04, via the API test console, against the PR #3
build:
```json
{"claimId":"clm-console-002","correlationId":"tc09-verify-1","status":"scored","normalizedAddress":"123 MAIN ST, SPRINGFIELD, IL, 62704, US","fraudScore":0.05,"modelVersion":"rules-v1"}
```
✅ Exact match, and the resulting Kafka message landed with the same
correlation ID. First verified 2026-09-16, with the same result.

If you get `NotFound: tenant ""`, the `x-tenant-id` metadata didn't reach
the service. Check that your client actually sends it.

---

## TC-10 — Kafka: scored claim published to `claims.realtime`

Confirms the `publish` DAG node's real Kafka publish (DECISIONS.md #15)
lands a message on the broker.

**Protocol**: Kafka

**Endpoint**: topic `claims.realtime`

**Port**: `localhost:19092`. This is the broker from RUNBOOK.md step 4a.
It's not `9092`, which address-normalization-svc's gRPC server owns.

**Proto file**: none. Messages are plain JSON (DECISIONS.md #15).

**Payload**: none to send. This test case *observes* a message produced
by TC-01 (or any other successful claim submission):
1. Start a consumer on `claims.realtime` at `localhost:19092`, using the
   API test console or any Kafka client.
2. Run TC-01.
3. Watch the message arrive.

Alternatively, read the last few messages straight from the broker
container afterwards:
```sh
docker exec claimfraud-broker rpk topic consume claims.realtime -o -3 -n 3 -f '%k %v\n'
```
(On Git Bash, prefix with `MSYS_NO_PATHCONV=1`. The container is named
`claimfraud-deploy-broker` on the deploy stack.)

**Expected response**: a JSON message keyed by `tenant_id`
(`acme_insurance`), with `claim_id` and `correlation_id` matching the
claim just submitted, `status:"scored"`, `fraud_score:0.05` and
`model_version:"rules-v1"`.

**Last verified**: 2026-12-04, via `rpk topic consume` after the TC-01 and
TC-09 runs against the PR #3 build. All three claims landed, keyed
`acme_insurance`, each with the right `correlation_id`, `status:"scored"`,
`fraud_score:0.05` and `model_version:"rules-v1"`. ✅ Earlier runs:
2026-09-18 (offset 15, exact match); 2026-09-13 and 09-11 (matched the
`0.42` stub in place at the time).

---

## TC-11 — Orchestration: a stopped downstream service degrades within bounded time, not indefinitely

Proves `Node.TimeoutMs` really bounds a downstream call, and that
`max_retries: 1` really retries once before `on_failure` takes over
(DECISIONS.md #17). It reuses TC-01's REST path. The point is *timing*,
not the response shape.

**Protocol**: REST

**Endpoint**: `POST /v1/claims`

**Port**: `localhost:8080`

**Payload**: same as TC-01.

**Steps**:
1. With the full stack up, stop only `policy-lookup-svc` (Ctrl+C its
   terminal, or kill its PID; see RUNBOOK.md step 6, e.g.
   `Get-NetTCPConnection -LocalPort 9096`).
2. Submit a claim and time the request.
3. Check `logs/orchestration-service.log` for the `policy_lookup` node's
   outcome.

**Expected response**: `200` in bounded time. With `policy_lookup`'s
`timeout_ms: 40` and `max_retries: 1`, each of the (up to) 2 attempts is
capped at 40ms. Expect `status:"degraded"` (from `on_failure: degrade`),
with `fraud_score` still present. The log shows two attempts, then
`"msg":"dag node failed, continuing"` with
`"node":"policy_lookup","on_failure":"degrade"`.

**Last verified**: 2026-09-23: `200`, **39ms total**,
`status:"degraded"`, `fraud_score:0.4`. ✅ Exactly 2 fast
`Unavailable` attempts, then the expected log line, then `model_score` and
`publish` completed normally. After a restart, `status:"scored"` came back
once the gRPC client reconnected.

**Two real bugs found while building this** (DECISIONS.md #17):
1. `grpc.NewClient` dials lazily, so a cold connection's handshake
   competed with the first request's `timeout_ms`. Fixed with
   `telemetry.WarmUp`, which waits up to 5s for `Ready` before serving.
2. kafka-go's `Writer` defaults to a 1-second `BatchTimeout`, which caused
   every historical "~1s" TC-01/TC-10 duration. Fixed with
   `BatchTimeout: 10ms`.

A downstream service that restarts *after* orchestration-service has
connected still takes a few seconds to recover, because of gRPC client
reconnect backoff. That's expected.

---

## TC-12 — every service's `/metrics` endpoint is live and scraped

Proves `RecordRequest` (called from both `UnaryServerInterceptor` and
`UnaryClientInterceptor`) produces `grpc_requests_total` and
`grpc_request_duration_seconds` samples on every service, and that the
`prometheus` container can reach all 7 of them (DECISIONS.md #18).

**Protocol**: HTTP (Prometheus exposition format, not JSON)

**Endpoint**: `GET /metrics`. On claims-gateway it shares the mux with
`/healthz`. Every other service has its own dedicated listener.

**Port**: the gRPC port **+100** for every service except claims-gateway,
which uses its REST port:

| Service | `/metrics` port |
|---|---|
| claims-gateway | `8080` |
| orchestration-service | `9191` |
| address-normalization-svc | `9192` |
| model-service | `9193` |
| tenant-config-svc | `9194` |
| claimant-id-hashing-svc | `9195` |
| policy-lookup-svc | `9196` |

**Payload**: none (`GET`, no body).

**Steps**:
1. With the full stack and `prometheus` up, submit at least one claim
   (TC-01).
2. `curl -s http://localhost:<port>/metrics` against each service above,
   and look for `grpc_requests_total` and `grpc_request_duration_seconds`.
3. Open `http://localhost:9090/targets` and confirm all 7 jobs (named in
   `config/prometheus.yml`) are `UP`.

**Expected response**: exposition text containing both metric families,
labelled `method`/`tenant_id`/`status` (counter) or `method`/`tenant_id`
(histogram), e.g.
`grpc_requests_total{method="/orchestration.v1.OrchestrationService/ProcessClaim",status="ok",tenant_id="acme_insurance"} 1`.
All 7 targets `UP`.

**Last verified**: 2026-12-04, partial: the PR #3 builds of
claims-gateway and orchestration-service (on spare ports) both exposed
correctly labelled samples. ✅ Last full run 2026-11-14: all 7 services
exposed both families, all 7 Prometheus targets were `up`, and a live
PromQL query round-tripped. One claim submitted ~5s after
`start-all.sh` failed with `DeadlineExceeded` before the Java services had
finished starting. That's the reconnect timing TC-11 describes, not a bug.

---

## History of this file

- **2026-09-10**: first full run. TC-01 through TC-08 all passed back to
  back.
- **2026-09-11**: TC-01 to TC-05, TC-07 and TC-09 re-verified. Every test
  case was reformatted to a fixed field order, with **Port** always a
  literal `host:port`.
- **2026-09-13**: **Protocol** added as its own field. The old "Proto" field
  was renamed **Proto file** so the two aren't confused.
- **2026-09-14**: TC-02b and TC-03b formalized from earlier ad-hoc notes.
  TC-03's expected version was corrected. Found that tenant-config-svc
  logged nothing and didn't receive correlation IDs. Fixed in the
  observability pass (DECISIONS.md #17).
- **2026-09-16**: TC-09 became a real pass/fail test, now that direct gRPC
  calls can carry the `x-tenant-id` metadata.
- **2026-12-04**: TC-01b added for the PR #3 gateway hardening. Details
  about how the test tooling itself works were removed from this file.
  The public repo describes the API test console only by name and purpose.
