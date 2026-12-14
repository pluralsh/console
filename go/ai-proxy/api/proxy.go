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

// Overlays are optional upstreams for the OpenAI-compatible proxy.
// Precedence is Mantle, then Azure, then Vertex. A disabled overlay is skipped.
type Overlays struct {
	Mantle MantleConfig
	Azure  AzureConfig
	Vertex VertexConfig
}
