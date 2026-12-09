package proxy

import (
	"net/http"
	"strconv"
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
)

func TestRetryAfter(t *testing.T) {
	now := time.Date(2026, 12, 1, 17, 23, 59, 0, time.UTC)
	cases := []struct {
		name   string
		header http.Header
		want   time.Duration
		ok     bool
	}{
		{"none", http.Header{"Content-Type": {"application/json"}}, 0, false},
		{"retry-after seconds", http.Header{"Retry-After": {"7"}}, 7 * time.Second, true},
		{"retry-after date", http.Header{"Retry-After": {"Tue, 01 Dec 2026 17:24:29 GMT"}}, 30 * time.Second, true},
		{"retry-after-ms", http.Header{"Retry-After-Ms": {"1500"}}, 1500 * time.Millisecond, true},
		{"kong", kongRateLimitHeaders, 9 * time.Second, true},
		{"explicit wins over reset", http.Header{"Retry-After": {"2"}, "X-Ai-Ratelimit-Reset": {"60"}}, 2 * time.Second, true},
		{"kong resets only", http.Header{
			"Ratelimit-Remaining":                       {"89"},
			"Ratelimit-Reset":                           {"1"},
			"X-Ai-Ratelimit-Remaining-Minute-Anthropic": {"0"},
			"X-Ai-Ratelimit-Reset-Minute-Anthropic":     {"9"},
		}, 9 * time.Second, true},
		{"limits with headroom are ignored", http.Header{"Ratelimit-Remaining": {"89"}, "Ratelimit-Reset": {"1"}}, 0, false},
		{"openai durations", http.Header{
			"X-Ratelimit-Remaining-Requests": {"10"},
			"X-Ratelimit-Reset-Requests":     {"6m0s"},
			"X-Ratelimit-Remaining-Tokens":   {"0"},
			"X-Ratelimit-Reset-Tokens":       {"1.5s"},
		}, 1500 * time.Millisecond, true},
		{"anthropic timestamps", http.Header{
			"Anthropic-Ratelimit-Tokens-Remaining": {"0"},
			"Anthropic-Ratelimit-Tokens-Reset":     {"2026-12-01T17:24:09Z"},
		}, 10 * time.Second, true},
		{"unix timestamp reset", http.Header{"X-Ratelimit-Remaining": {"0"}, "X-Ratelimit-Reset": {strconv.FormatInt(now.Unix()+60, 10)}}, time.Minute, true},
		{"unix millis reset", http.Header{"X-Ratelimit-Remaining": {"0"}, "X-Ratelimit-Reset": {strconv.FormatInt(now.UnixMilli()+1500, 10)}}, 1500 * time.Millisecond, true},
		{"past unix timestamp", http.Header{"X-Ratelimit-Remaining": {"0"}, "X-Ratelimit-Reset": {strconv.FormatInt(now.Unix()-60, 10)}}, 0, true},
		{"overflowing number", http.Header{"Retry-After": {"1e300"}}, 0, false},
		{"garbage", http.Header{"Retry-After": {"soon"}}, 0, false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, ok := retryAfter(tc.header, now)
			assert.Equal(t, tc.ok, ok)
			assert.Equal(t, tc.want, got)
		})
	}
}

func TestIsRateLimitHeader(t *testing.T) {
	for _, h := range []string{"Retry-After", "Retry-After-Ms", "X-RateLimit-Remaining", "Ratelimit-Reset", "X-Ai-Ratelimit-Retry-After-Minute-Anthropic", "anthropic-ratelimit-tokens-reset"} {
		assert.True(t, isRateLimitHeader(h), h)
	}
	for _, h := range []string{"X-Kong-Request-Id", "Content-Type", "Server"} {
		assert.False(t, isRateLimitHeader(h), h)
	}
}
