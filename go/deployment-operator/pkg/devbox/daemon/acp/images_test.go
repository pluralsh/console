package acp

import (
	"bytes"
	"encoding/base64"
	"strings"
	"testing"
)

func TestExternalizeImagesLinksLargeInlineImages(t *testing.T) {
	png := bytes.Repeat([]byte{0x89, 'P', 'N', 'G'}, MinExternalImage)
	encoded := base64.StdEncoding.EncodeToString(png)
	small := base64.StdEncoding.EncodeToString([]byte("icon"))
	// a tool result as an agent reports it: the screenshot nested in the call's content
	update := Object{
		"sessionUpdate": "tool_call_update",
		"content": []any{
			map[string]any{"type": "content", "content": map[string]any{"type": "text", "text": "took a screenshot"}},
			map[string]any{"type": "content", "content": map[string]any{"type": "image", "mimeType": "image/png", "data": encoded}},
			map[string]any{"type": "content", "content": map[string]any{"type": "image", "mimeType": "image/png", "data": small}},
			map[string]any{"type": "content", "content": map[string]any{"type": "image", "mimeType": "image/png", "data": strings.Repeat("!", len(encoded))}},
		},
	}

	saved := ExternalizeImages(update, "/home/dev/.devbox/images")

	if len(saved) != 1 || !bytes.Equal(saved[0].Data, png) || !strings.HasSuffix(saved[0].Name, ".png") {
		t.Fatalf("saved %d images: %+v", len(saved), saved)
	}
	content := update["content"].([]any)
	link := content[1].(map[string]any)["content"].(map[string]any)
	if link["type"] != "resource_link" || link["uri"] != "file:///home/dev/.devbox/images/"+saved[0].Name ||
		link["mimeType"] != "image/png" || link["size"] != len(png) {
		t.Fatalf("link %v", link)
	}
	if got := content[2].(map[string]any)["content"].(map[string]any)["type"]; got != "image" {
		t.Fatalf("a small image moved out: %v", got)
	}
	if got := content[3].(map[string]any)["content"].(map[string]any)["type"]; got != "image" {
		t.Fatalf("data that isn't base64 moved out: %v", got)
	}
	if again := ExternalizeImages(update, "/home/dev/.devbox/images"); len(again) != 0 {
		t.Fatalf("externalizing twice saved %d more", len(again))
	}
}
