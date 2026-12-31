package api

import (
	"context"
	"errors"
	"slices"
	"strings"
	"sync"
	"time"

	"go.uber.org/zap"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	"github.com/pluralsh/console/go/kubernetes-agent/pkg/plural/consolepb"
)

const (
	distroOpenshift = "openshift"

	distroRefreshInterval = 5 * time.Minute
	distroFetchTimeout    = 5 * time.Second
	// distroFailureBackoff is how long after console failed to answer it isn't asked again, so requests don't each wait on it.
	distroFailureBackoff = 5 * time.Second
)

var errDistroUnavailable = errors.New("console could not be asked for the cluster's distro")

// openshiftGroups are groups managed openshift (Dedicated and ROSA) binds itself, cluster-admins to the cluster-admin role.
// Those names are common ones to give a console group, so unlike the ones with a prefix kubernetes or a distribution
// reserves, which console refuses to create (Console.Schema.Group), they only mean something else on openshift.
var openshiftGroups = []string{"cluster-admins", "dedicated-admins"}

// DistroSource provides the kubernetes distribution of a cluster, empty if console doesn't know it yet.
type DistroSource interface {
	Distro(ctx context.Context, clusterID string) (string, error)
}

// WithoutDistroGroups drops the groups a cluster's distribution binds itself from the ones auth impersonates there. If the
// distro can't be told they're dropped too, since keeping them could make their members cluster admins. The distro is only
// looked up for users in such a group. auth may be shared, so it is never modified.
func WithoutDistroGroups(ctx context.Context, log *zap.Logger, source DistroSource, auth *AuthorizeProxyUserResponse, clusterID string) *AuthorizeProxyUserResponse {
	user := auth.GetAccessAs().GetUser()
	if !slices.ContainsFunc(user.GetGroups(), isOpenshiftGroup) {
		return auth
	}

	distro, err := lookupDistro(ctx, source, clusterID)
	switch {
	case err != nil:
		log.Warn("Could not tell the cluster's distro, dropping the groups openshift binds itself", zap.String("cluster_id", clusterID), zap.Error(err))
	case distro != "" && distro != distroOpenshift:
		return auth
	}

	return &AuthorizeProxyUserResponse{
		Agent: auth.GetAgent(),
		User:  auth.GetUser(),
		AccessAs: &AccessAsProxyAuthorization{
			AccessAs: &AccessAsProxyAuthorization_User{
				User: &AccessAsUserAuthorization{
					Roles:  user.GetRoles(),
					Groups: slices.DeleteFunc(slices.Clone(user.GetGroups()), isOpenshiftGroup),
				},
			},
		},
	}
}

// isOpenshiftGroup ignores surrounding whitespace, which is trimmed from the impersonation headers groups are sent in.
func isOpenshiftGroup(group string) bool {
	return slices.Contains(openshiftGroups, strings.TrimSpace(group))
}

func lookupDistro(ctx context.Context, source DistroSource, clusterID string) (string, error) {
	if source == nil {
		return "", errDistroUnavailable
	}
	return source.Distro(ctx, clusterID)
}

type clusterDistro struct {
	name      string
	fetchedAt time.Time
}

// GrpcDistroSource fetches distros from console's gRPC server (plrl.PluralServer/GetClusterDistro) and caches them.
type GrpcDistroSource struct {
	client consolepb.PluralServerClient
	now    func() time.Time

	mu sync.Mutex
	// distros only has clusters console knows the distro of, so it can't be grown with made up ids
	distros  map[string]clusterDistro
	failedAt time.Time
}

func NewGrpcDistroSource(conn grpc.ClientConnInterface) *GrpcDistroSource {
	return &GrpcDistroSource{
		client:  consolepb.NewPluralServerClient(conn),
		now:     time.Now,
		distros: map[string]clusterDistro{},
	}
}

func (s *GrpcDistroSource) Distro(ctx context.Context, clusterID string) (string, error) {
	known, backoff := s.cached(clusterID)
	switch {
	case known.name != "" && (backoff || s.now().Sub(known.fetchedAt) < distroRefreshInterval):
		return known.name, nil
	case backoff:
		return "", errDistroUnavailable
	}

	// not locked while fetching, so a slow answer for one cluster doesn't hold up the others
	fetchCtx, cancel := context.WithTimeout(ctx, distroFetchTimeout)
	defer cancel()
	resp, err := s.client.GetClusterDistro(fetchCtx, &consolepb.ClusterDistroRequest{Id: clusterID})

	s.mu.Lock()
	defer s.mu.Unlock()
	if err != nil {
		// neither an unknown cluster nor a caller who left say anything of console's health
		if status.Code(err) != codes.NotFound && ctx.Err() == nil {
			s.failedAt = s.now()
		}
		// a cluster's distro hardly ever changes, so the last known one is good while console is unavailable
		if known.name != "" && status.Code(err) != codes.NotFound {
			return known.name, nil
		}
		return "", err
	}

	if resp.GetDistro() != "" {
		s.distros[clusterID] = clusterDistro{name: resp.GetDistro(), fetchedAt: s.now()}
	}
	return resp.GetDistro(), nil
}

// cached is the last distro known of a cluster, and whether console failed too recently to be asked again.
func (s *GrpcDistroSource) cached(clusterID string) (clusterDistro, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.distros[clusterID], !s.failedAt.IsZero() && s.now().Sub(s.failedAt) < distroFailureBackoff
}
