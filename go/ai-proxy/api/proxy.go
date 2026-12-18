package api

import (
	"net/http"
	"net/http/httputil"
	"strings"
)

type TranslationProxy interface {
	Proxy() http.HandlerFunc
	ModifyRequest(*httputil.ProxyRequest)
	ModifyResponse(*http.Response) error
}

type OpenAIProxy interface {
	Proxy() http.HandlerFunc
}

type MantleConfig struct {
	APIKey        string
	AWSRegion     string
	ModelPrefixes []string
	SigV4         bool
}

func (in MantleConfig) Enabled() bool {
	return in.APIKey != "" || in.SigV4
}

// AzureConfig routes selected OpenAI-compatible requests to Azure OpenAI.
// Endpoint is the resource host, for example https://example.openai.azure.com.
// ModelPrefixes select chat and responses models. EmbeddingPrefixes select embeddings.
type AzureConfig struct {
	APIKey            string
	Endpoint          string
	ModelPrefixes     []string
	EmbeddingPrefixes []string
}

func (in AzureConfig) Enabled() bool {
	return strings.TrimSpace(in.APIKey) != "" && strings.TrimSpace(in.Endpoint) != ""
}

// VertexConfig routes selected chat requests to Vertex AI's OpenAI-compatible endpoint.
// ServiceAccountJSON is a GCP service account key. Location "global" uses the global host.
type VertexConfig struct {
	ServiceAccountJSON string
	Project            string
	Location           string
	ModelPrefixes      []string
}

func (in VertexConfig) Enabled() bool {
	return strings.TrimSpace(in.ServiceAccountJSON) != "" &&
		strings.TrimSpace(in.Project) != "" &&
		strings.TrimSpace(in.Location) != ""
}

// DefaultMaxRequestBodyBytes is the request body size buffered to choose an
// overlay when MaxRequestBodyBytes is unset. Ten mebibytes covers ordinary
// chat and embedding batches without holding an unbounded request in memory.
const DefaultMaxRequestBodyBytes int64 = 10 << 20

// Overlays are optional upstreams for the OpenAI-compatible proxy.
// Precedence is Mantle, then Azure, then Vertex. A disabled overlay is skipped.
type Overlays struct {
	Mantle MantleConfig
	Azure  AzureConfig
	Vertex VertexConfig
	// MaxRequestBodyBytes limits how much of a request is buffered to choose an
	// overlay. Zero uses DefaultMaxRequestBodyBytes. Larger requests are rejected
	// before they are buffered.
	MaxRequestBodyBytes int64
}

func (in Overlays) RequestBodyLimit() int64 {
	if in.MaxRequestBodyBytes > 0 {
		return in.MaxRequestBodyBytes
	}
	return DefaultMaxRequestBodyBytes
}
