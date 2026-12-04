# Code Review — 2026-12-03

> **Status:** findings 1–4 fixed in [#3](https://github.com/redcell-io/insurance-claims-fraud-platform/pull/3). Findings 5–7 open. Line numbers reflect the code as of this review and may have drifted.

Read-only code-quality review of the claim-fraud-platform monorepo, run with the `code-improver` agent.

**Scope:** Java service source under `services/*-svc/src/main/java` (and tests), Go source under `services/*/cmd`, `services/*/internal` and `pkg/telemetry`, `.github/workflows/ci.yml`, and the AWS Terraform module, environments and bootstrap. Generated protobuf stubs, `target/` and vendored binaries were skipped.

**Not flagged (deliberate):** the gRPC services that run as non-web Spring Boot apps start the gRPC server by hand and block on a non-daemon thread to keep the JVM alive.

**Verification:** finding 1 was checked against the source after the review and confirmed. The other findings are as the agent reported them.

## Top 5

| # | Location | Change | Severity |
|---|----------|--------|----------|
| 1 | `orchestration-service/internal/dag/executor.go:190-203` | Make `model_score`'s failure handling match what it logs | High (correctness) |
| 2 | `claims-gateway/internal/handler/claims.go:74` | Cap the request body size on the public REST endpoint | Medium (security) |
| 3 | `claims-gateway/cmd/gateway/main.go:46` | Set server timeouts instead of using zero-value defaults | Medium (security) |
| 4 | `claims-gateway/internal/handler/claims.go:75` | Stop echoing raw decode errors to the client | Low (security) |
| 5 | `orchestration-service/internal/dag/loader.go:37-64` | Cache the DAG config instead of reading it from disk on every request | Low–Medium (performance) |

---

## 1. `model_score` skip/degrade can't take effect

**File:** `services/orchestration-service/internal/dag/executor.go:190-203`

**Problem:** suppose a DAG config sets `on_failure: skip` or `on_failure: degrade` on the `model_score` node and that node fails. `nodeFailureHandled` logs `"dag node failed, continuing"` and the loop moves on with `continue`. But `scoreResp` is still `nil`, so the check right after the loop returns `dag: no model_score result produced`. The request fails anyway, after a log line that said it would continue.

Nothing triggers this today because `claim.fnol.yaml` v3 (mirrored in `testConfig()`) leaves `model_score` on the default `fail_fast`. It will catch whoever next relies on the `on_failure` behaviour described in DESIGN.md §6.1. There is also no skip/degrade test for this node, unlike the other three nodes.

**Current:**

```go
resp, err := callWithResilience(ctx, cfg, node, func(ctx context.Context) (*modelv1.ScoreResponse, error) {
    return e.Model.Score(ctx, correlationID, features)
})
if err != nil {
    if !nodeFailureHandled(logger, node, err) {
        return nil, err
    }
    continue
}
scoreResp = resp
// ...
if scoreResp == nil {
    return nil, fmt.Errorf("dag: no model_score result produced")
}
```

**Improved:**

```go
resp, err := callWithResilience(ctx, cfg, node, func(ctx context.Context) (*modelv1.ScoreResponse, error) {
    return e.Model.Score(ctx, correlationID, features)
})
if err != nil {
    if !nodeFailureHandled(logger, node, err) {
        return nil, err
    }
    // model_score has no safe "degraded score" fallback today — treat
    // skip/degrade as fail_fast here explicitly, rather than letting a
    // misleading "continuing" log be followed by an unconditional error.
    return nil, fmt.Errorf("dag: model_score failed and has no fallback score (on_failure=%s): %w", node.EffectiveOnFailure(), err)
}
scoreResp = resp
```

**Alternative:** if a degraded score is wanted instead, build a default score here and set `status = "degraded"`. Either way, the behaviour should match what the log line says. Add a test for the skip/degrade case on this node.

---

## 2. No request body size limit on the public REST endpoint

**File:** `services/claims-gateway/internal/handler/claims.go:74`

**Problem:** `SubmitClaim` is the platform's only public HTTP endpoint (DESIGN.md §8). `json.NewDecoder(r.Body).Decode(&req)` reads a body of any size. Auth isn't wired up yet, so any client can send a very large body and use up the service's memory.

**Current:**

```go
var req claimRequest
if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
    writeError(w, http.StatusBadRequest, "invalid request body: "+err.Error())
    return
}
```

**Improved:**

```go
const maxClaimBodyBytes = 64 * 1024 // a claim payload has no business being larger than this

r.Body = http.MaxBytesReader(w, r.Body, maxClaimBodyBytes)
var req claimRequest
if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
    writeError(w, http.StatusBadRequest, "invalid or oversized request body")
    return
}
```

---

## 3. `http.ListenAndServe` has no timeouts

**File:** `services/claims-gateway/cmd/gateway/main.go:46`

**Problem:** `ListenAndServe` creates a server with no `ReadTimeout`, `WriteTimeout` or `IdleTimeout`. That leaves it open to Slowloris-style attacks, where a client sends bytes very slowly and holds a handler open indefinitely. This is the gateway's only public listener.

**Current:**

```go
logger.Info("claims-gateway starting", "http_addr", httpAddr, ...)
if err := http.ListenAndServe(httpAddr, mux); err != nil {
    log.Fatalf("claims-gateway server failed: %v", err)
}
```

**Improved:**

```go
srv := &http.Server{
    Addr:              httpAddr,
    Handler:           mux,
    ReadHeaderTimeout: 5 * time.Second,
    ReadTimeout:       10 * time.Second,
    WriteTimeout:      orchestrationTimeout + 2*time.Second,
    IdleTimeout:       60 * time.Second,
}
logger.Info("claims-gateway starting", "http_addr", httpAddr, ...)
if err := srv.ListenAndServe(); err != nil {
    log.Fatalf("claims-gateway server failed: %v", err)
}
```

---

## 4. Decode error text is sent back to the client

**File:** `services/claims-gateway/internal/handler/claims.go:75`

**Problem:** `err.Error()` from `json.Decode` goes straight into the HTTP response. It isn't sensitive here, but the same pattern on another endpoint could expose internal details such as file paths or wrapped database errors. Log the detail on the server and send the caller a generic message.

**Current:**

```go
if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
    writeError(w, http.StatusBadRequest, "invalid request body: "+err.Error())
    return
}
```

**Improved:**

```go
if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
    h.log(r.Context()).Warn("invalid claim request body", "error", err)
    writeError(w, http.StatusBadRequest, "invalid request body")
    return
}
```

Combine this with finding 2.

---

## 5. DAG config is re-read from disk on every request

**File:** `services/orchestration-service/internal/dag/loader.go:37-64`

**Problem:** `Load` calls `os.ReadFile` and parses the YAML on every `ProcessClaim`, with no in-memory cache. DESIGN.md §6.1 calls for caching the compiled DAG and evicting it on update. The file's own doc comment already notes the gap as deliberately deferred. It is still the most concrete performance item in the Go code.

**Current:**

```go
path := filepath.Join(l.ConfigDir, tenantID, product, eventType+".yaml")
data, err := os.ReadFile(path)
// ...
var cfg Config
if err := yaml.Unmarshal(data, &cfg); err != nil { ... }
```

**Improved (sketch):**

```go
type Loader struct {
    TenantConfig DagVersionResolver
    ConfigDir    string
    Logger       *slog.Logger
    cache        sync.Map // key: "tenant:product:eventType:version" -> *Config
}
// Load: check cache keyed by (tenantID, product, eventType, wantVersion) before
// hitting disk; invalidate on the dag-config.updated Kafka event per DESIGN.md §6.1.
```

---

## 6. gRPC/metrics code copied across the Java services

**Files:** `services/*-svc/src/main/java/.../grpc/{GrpcServerLifecycle,MetricsConfig,MetricsServerLifecycle,GrpcMetricsInterceptor}.java`

**Problem:** these four classes are identical in `address-normalization-svc`, `claimant-id-hashing-svc` and `policy-lookup-svc`. The only differences are the injected gRPC service type and the default port. The in-repo comments say a shared starter should wait until more services exist. That threshold has now been passed.

**Suggestion:** no change now. When a fourth Java service is added, extract these into a shared module, e.g. `pkg/java-grpc-runtime`.

---

## 7. Fully qualified name instead of an import

**File:** `services/address-normalization-svc/src/main/java/io/redcell/addressnorm/AddressNormalizer.java:50`

**Problem:** the rest of the file imports `java.util` types, but `java.util.Arrays.copyOf` is written out in full.

**Current:**

```java
String state = stateZip.length > 1
        ? String.join(" ", java.util.Arrays.copyOf(stateZip, stateZip.length - 1)).toUpperCase(Locale.ROOT)
        : "";
```

**Improved:**

```java
import java.util.Arrays;
// ...
String state = stateZip.length > 1
        ? String.join(" ", Arrays.copyOf(stateZip, stateZip.length - 1)).toUpperCase(Locale.ROOT)
        : "";
```

---

## Terraform / CI

No issues worth acting on. `infra/terraform/aws` (module, dev/staging/prod and bootstrap) and `.github/workflows/ci.yml` already explain their trade-offs in comments:

- random-suffixed state bucket, with SSE and a public-access block
- PAY_PER_REQUEST lock table
- `fail-fast: false` matrices
- Go/Java toolchain versions pinned to match local dev

`deploy.yml` doesn't exist yet, so it wasn't reviewed.
