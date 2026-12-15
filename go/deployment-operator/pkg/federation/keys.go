package federation

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"sort"
	"strings"

	"github.com/go-jose/go-jose/v4"
)

// operatorKey is the operator's own signing key.  Every publish to the console is signed with it, so possessing
// a service account token alone is never enough to change what the console trusts.
type operatorKey struct {
	key *ecdsa.PrivateKey
}

func generateKey() (*operatorKey, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	return &operatorKey{key: key}, nil
}

func (k *operatorKey) public() json.RawMessage {
	jwk := jose.JSONWebKey{Key: &k.key.PublicKey}
	out, _ := jwk.MarshalJSON()
	return out
}

func (k *operatorKey) pem() ([]byte, error) {
	der, err := x509.MarshalECPrivateKey(k.key)
	if err != nil {
		return nil, err
	}
	return pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der}), nil
}

func parseKey(data []byte) (*operatorKey, error) {
	block, _ := pem.Decode(data)
	if block == nil {
		return nil, fmt.Errorf("operator key is not pem encoded")
	}
	key, err := x509.ParseECPrivateKey(block.Bytes)
	if err != nil {
		return nil, err
	}
	if key.Curve != elliptic.P256() {
		return nil, fmt.Errorf("operator key must be on P-256")
	}
	return &operatorKey{key: key}, nil
}

// sign makes a compact ES256 jws of the payload, the form the console verifies publishes in.
func (k *operatorKey) sign(payload any) (string, error) {
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.ES256, Key: k.key}, nil)
	if err != nil {
		return "", err
	}
	data, err := json.Marshal(payload)
	if err != nil {
		return "", err
	}
	obj, err := signer.Sign(data)
	if err != nil {
		return "", err
	}
	return obj.CompactSerialize()
}

// jwksKids lists the key ids of a jwks document.
func jwksKids(jwks []byte) ([]string, error) {
	var doc struct {
		Keys []struct {
			Kid string `json:"kid"`
		} `json:"keys"`
	}
	if err := json.Unmarshal(jwks, &doc); err != nil {
		return nil, fmt.Errorf("invalid jwks: %w", err)
	}

	// the apiserver can list one key more than once, which the console collapses, so the digest must too
	seen := make(map[string]struct{}, len(doc.Keys))
	kids := make([]string, 0, len(doc.Keys))
	for _, k := range doc.Keys {
		if _, ok := seen[k.Kid]; ok {
			continue
		}
		seen[k.Kid] = struct{}{}
		kids = append(kids, k.Kid)
	}
	return kids, nil
}

// jwksDigest is the change hint the console keeps for a key set: hex(sha256(sorted kids joined by ",")).  It
// must match `Console.Federation.Keys.digest/1`.
func jwksDigest(jwks []byte) (string, error) {
	kids, err := jwksKids(jwks)
	if err != nil {
		return "", err
	}
	sort.Strings(kids)
	sum := sha256.Sum256([]byte(strings.Join(kids, ",")))
	return hex.EncodeToString(sum[:]), nil
}
