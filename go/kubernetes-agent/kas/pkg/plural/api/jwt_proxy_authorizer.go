package api

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"go.uber.org/zap"
)

var (
	ErrUnsupportedProxyJWTToken = errors.New("unsupported proxy token format")
)

type proxyJWTClaims struct {
	jwt.RegisteredClaims

	Email  string   `json:"user.email"`
	Groups []string `json:"groups"`
	Salt   string   `json:"plrl.salt"`
	SaltTs int64    `json:"plrl.ts"`
}

type JWTProxyAuthorizer struct {
	log    *zap.Logger
	secret []byte
	salt   SaltSource
}

// NewJWTProxyAuthorizer validates console jwts locally with the jwt secret. If salt is set, jwts must also carry a
// valid `plrl.salt` claim, so the secret alone isn't enough to forge one.
func NewJWTProxyAuthorizer(logger *zap.Logger, secret []byte, salt SaltSource) *JWTProxyAuthorizer {
	if len(secret) == 0 {
		return nil
	}

	return &JWTProxyAuthorizer{log: logger, secret: secret, salt: salt}
}

func (a *JWTProxyAuthorizer) Authorize(ctx context.Context, token string) (*AuthorizeProxyUserResponse, error) {
	// A quick format check avoids expensive parser work for non-JWT opaque tokens.
	if strings.Count(token, ".") != 2 {
		return nil, ErrUnsupportedProxyJWTToken
	}

	claims := &proxyJWTClaims{}
	_, err := jwt.ParseWithClaims(token, claims, func(t *jwt.Token) (interface{}, error) {
		// Validate signing method
		if _, ok := t.Method.(*jwt.SigningMethodHMAC); !ok {
			return nil, fmt.Errorf("unexpected signing method: %v", t.Header["alg"])
		}

		return a.secret, nil
	}, jwt.WithValidMethods([]string{"HS256", "HS384", "HS512"}))
	if err != nil {
		return nil, fmt.Errorf("could not parse jwt: %w", err)
	}

	userID := strings.TrimPrefix(claims.Subject, "user:")
	email := claims.Email
	if userID == "" || email == "" {
		return nil, fmt.Errorf("required user claims are missing")
	}

	saltClaims := SaltClaims{UserID: userID, Timestamp: claims.SaltTs, Salt: claims.Salt}
	if claims.ExpiresAt != nil {
		saltClaims.ExpiresAt = &claims.ExpiresAt.Time
	}
	if err := VerifySaltClaim(ctx, a.salt, saltClaims, time.Now()); err != nil {
		return nil, fmt.Errorf("could not verify jwt salt: %w", err)
	}

	a.log.Debug("authorized proxy user",
		zap.String("user_id", userID),
		zap.String("email", email),
		zap.Strings("groups", claims.Groups),
	)

	return &AuthorizeProxyUserResponse{
		User: &User{
			Id:       userID,
			Username: email,
			Email:    email,
		},
		AccessAs: &AccessAsProxyAuthorization{
			AccessAs: &AccessAsProxyAuthorization_User{
				User: &AccessAsUserAuthorization{
					Groups: claims.Groups,
				},
			},
		},
	}, nil
}
