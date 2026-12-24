package helpers

import (
	"fmt"
	"os"
	"strconv"
	"strings"
)

const (
	EnvPrefix = "PLRL"
)

// GetEnv - Lookup the environment variable provided and set to default value if variable isn't found
func GetEnv(key, fallback string) string {
	if value := os.Getenv(key); len(value) > 0 {
		return value
	}

	return fallback
}

// GetPluralEnv - Lookup the plural environment variable. It has to be prefixed with EnvPrefix. If variable
// with the provided key is not found, fallback will be used.
func GetPluralEnv(key, fallback string) string {
	return GetEnv(fmt.Sprintf("%s_%s", EnvPrefix, key), fallback)
}

func GetPluralEnvSlice(key string, fallback []string) []string {
	if value := GetPluralEnv(key, ""); len(value) > 0 {
		return strings.Split(value, ",")
	}
	return fallback
}

func GetPluralEnvInt64(key string, fallback int64) int64 {
	value := GetPluralEnv(key, "")
	if value == "" {
		return fallback
	}

	parsed, err := strconv.ParseInt(value, 10, 64)
	if err != nil || parsed <= 0 {
		return fallback
	}

	return parsed
}

func GetPluralEnvBool(key string, fallback bool) bool {
	value := GetPluralEnv(key, "")
	if value == "" {
		return fallback
	}

	parsed, err := strconv.ParseBool(value)
	if err != nil {
		return fallback
	}

	return parsed
}
