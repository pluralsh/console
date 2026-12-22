package daemon

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"

	devboxv1 "github.com/pluralsh/console/go/deployment-operator/pkg/devbox/api/v1"
)

func TestSessionInventory(t *testing.T) {
	cfg := testConfig(t, t.TempDir())
	r := start(t, cfg)
	ctx := ctxT(t)
	complete := func(id string) bool {
		var md metadata.MD
		res, err := r.client.GetSessions(ctx, &devboxv1.GetSessionsRequest{InstanceId: id}, grpc.Header(&md))
		if err != nil || len(res.GetSessions()) != 0 {
			t.Fatalf("inventory = %v, %v", res, err)
		}
		ids := md.Get(devboxv1.SessionsCompleteMetadataKey)
		return len(ids) == 1 && ids[0] == id
	}
	if complete("box") {
		t.Fatal("uninitialized inventory confirmed")
	}
	if _, err := r.client.Initialize(ctx, &devboxv1.InitializeRequest{InstanceId: "box", Agent: claude}); err != nil {
		t.Fatal(err)
	}
	ready := func() {
		eventually(t, "ready", func() bool {
			h, err := r.client.Health(ctx, &devboxv1.HealthRequest{})
			return err == nil && h.GetStatus() == StatusReady
		})
	}
	ready()
	if _, err := r.client.GetSessions(ctx, &devboxv1.GetSessionsRequest{InstanceId: "other"}); status.Code(err) != codes.FailedPrecondition {
		t.Fatalf("wrong instance = %v", err)
	}
	if !complete("box") {
		t.Fatal("only the initialized instance can confirm an empty inventory")
	}
	// A failed clone degrades the workspace without losing the session index.
	r.d.setStatus(StatusDegraded)
	if !complete("box") {
		t.Fatal("a degraded workspace blocked a complete session inventory")
	}
	r.d.initMu.Lock()
	busy := complete("box")
	r.d.initMu.Unlock()
	if busy {
		t.Fatal("inventory confirmed during Initialize")
	}
	// Even a fast revert, before the next periodic memory check, must prove the home matches.
	if err := os.Remove(r.d.epochPath()); err != nil {
		t.Fatal(err)
	}
	if complete("box") {
		t.Fatal("inventory confirmed without a readable epoch")
	}
	if err := os.WriteFile(r.d.epochPath(), []byte(r.d.epoch), 0o600); err != nil {
		t.Fatal(err)
	}
	r.d.memMu.Lock()
	r.d.memStale = true
	r.d.memMu.Unlock()
	if complete("box") {
		t.Fatal("stale memory confirmed")
	}
	r.stop()
	path := filepath.Join(cfg.StateDir, "threads.json")
	if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
		t.Fatal(err)
	}
	r = start(t, cfg)
	ready()
	if complete("box") {
		t.Fatal("missing state on restart confirmed")
	}
	r.stop()
	r = start(t, cfg)
	ready()
	if complete("box") {
		t.Fatal("flushing an incomplete inventory made it authoritative")
	}
	r.stop()
	for _, data := range []string{"{", "null", "{}"} {
		if err := os.WriteFile(path, []byte(data), 0o600); err != nil {
			t.Fatal(err)
		}
		r = start(t, cfg)
		ready()
		if complete("box") {
			t.Fatalf("corrupt inventory %q confirmed", data)
		}
		r.stop()
		if b, err := os.ReadFile(path); err != nil || string(b) != data {
			t.Fatalf("unreadable inventory overwritten, err=%v", err)
		}
	}
	r = start(t, cfg)
	ready()
	if _, err := r.client.Initialize(ctx, &devboxv1.InitializeRequest{InstanceId: "replacement", Agent: claude}); err != nil {
		t.Fatal(err)
	}
	ready()
	if !complete("replacement") {
		t.Fatal("new instance retained the previous instance's load error")
	}
	r.stop()
	if b, err := os.ReadFile(path); err != nil || !json.Valid(b) || string(b) == "{}" {
		t.Fatalf("replacement instance failed to save its state, err=%v", err)
	}
}

func TestInventoryNeedsInstanceStateOnRestart(t *testing.T) {
	cfg := testConfig(t, t.TempDir())
	if err := os.MkdirAll(cfg.StateDir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(cfg.StateDir, "epoch"), []byte("prior"), 0o600); err != nil {
		t.Fatal(err)
	}
	ctx := ctxT(t)
	for range 2 {
		r := start(t, cfg)
		if _, err := r.client.Initialize(ctx, &devboxv1.InitializeRequest{InstanceId: "box", Agent: claude}); err != nil {
			t.Fatal(err)
		}
		eventually(t, "ready", func() bool {
			h, err := r.client.Health(ctx, &devboxv1.HealthRequest{})
			return err == nil && h.GetStatus() == StatusReady
		})
		var md metadata.MD
		if _, err := r.client.GetSessions(ctx, &devboxv1.GetSessionsRequest{InstanceId: "box"}, grpc.Header(&md)); err != nil {
			t.Fatal(err)
		}
		if len(md.Get(devboxv1.SessionsCompleteMetadataKey)) > 0 {
			t.Fatal("an existing home without instance state was treated as fresh")
		}
		r.stop()
	}
}
