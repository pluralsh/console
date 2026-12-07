package proxy

import (
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// isRateLimitHeader reports whether a gateway response header carries rate limit state and should
// be forwarded to clients. This covers Retry-After (and Retry-After-Ms), the X-RateLimit-* and IETF
// draft RateLimit-* families, and vendor variants such as Kong's X-Ai-Ratelimit-* or Anthropic's
// anthropic-ratelimit-* headers.
func isRateLimitHeader(name string) bool {
	name = strings.ToLower(name)
	return strings.HasPrefix(name, "retry-after") || strings.Contains(name, "ratelimit")
}

// retryAfter derives how long a client should wait before retrying from gateway response headers.
// An explicit Retry-After style header wins (the largest, if several are set). Otherwise the
// largest reset time of any exhausted limit is used, where a limit counts as exhausted when its
// matching "remaining" header is 0 or absent. Unexhausted limits are ignored, so e.g. a per-second
// request limit with headroom doesn't mask a per-minute token limit that is actually blocking.
func retryAfter(h http.Header, now time.Time) (time.Duration, bool) {
	lower := make(map[string]string, len(h))
	for k, v := range h {
		if len(v) > 0 {
			lower[strings.ToLower(k)] = strings.TrimSpace(v[0])
		}
	}

	var explicit, reset time.Duration
	var hasExplicit, hasReset bool
	for name, value := range lower {
		switch {
		case name == "retry-after-ms":
			if ms, err := strconv.ParseFloat(value, 64); err == nil && ms >= 0 {
				explicit, hasExplicit = max(explicit, time.Duration(ms*float64(time.Millisecond))), true
			}
		case name == "retry-after" || (strings.Contains(name, "ratelimit") && strings.Contains(name, "retry-after")):
			if d, ok := parseRateLimitDelay(value, now); ok {
				explicit, hasExplicit = max(explicit, d), true
			}
		case strings.Contains(name, "ratelimit") && strings.Contains(name, "reset"):
			if remaining, ok := lower[strings.Replace(name, "reset", "remaining", 1)]; ok && remaining != "0" {
				continue
			}
			if d, ok := parseRateLimitDelay(value, now); ok {
				reset, hasReset = max(reset, d), true
			}
		}
	}

	switch {
	case hasExplicit:
		return explicit, true
	case hasReset:
		return reset, true
	}
	return 0, false
}

// Numbers this large can't be delays (1e9s is ~31 years), so they are Unix timestamps in seconds or
// milliseconds (e.g. GitHub style X-RateLimit-Reset).
const (
	epochSeconds = 1e9
	epochMillis  = 1e12
	// maxDelaySeconds rejects values that would overflow a time.Duration.
	maxDelaySeconds = float64(math.MaxInt64 / int64(time.Second))
)

// parseRateLimitDelay understands delta seconds ("9", "1.5"), Unix timestamps in seconds or
// milliseconds, Go style durations ("6m0s", as sent by OpenAI), and absolute times in HTTP-date or
// RFC 3339 format (as sent by Anthropic).
func parseRateLimitDelay(v string, now time.Time) (time.Duration, bool) {
	if n, err := strconv.ParseFloat(v, 64); err == nil {
		if n < 0 || math.IsInf(n, 0) || math.IsNaN(n) {
			return 0, false
		}
		secs := n
		switch {
		case n >= epochMillis:
			secs = n/1000 - float64(now.UnixMilli())/1000
		case n >= epochSeconds:
			secs = n - float64(now.UnixMilli())/1000
		}
		if secs > maxDelaySeconds {
			return 0, false
		}
		return time.Duration(max(secs, 0) * float64(time.Second)), true
	}
	if d, err := time.ParseDuration(v); err == nil && d >= 0 {
		return d, true
	}
	for _, layout := range []string{http.TimeFormat, time.RFC1123, time.RFC3339Nano} {
		if t, err := time.Parse(layout, v); err == nil {
			return max(t.Sub(now), 0), true
		}
	}
	return 0, false
}

// isRetryableStatus reports whether clients are expected to retry a response with this status.
func isRetryableStatus(status int) bool {
	return status == http.StatusTooManyRequests || status == http.StatusServiceUnavailable || status == 529
}
