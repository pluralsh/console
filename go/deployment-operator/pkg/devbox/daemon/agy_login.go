package daemon

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strconv"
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
	State string   `json:"state"`
	URL   string   `json:"url,omitempty"`
	Plans []string `json:"plans,omitempty"`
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
	// Allow five minutes for the code, two for plan selection and time for CLI calls.
	ctx, cancel := context.WithTimeout(d.ctx, 9*time.Minute)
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
		return runAgyLogin(ctx, conn, spec)
	default:
		return loginError
	}
	return "signed_in"
}

// Keep the PKCE verifier in the CLI that generated the URL. Only that process
// receives the code, once, on stdin. The code is never an argument or env var.
func runAgyLogin(parent context.Context, conn *websocket.Conn, spec *harness.Spec) string {
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	cmd := proc.CommandContext(ctx, spec.Path, "login", "--no-browser")
	cmd.Env, cmd.Dir = spec.Env, spec.Dir
	cmd.WaitDelay = time.Second
	input, err := cmd.StdinPipe()
	if err != nil {
		return loginError
	}
	defer input.Close()
	output, err := cmd.StdoutPipe()
	if err != nil {
		return loginError
	}
	cmd.Stderr = cmd.Stdout
	if proc.Start(cmd, nil) != nil {
		return loginError
	}
	// Drain all output before Wait. A disconnect or a timeout must also reap
	// the child when it is blocked waiting for the user.
	var processErr error
	done := make(chan struct{})
	urls := make(chan string, 1)
	plans := make(chan []string, 1)
	go func() {
		urls <- agyConsentURL(output)
		if options := agyPlanPrompt(output); len(options) > 0 {
			plans <- options
		}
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
			return loginError
		}
	case <-time.After(15 * time.Second):
		return loginError
	case <-ctx.Done():
		return loginError
	}
	var reply struct {
		Code string `json:"code"`
	}
	entry, stop := context.WithTimeout(ctx, 5*time.Minute)
	defer stop()
	if wsjson.Read(entry, conn, &reply) != nil || !validAgyCode(reply.Code) {
		return loginError
	}
	if _, err := io.WriteString(input, reply.Code+"\n"); err != nil {
		return loginError
	}
	// The socket reader lives through the final status check. Its read uses
	// the handler context because cancelling a pending read closes the socket
	// before the handler can send the final reply.
	connected, disconnect := context.WithCancel(parent)
	defer disconnect()
	choice := make(chan int, 1)
	go func() {
		defer disconnect()
		var reply struct {
			Plan int `json:"plan"`
		}
		if wsjson.Read(parent, conn, &reply) == nil {
			choice <- reply.Plan
			<-conn.CloseRead(parent).Done()
		}
	}()
	if failure := completeAgyLogin(connected, conn, input, plans, choice, done); failure != "" {
		return failure
	}
	if processErr != nil {
		return loginError
	}
	ok, err := spec.AgySignedIn(connected)
	if err != nil || !ok {
		return loginError
	}
	return "signed_in"
}

// Some accounts go straight to signed in. Others must select a billing plan,
// even when only one is offered. Never pick one on the owner's behalf.
func completeAgyLogin(ctx context.Context, conn *websocket.Conn, input io.WriteCloser, plans <-chan []string, choice <-chan int, done <-chan struct{}) string {
	select {
	case <-done:
		return ""
	case <-ctx.Done():
		return loginError
	case <-choice:
		return loginError
	case <-time.After(30 * time.Second):
		return loginError
	case options := <-plans:
		if slices.Contains(options, "") {
			return "unsupported_plan"
		}
		if wsjson.Write(ctx, conn, loginReply{State: "select_plan", Plans: options}) != nil {
			return loginError
		}
		select {
		case n := <-choice:
			if n < 1 || n > len(options) {
				return loginError
			}
			if _, err := fmt.Fprintln(input, n); err != nil {
				return loginError
			}
		case <-ctx.Done():
			return loginError
		case <-time.After(2 * time.Minute):
			return loginError
		case <-done:
			return loginError
		}
	}
	_ = input.Close()
	select {
	case <-done:
		return ""
	case <-ctx.Done():
		return loginError
	case <-time.After(30 * time.Second):
		return loginError
	}
}

// agy 1.5.30 prints the prompt without a trailing newline. Match its bounded,
// numbered list, and only send known display names, never the account or raw output.
func agyPlanPrompt(r io.Reader) []string {
	reader := bufio.NewReader(io.LimitReader(r, 32<<10))
	var plans []string
	var line strings.Builder
	inMenu := false
	for {
		c, err := reader.ReadByte()
		if err != nil {
			return nil
		}
		if c != '\n' {
			line.WriteByte(c)
			if c == ':' && len(plans) > 0 && strings.TrimSpace(line.String()) == "Enter plan number (1-"+strconv.Itoa(len(plans))+", or q to cancel):" {
				return plans
			}
			continue
		}
		text := strings.TrimSpace(line.String())
		line.Reset()
		if !inMenu {
			inMenu = strings.Contains(text, "Select a plan for ") && strings.HasSuffix(text, ":")
			continue
		}
		if text == "" {
			continue
		}
		label, ok := strings.CutPrefix(text, strconv.Itoa(len(plans)+1)+". ")
		if !ok || len(plans) >= 10 {
			return nil
		}
		label = agyPlanName(label)
		if slices.Contains(plans, label) {
			label = ""
		}
		plans = append(plans, label)
	}
}

// Keep account names, project IDs and unrecognized CLI output off the wire.
func agyPlanName(label string) string {
	switch label {
	case "g1-pro-tier", "Google AI Pro":
		return "Google AI Pro"
	case "g1-ultra-tier", "Google AI Ultra":
		return "Google AI Ultra"
	case "g1-ultra-lite-tier":
		return "Google AI Ultra Lite"
	case "gcp-standard-tier":
		return "Google Cloud Standard"
	case "gcp-ge-ultra-tier":
		return "Google Cloud Gemini Enterprise Ultra"
	case "free-tier", "Free":
		return "Free"
	default:
		return ""
	}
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
