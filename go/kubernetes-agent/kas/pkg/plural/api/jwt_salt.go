package api

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"sync"
	"time"

	"google.golang.org/grpc"

	"github.com/pluralsh/console/go/kubernetes-agent/pkg/plural/consolepb"
)

const (
	// SaltClaim is the claim every user jwt console mints carries, see Console.JWT.Salt in console.
	SaltClaim = "plrl.salt"

	defaultSaltRefreshInterval = 5 * time.Minute
	// minSaltRefetchInterval bounds how often a salt mismatch can force a refetch, so jwts with a bad claim
	// can't be used to flood console with salt requests.
	minSaltRefetchInterval = 30 * time.Second
	saltFetchTimeout       = 5 * time.Second
)

var ErrInvalidSalt = errors.New("jwt is missing a valid " + SaltClaim + " claim")

// SaltSource provides the salt console mixes into user jwts. An empty salt means console has none configured.
type SaltSource interface {
	// Salt returns the current salt. If force is set, a cached salt older than minSaltRefetchInterval is refetched.
	Salt(ctx context.Context, force bool) (string, error)
}

// SaltClaimValue is the expected `plrl.salt` claim of a jwt for userID: lowercase hex sha256("{userID}:{salt}").
func SaltClaimValue(userID, salt string) string {
	sum := sha256.Sum256([]byte(userID + ":" + salt))
	return hex.EncodeToString(sum[:])
}

// VerifySaltClaim checks claim against the salt from source, refetching the salt once on a mismatch in case console
// was upgraded (every console build has its own salt).
func VerifySaltClaim(ctx context.Context, source SaltSource, userID, claim string) error {
	if source == nil {
		return nil
	}
	for _, force := range []bool{false, true} {
		salt, err := source.Salt(ctx, force)
		if err != nil {
			return err
		}
		if salt == "" {
			return nil
		}
		expected := SaltClaimValue(userID, salt)
		if subtle.ConstantTimeCompare([]byte(expected), []byte(claim)) == 1 {
			return nil
		}
	}
	return ErrInvalidSalt
}

// GrpcSaltSource fetches the salt from console's gRPC server (plrl.PluralServer/GetJwtSalt) and caches it.
type GrpcSaltSource struct {
	client  consolepb.PluralServerClient
	refresh time.Duration
	now     func() time.Time

	mu        sync.Mutex
	salt      string
	fetchedAt time.Time
}

func NewGrpcSaltSource(conn grpc.ClientConnInterface, refresh time.Duration) *GrpcSaltSource {
	if refresh <= 0 {
		refresh = defaultSaltRefreshInterval
	}
	return &GrpcSaltSource{
		client:  consolepb.NewPluralServerClient(conn),
		refresh: refresh,
		now:     time.Now,
	}
}

func (s *GrpcSaltSource) Salt(ctx context.Context, force bool) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	fetched := !s.fetchedAt.IsZero()
	age := s.now().Sub(s.fetchedAt)
	if fetched && age < s.refresh && (!force || age < minSaltRefetchInterval) {
		return s.salt, nil
	}

	ctx, cancel := context.WithTimeout(ctx, saltFetchTimeout)
	defer cancel()
	resp, err := s.client.GetJwtSalt(ctx, &consolepb.JwtSaltRequest{})
	if err != nil {
		// keep serving the last known salt if console is briefly unavailable
		if fetched {
			return s.salt, nil
		}
		return "", err
	}
	s.salt = resp.GetSalt()
	s.fetchedAt = s.now()
	return s.salt, nil
}
