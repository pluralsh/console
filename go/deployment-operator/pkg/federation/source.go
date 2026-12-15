// Package federation authenticates the deployment operator, and the workloads it runs, to the Plural console without
// static credentials.
//
// The operator publishes its cluster's service account signing keys and proves who it is with its projected service
// account token (see Operator).  Workloads such as stack runs exchange theirs for a token scoped to the run they are
// bound to (see LeafSource).  The protocol is documented on Console.Federation in the console.
package federation

import (
	"context"
	"net/url"
	"strings"
)

// TokenSource yields the credential to present to the console.  Implementations refresh it as needed, so callers
// should ask for it on every request rather than hold on to it.
type TokenSource interface {
	Token(ctx context.Context) (string, error)
}

// StaticToken is a TokenSource for a credential which never changes, ie a deploy token.
type StaticToken string

func (s StaticToken) Token(context.Context) (string, error) { return string(s), nil }

// TokenFunc adapts a function to a TokenSource.
type TokenFunc func(ctx context.Context) (string, error)

func (f TokenFunc) Token(ctx context.Context) (string, error) { return f(ctx) }

// BaseURL reduces any of the console URLs in use (`/gql`, `/ext/gql`, with or without a trailing slash) to the console's
// base URL, which the federation endpoints hang off.
func BaseURL(consoleURL string) string {
	consoleURL = strings.TrimSuffix(consoleURL, "/")
	consoleURL = strings.TrimSuffix(consoleURL, "/ext/gql")
	consoleURL = strings.TrimSuffix(consoleURL, "/gql")
	consoleURL = strings.TrimSuffix(consoleURL, "/ext")
	return strings.TrimSuffix(consoleURL, "/")
}

func endpoint(consoleURL, path string) (string, error) {
	u, err := url.Parse(BaseURL(consoleURL))
	if err != nil {
		return "", err
	}
	return u.JoinPath(path).String(), nil
}
