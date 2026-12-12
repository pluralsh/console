package federation

import (
	"net/http"
	"time"
)

type httpDoer interface {
	Do(*http.Request) (*http.Response, error)
}

func defaultHTTPClient() *http.Client {
	return &http.Client{Timeout: requestTimeout + 5*time.Second}
}
