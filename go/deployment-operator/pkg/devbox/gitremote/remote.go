// Package gitremote identifies repositories used by managed devbox checkouts.
package gitremote

import (
	"errors"
	"net"
	"net/url"
	"strconv"
	"strings"
)

// ManagedURL resolves supported remote syntax to its HTTPS transport. Enterprise
// HTTPS ports are significant. An SSH transport port does not name an HTTPS port.
func ManagedURL(repo string) (*url.URL, error) {
	if rest, ok := strings.CutPrefix(repo, "git@"); ok {
		host, path, ok := strings.Cut(rest, ":")
		if !ok {
			return nil, errors.New("invalid SCM repository")
		}
		repo = "https://" + host + "/" + path
	} else if !strings.Contains(repo, "://") {
		repo = "https://" + repo
	}
	u, err := url.Parse(repo)
	if err == nil && u.Scheme == "ssh" && (u.User == nil || u.User.String() == "git") {
		// Match the daemon's ssh-to-https rewrite. An SSH transport port is not an HTTPS port.
		u.Scheme, u.Host, u.User = "https", HTTPSAuthority(u.Hostname(), ""), nil
	}
	if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil || u.ForceQuery || u.RawQuery != "" || u.Fragment != "" || strings.Trim(u.Path, "/") == "" {
		return nil, errors.New("managed git requires an HTTPS repository")
	}
	u.Host = HTTPSAuthority(u.Hostname(), u.Port())
	if u.Host == "" {
		return nil, errors.New("invalid SCM HTTPS authority")
	}
	return u, nil
}

// HTTPSAuthority returns the canonical HTTPS authority, or an empty string for
// an invalid host or port. The default HTTPS port is omitted.
func HTTPSAuthority(host, port string) string {
	host = strings.ToLower(host)
	if host == "" {
		return ""
	}
	if port != "" {
		n, err := strconv.ParseUint(port, 10, 16)
		if err != nil || n == 0 {
			return ""
		}
		port = strconv.FormatUint(n, 10)
	}
	if port != "" && port != "443" {
		return net.JoinHostPort(host, port)
	}
	if strings.Contains(host, ":") {
		return "[" + host + "]"
	}
	return host
}

// SameRepository requires equal HTTPS origins and case-sensitive repository paths.
// A trailing slash and the optional .git clone suffix do not change the checkout.
func SameRepository(first, second string) bool {
	a, err := ManagedURL(first)
	if err != nil {
		return false
	}
	b, err := ManagedURL(second)
	if err != nil {
		return false
	}
	path := func(u *url.URL) string { return strings.TrimSuffix(strings.TrimRight(u.EscapedPath(), "/"), ".git") }
	return a.Host == b.Host && path(a) == path(b)
}
