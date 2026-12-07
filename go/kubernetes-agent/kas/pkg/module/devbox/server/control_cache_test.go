package server

import (
	"context"
	"sync"
	"testing"
	"time"

	"go.uber.org/zap"
)

type countingQuerier struct {
	mu    sync.Mutex
	calls int
	urls  []string
}

func (q *countingQuerier) KasUrlsByAgentId(context.Context, int64) ([]string, error) {
	q.mu.Lock()
	defer q.mu.Unlock()
	q.calls++
	return q.urls, nil
}

func TestControlCachesOnlineClustersOnly(t *testing.T) {
	now := time.Unix(1000, 0)
	q := &countingQuerier{}
	s := &controlServer{tunnelQuerier: q, online: onlineCache{now: func() time.Time { return now }}}
	ctx, log := context.Background(), zap.NewNop()

	if !s.offline(ctx, 7, log) || !s.offline(ctx, 7, log) {
		t.Fatal("a cluster without tunnels is offline")
	}
	if q.calls != 2 {
		t.Fatalf("offline answers are not cached, got %d lookups", q.calls)
	}

	q.urls = []string{"grpc://kas-0"}
	for range 3 {
		if s.offline(ctx, 7, log) {
			t.Fatal("a cluster with a tunnel is online")
		}
	}
	if q.calls != 3 {
		t.Fatalf("online answers are cached, got %d lookups", q.calls)
	}

	q.urls = nil
	now = now.Add(onlineTTL)
	if !s.offline(ctx, 7, log) {
		t.Fatal("a cached online answer expires")
	}
	if len(s.online.until) != 0 {
		t.Fatalf("expired entries linger: %v", s.online.until)
	}
}
