package block

import (
	"context"
	"strings"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/credentials"
	"google.golang.org/grpc/peer"
	"google.golang.org/grpc/status"
)

// seedClientMethods are the RPCs a seed client (Controller.SeedClients) may call; CreateVolume and DeleteVolume
// then check what it asks for.
var seedClientMethods = map[string]bool{
	"/csi.v1.Controller/CreateVolume":              true,
	"/csi.v1.Controller/DeleteVolume":              true,
	"/csi.v1.Controller/ControllerGetCapabilities": true,
}

// Restrict is the controller's gRPC interceptor: a seed client calls only seedClientMethods.
func (c *Controller) Restrict(ctx context.Context, req any, info *grpc.UnaryServerInfo, handler grpc.UnaryHandler) (any, error) {
	if c.seedClient(ctx) && !seedClientMethods[info.FullMethod] {
		return nil, status.Errorf(codes.PermissionDenied, "this caller may not call %s", info.FullMethod)
	}
	return handler(ctx, req)
}

// seedClient reports whether the caller's certificate names one of SeedClients.
func (c *Controller) seedClient(ctx context.Context) bool {
	if len(c.SeedClients) == 0 {
		return false
	}
	p, ok := peer.FromContext(ctx)
	if !ok {
		return false
	}
	info, ok := p.AuthInfo.(credentials.TLSInfo)
	if !ok || len(info.State.PeerCertificates) == 0 {
		return false
	}
	for _, u := range info.State.PeerCertificates[0].URIs {
		if c.SeedClients[u.String()] {
			return true
		}
	}
	return false
}

// ParseClients splits a comma-separated list of SPIFFE IDs into a set.
func ParseClients(list string) map[string]bool {
	out := map[string]bool{}
	for id := range strings.SplitSeq(list, ",") {
		if id = strings.TrimSpace(id); id != "" {
			out[id] = true
		}
	}
	return out
}
