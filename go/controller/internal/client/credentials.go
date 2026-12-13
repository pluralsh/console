package client

import (
	"fmt"

	"github.com/samber/lo"

	console "github.com/pluralsh/console/go/client"
	"github.com/pluralsh/console/go/controller/internal/credentials"
	"github.com/pluralsh/console/go/polly/http"
)

func (c *client) UseCredentials(namespace string, credentialsCache credentials.NamespaceCredentialsCache) (string, error) {
	nc := credentialsCache.GetNamespaceCredentials(namespace)
	if nc.Err != nil {
		return nc.NamespaceCredentials, fmt.Errorf("cannot use %s namespace credentials, got error: %s", nc.NamespaceCredentials, nc.Err.Error())
	}

	// The controller's own credentials are renewed (see the federation package), so a namespace which uses them gets the
	// client which asks for the current token on every request.  A client built from the token read here would hold that
	// one token after it expires, and every call through it would be unauthenticated.
	if nc.NamespaceCredentials == credentials.DefaultCredentialsKey && c.defaultClient != nil {
		c.consoleClient = c.defaultClient
		return nc.NamespaceCredentials, nil
	}

	// credentials which are renewed ask for the current token on every request
	if nc.Source != nil {
		c.consoleClient = console.New(http.NewHttpClientWithSource(nc.Source, c.insecureSkipTLSVerify), c.url, nil)
		return nc.NamespaceCredentials, nil
	}

	c.consoleClient = console.New(http.NewHttpClient(nc.Token, c.insecureSkipTLSVerify), c.url, nil)
	return nc.NamespaceCredentials, nil
}

func (c *client) EnsureManagementCredential(email string, scopes []string) error {
	_, err := c.consoleClient.EnsureManagementCredential(c.ctx, email, lo.ToSlicePtr(scopes))
	return err
}

func (c *client) DeleteManagementCredential(email string) error {
	_, err := c.consoleClient.DeleteManagementCredential(c.ctx, email)
	return err
}
