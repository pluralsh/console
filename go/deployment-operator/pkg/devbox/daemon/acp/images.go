package acp

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"mime"
	"strings"
)

// MinExternalImage is the smallest inline image ExternalizeImages moves out; a small one (an icon, a thumbnail)
// costs less inline than as a file.
const MinExternalImage = 16 << 10

// SavedImage is an inline image's bytes, to be written where ExternalizeImages pointed its link.
type SavedImage struct {
	Name     string
	MimeType string
	Data     []byte
}

// ExternalizeImages replaces each inline image content block (type "image" with base64 data) at or over
// MinExternalImage anywhere in v with a resource_link to the file it would be saved as (dir/<sha256>.<ext>), and
// returns the images to save. Agents put screenshots in tool results whole, so a transcript entity would otherwise
// carry megabytes of base64 into every timeline page and live delta; the link keeps the image a click away. An
// image already linked by a uri is left alone, as is data that isn't valid base64. v is changed in place.
func ExternalizeImages(v any, dir string) []SavedImage {
	var saved []SavedImage
	var walk func(any) any
	walk = func(v any) any {
		switch t := v.(type) {
		case map[string]any:
			if link, img, ok := externalImage(t, dir); ok {
				saved = append(saved, img)
				return link
			}
			for k, c := range t {
				t[k] = walk(c)
			}
		case []any:
			for i, c := range t {
				t[i] = walk(c)
			}
		}
		return v
	}
	walk(v)
	return saved
}

func externalImage(block map[string]any, dir string) (map[string]any, SavedImage, bool) {
	if block["type"] != "image" {
		return nil, SavedImage{}, false
	}
	encoded, _ := block["data"].(string)
	if len(encoded) < base64.StdEncoding.EncodedLen(MinExternalImage) {
		return nil, SavedImage{}, false
	}
	data, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		return nil, SavedImage{}, false
	}
	mimeType, _ := block["mimeType"].(string)
	sum := sha256.Sum256(data)
	name := hex.EncodeToString(sum[:]) + imageExtension(mimeType)
	link := map[string]any{
		"type":     "resource_link",
		"uri":      "file://" + strings.TrimSuffix(dir, "/") + "/" + name,
		"name":     name,
		"mimeType": mimeType,
		"size":     len(data),
	}
	if ann, ok := block["annotations"]; ok {
		link["annotations"] = ann
	}
	return link, SavedImage{Name: name, MimeType: mimeType, Data: data}, true
}

func imageExtension(mimeType string) string {
	switch mimeType {
	case "image/png":
		return ".png"
	case "image/jpeg":
		return ".jpg"
	case "image/gif":
		return ".gif"
	case "image/webp":
		return ".webp"
	}
	if exts, _ := mime.ExtensionsByType(mimeType); len(exts) > 0 {
		return exts[0]
	}
	return ".img"
}
