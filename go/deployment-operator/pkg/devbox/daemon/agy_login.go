package daemon

import (
	"bufio"
	"context"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	devboxv1 "github.com/pluralsh/console/go/deployment-operator/pkg/devbox/api/v1"
	"github.com/pluralsh/console/go/deployment-operator/pkg/devbox/daemon/harness"
	"github.com/pluralsh/console/go/deployment-operator/pkg/devbox/daemon/proc"
)

const loginError = "error"

type loginReply struct {
	State string `json:"state"`
	URL   string `json:"url,omitempty"`
}

// Each socket handles a status check or one login. Never forward a terminal,
// CLI output, account details or a process error to the browser or the logs.
func (d *Daemon) serveAgyLogin(w http.ResponseWriter, r *http.Request) {
	launch := d.agents.Launch(devboxv1.AgentType_AGENT_TYPE_AGY)
	if launch.GetBilling() != devboxv1.BillingMode_BILLING_MODE_SUBSCRIPTION {
		http.Error(w, "personal Google account required", http.StatusForbidden)
		return
	}
	spec, err := d.harness.Spec(launch, d.endpoints(), "")
	if err != nil || os.MkdirAll(filepath.Join(d.cfg.AgentAuthDir, "agy"), 0700) != nil {
		http.Error(w, "Google sign-in unavailable", http.StatusServiceUnavailable)
		return
	}
	conn, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	defer func() { _ = conn.CloseNow() }()
	conn.SetReadLimit(4096)
	// Allow startup and verification outside the five-minute code-entry window.
	ctx, cancel := context.WithTimeout(d.ctx, 7*time.Minute)
	defer cancel()
	state := d.agyLogin(ctx, conn, spec)
	_ = wsjson.Write(ctx, conn, loginReply{State: state})
	_ = conn.Close(websocket.StatusNormalClosure, "")
}

func (d *Daemon) agyLogin(ctx context.Context, conn *websocket.Conn, spec *harness.Spec) string {
	var req struct {
		Action string `json:"action"`
	}
	first, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	if wsjson.Read(first, conn, &req) != nil {
		return loginError
	}
	if prior := d.agents.AgyLoginDone(); prior != nil {
		select {
		case <-prior:
		case <-time.After(2 * time.Second):
			return "busy"
		case <-ctx.Done():
			return loginError
		}
	}
	switch req.Action {
	case "status":
		if ok, err := spec.AgySignedIn(ctx); err != nil {
			return loginError
		} else if !ok {
			return "signed_out"
		}
	case "start":
		if !d.agents.BeginAgyLogin() {
			return "busy"
		}
		defer d.agents.EndAgyLogin()
		if !runAgyLogin(ctx, conn, spec) {
			return loginError
		}
	default:
		return loginError
	}
	return "signed_in"
}

// Keep the PKCE verifier in the CLI that generated the URL. Only that process
// receives the code, once, on stdin. The code is never an argument or env var.
func runAgyLogin(parent context.Context, conn *websocket.Conn, spec *harness.Spec) bool {
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	cmd := proc.CommandContext(ctx, spec.Path, "login", "--no-browser")
	cmd.Env, cmd.Dir = spec.Env, spec.Dir
	cmd.WaitDelay = time.Second
	input, err := cmd.StdinPipe()
	if err != nil {
		return false
	}
	defer input.Close()
	output, err := cmd.StdoutPipe()
	if err != nil {
		return false
	}
	cmd.Stderr = cmd.Stdout
	if proc.Start(cmd, nil) != nil {
		return false
	}
	// Drain all output before Wait. A disconnect or a timeout must also reap
	// the child when it is blocked waiting for the user.
	var processErr error
	done := make(chan struct{})
	urls := make(chan string, 1)
	go func() {
		urls <- agyConsentURL(output)
		_, _ = io.Copy(io.Discard, output)
		processErr = proc.Wait(cmd)
		close(done)
		cancel()
	}()
	defer func() {
		cancel()
		_ = output.Close()
		<-done
	}()
	select {
	case link := <-urls:
		if link == "" || wsjson.Write(ctx, conn, loginReply{State: "authorize", URL: link}) != nil {
			return false
		}
	case <-time.After(15 * time.Second):
		return false
	case <-ctx.Done():
		return false
	}
	var reply struct {
		Code string `json:"code"`
	}
	entry, stop := context.WithTimeout(ctx, 5*time.Minute)
	defer stop()
	if wsjson.Read(entry, conn, &reply) != nil || !validAgyCode(reply.Code) {
		return false
	}
	disconnected := conn.CloseRead(parent)
	if _, err := io.WriteString(input, reply.Code+"\n"); err != nil {
		return false
	}
	_ = input.Close()
	select {
	case <-done:
		if processErr != nil {
			return false
		}
	case <-disconnected.Done():
		return false
	case <-time.After(30 * time.Second):
		return false
	}
	ok, err := spec.AgySignedIn(disconnected)
	return ok && err == nil
}

func validAgyCode(s string) bool {
	if len(s) == 0 || len(s) > 2048 {
		return false
	}
	for _, c := range s {
		if c < '!' || c > '~' {
			return false
		}
	}
	return true
}

// Only expose the pinned CLI's Google authorization endpoint and callback.
// Treat every other line (including error messages) as private.
func agyConsentURL(r io.Reader) string {
	lines := bufio.NewScanner(io.LimitReader(r, 32<<10))
	for lines.Scan() {
		raw := strings.TrimSpace(lines.Text())
		u, err := url.Parse(raw)
		if err != nil || u.Scheme != "https" || u.Host != "accounts.google.com" || u.User != nil ||
			u.EscapedPath() != "/o/oauth2/auth" || u.Fragment != "" {
			continue
		}
		q, err := url.ParseQuery(u.RawQuery)
		if err == nil && len(q["redirect_uri"]) == 1 && q.Get("redirect_uri") == "https://antigravity.google/oauth-callback" &&
			q.Get("response_type") == "code" && q.Get("code_challenge_method") == "S256" && q.Get("code_challenge") != "" {
			return raw
		}
	}
	return ""
}
