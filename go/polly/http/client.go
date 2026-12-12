package http

import (
	"compress/gzip"
	"context"
	"crypto/tls"
	"fmt"
	"net/http"
	"time"

	"github.com/hashicorp/go-retryablehttp"
)

// TokenSource yields the current token to authenticate with, for credentials which expire and are renewed.
type TokenSource func(ctx context.Context) (string, error)

type tokenTransport struct {
	token   string
	source  TokenSource
	wrapped http.RoundTripper
}

func (t *tokenTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	token := t.token
	if t.source != nil {
		var err error
		if token, err = t.source(req.Context()); err != nil {
			return nil, err
		}
	}

	// Clone so we never mutate the caller's request.
	attempt := req.Clone(req.Context())
	attempt.Header.Set("Authorization", "Token "+token)
	attempt.Header.Set("Accept-Encoding", "gzip")

	resp, err := t.wrapped.RoundTrip(attempt)
	if err != nil {
		return nil, err
	}

	// Transparently decompress gzip responses.
	if resp.Header.Get("Content-Encoding") == "gzip" {
		gr, err := gzip.NewReader(resp.Body)
		if err != nil {
			_ = resp.Body.Close()
			return nil, err
		}
		resp.Body = gr
		resp.Header.Del("Content-Encoding")
	}

	return resp, nil
}

// checkRetry mirrors the original retry policy:
//   - transport errors → retry
//   - 5xx + GET/HEAD   → retry (returns error on exhaustion)
//   - 5xx + other      → immediate permanent error
//   - everything else  → no retry
func checkRetry(ctx context.Context, resp *http.Response, err error) (bool, error) {
	if ctx.Err() != nil {
		return false, ctx.Err()
	}

	if err != nil {
		return true, err
	}

	if resp.StatusCode >= 500 {
		statusErr := fmt.Errorf("server returned status %d", resp.StatusCode)
		if resp.Request == nil || (resp.Request.Method != http.MethodGet && resp.Request.Method != http.MethodHead) {
			return false, statusErr // non-idempotent: fail immediately
		}
		return true, statusErr // idempotent: keep retrying
	}

	return false, nil
}

// errorHandler ensures a nil response is returned alongside any error so
// callers never have to deal with a (non-nil resp, non-nil err) pair.
func errorHandler(resp *http.Response, err error, _ int) (*http.Response, error) {
	if resp != nil {
		_ = resp.Body.Close()
	}
	return nil, err
}

// newRetryableClient is the testable constructor; tests pass small wait values.
func newRetryableClient(transport http.RoundTripper, retryMax int, retryWaitMin, retryWaitMax time.Duration) *http.Client {
	rc := retryablehttp.NewClient()
	rc.RetryMax = retryMax
	rc.RetryWaitMin = retryWaitMin
	rc.RetryWaitMax = retryWaitMax
	rc.CheckRetry = checkRetry
	rc.ErrorHandler = errorHandler
	rc.Logger = nil // disable logging
	rc.HTTPClient = &http.Client{Transport: transport}
	return rc.StandardClient()
}

func NewHttpClient(token string, insecureSkipTLSVerify ...bool) *http.Client {
	transport := &tokenTransport{token: token, wrapped: baseTransport(insecureSkipTLSVerify...)}
	return newRetryableClient(transport, 3, 1*time.Second, 10*time.Second)
}

// NewHttpClientWithSource is NewHttpClient for credentials which are renewed: every request asks the source for the current
// token.
func NewHttpClientWithSource(source TokenSource, insecureSkipTLSVerify ...bool) *http.Client {
	transport := &tokenTransport{source: source, wrapped: baseTransport(insecureSkipTLSVerify...)}
	return newRetryableClient(transport, 3, 1*time.Second, 10*time.Second)
}

func baseTransport(insecureSkipTLSVerify ...bool) *http.Transport {
	transport := http.DefaultTransport.(*http.Transport).Clone()
	if len(insecureSkipTLSVerify) > 0 && insecureSkipTLSVerify[0] {
		transport.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} //nolint:gosec
	}
	return transport
}
