package handler

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// These cases are all rejected before any downstream call, so the handler
// needs no TenantConfig/Orchestration clients.

func decodeError(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	var body errorResponse
	if err := json.NewDecoder(rec.Body).Decode(&body); err != nil {
		t.Fatalf("decode error response: %v", err)
	}
	return body.Error
}

func TestSubmitClaimRejectsOversizedBody(t *testing.T) {
	// Valid JSON, just too big: a single field padded past the cap.
	body := `{"claim_id":"` + strings.Repeat("x", maxClaimBodyBytes) + `"}`
	req := httptest.NewRequest(http.MethodPost, "/v1/claims", strings.NewReader(body))
	rec := httptest.NewRecorder()

	(&ClaimsHandler{}).SubmitClaim(rec, req)

	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want %d", rec.Code, http.StatusBadRequest)
	}
	if got := decodeError(t, rec); got != "invalid or oversized request body" {
		t.Errorf("error = %q, want %q", got, "invalid or oversized request body")
	}
}

func TestSubmitClaimDoesNotEchoDecodeError(t *testing.T) {
	req := httptest.NewRequest(http.MethodPost, "/v1/claims", strings.NewReader(`{"claim_id": 123}`))
	rec := httptest.NewRecorder()

	(&ClaimsHandler{}).SubmitClaim(rec, req)

	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want %d", rec.Code, http.StatusBadRequest)
	}
	// The raw decoder error names the Go type ("cannot unmarshal number
	// into Go struct field ...") — that detail belongs in logs only.
	if got := decodeError(t, rec); strings.Contains(got, "unmarshal") || strings.Contains(got, "Go struct") {
		t.Errorf("error = %q, want generic message without decoder internals", got)
	}
}

func TestSubmitClaimRejectsMissingRequiredFields(t *testing.T) {
	req := httptest.NewRequest(http.MethodPost, "/v1/claims", strings.NewReader(`{"claim_id":"clm-1"}`))
	rec := httptest.NewRecorder()

	(&ClaimsHandler{}).SubmitClaim(rec, req)

	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want %d", rec.Code, http.StatusBadRequest)
	}
}
