package v1

import (
	"encoding/json"
	"fmt"

	gqlclient "github.com/pluralsh/console/go/client"
	v1 "github.com/pluralsh/console/go/deployment-operator/pkg/harness/security/v1"
	"github.com/samber/lo"
)

type StackRun struct {
	ID      string
	Tarball string

	ExecWorkDir *string
	ApprovedAt  *string

	Approval    bool
	ManageState bool
	DryRun      bool

	Variables map[string]interface{}

	Status       gqlclient.StackStatus
	Type         gqlclient.StackType
	Creds        *gqlclient.StackRunBaseFragment_PluralCreds
	StateUrls    *gqlclient.StackRunBaseFragment_StateUrls
	PolicyEngine *gqlclient.PolicyEngineFragment

	Steps       []*gqlclient.RunStepFragment
	Files       []*gqlclient.StackFileFragment
	Environment []*gqlclient.StackEnvironmentFragment

	Parallelism  *int64
	Parallel     *int64
	Refresh      *bool
	ApproveEmpty *bool
	RunAll       bool

	PulumiStack      *string
	PulumiBackendURL *string
	Deleted          bool

	InventoryFile *string
	PlaybookFile  *string
	SSHKeyFile    *string
	ConfigFile    *string

	ConsoleURL   string
	ConsoleToken string
}

func (in *StackRun) MaxSeverity() int {
	if in.PolicyEngine == nil || in.PolicyEngine.MaxSeverity == nil {
		return -1
	}

	return v1.SeverityInt(*in.PolicyEngine.MaxSeverity)
}

func (in *StackRun) FromStackRunBaseFragment(fragment *gqlclient.StackRunBaseFragment) *StackRun {
	run := &StackRun{
		ID:           fragment.ID,
		Status:       fragment.Status,
		Type:         fragment.Type,
		Tarball:      fragment.Tarball,
		Steps:        fragment.Steps,
		Files:        fragment.Files,
		Environment:  fragment.Environment,
		Approval:     fragment.Approval != nil && *fragment.Approval,
		ApprovedAt:   fragment.ApprovedAt,
		ExecWorkDir:  fragment.Workdir,
		ManageState:  fragment.ManageState != nil && *fragment.ManageState,
		Creds:        fragment.PluralCreds,
		StateUrls:    fragment.StateUrls,
		Variables:    fragment.Variables,
		PolicyEngine: fragment.PolicyEngine,
		DryRun:       fragment.DryRun,
		Deleted:      fragment.Stack != nil && fragment.Stack.DeletedAt != nil,
	}

	if fragment.PluralCreds != nil {
		run.ConsoleURL = lo.FromPtr(fragment.PluralCreds.URL)
		run.ConsoleToken = lo.FromPtr(fragment.PluralCreds.Token)
	}

	if tf := fragment.Configuration.Terraform; tf != nil {
		run.Parallelism = tf.Parallelism
		run.Refresh = tf.Refresh
		run.ApproveEmpty = tf.ApproveEmpty
	}
	if tg := fragment.Configuration.Terragrunt; tg != nil {
		run.Parallelism = tg.Parallelism
		run.Refresh = tg.Refresh
		run.ApproveEmpty = tg.ApproveEmpty
		run.RunAll = tg.RunAll != nil && *tg.RunAll
	}
	if pl := fragment.Configuration.Pulumi; pl != nil {
		run.Parallel = pl.Parallel
		run.Refresh = pl.Refresh
		run.ApproveEmpty = pl.ApproveEmpty
		run.PulumiStack = pl.Stack
		run.PulumiBackendURL = pl.BackendURL
	}
	if ans := fragment.Configuration.Ansible; ans != nil {
		run.InventoryFile = ans.Inventory
		run.PlaybookFile = ans.Playbook
		run.SSHKeyFile = ans.PrivateKeyFile
		run.ConfigFile = ans.ConfigFile
	}

	return run
}

// Endpoint is a loopback proxy to the console, see federation.Proxy.
type Endpoint interface {
	Rewrite(rawURL string) string
}

// UseProxyForState points the run's terraform state backend at a proxy which supplies its credential.  The backend is
// configured once for the whole run, and authenticates as the run, whose token is short lived, so the proxy renews it
// underneath.
//
// Only the state backend.  The tools the run executes, the plural terraform provider for one, are given the console's
// real url and the token of the user the run acts as (see FromStackRunBaseFragment), which lasts as long as the run.
// They pass that url on: the provider installs the deployment operator of a cluster it creates with it, so it can't be
// one only this pod can reach.
func (in *StackRun) UseProxyForState(proxy Endpoint) {
	if in.StateUrls != nil && in.StateUrls.Terraform != nil {
		urls := *in.StateUrls.Terraform
		urls.Address = rewritePtr(proxy, urls.Address)
		urls.Lock = rewritePtr(proxy, urls.Lock)
		urls.Unlock = rewritePtr(proxy, urls.Unlock)

		state := *in.StateUrls
		state.Terraform = &urls
		in.StateUrls = &state
	}
}

func rewritePtr(proxy Endpoint, raw *string) *string {
	if raw == nil {
		return nil
	}
	return lo.ToPtr(proxy.Rewrite(*raw))
}

// Env parses the StackRun.Environment as a list of strings.
// Each entry is of the form "key=value". Automatically adds Plural env vars if creds were configured.
func (in *StackRun) Env() []string {
	env := make([]string, len(in.Environment))

	for i, e := range in.Environment {
		env[i] = fmt.Sprintf("%s=%s", e.Name, e.Value)
	}

	if in.Creds != nil {
		env = append(env, fmt.Sprintf("PLURAL_ACCESS_TOKEN=%s", lo.FromPtr(in.Creds.Token)))
		env = append(env, fmt.Sprintf("PLURAL_CONSOLE_URL=%s", lo.FromPtr(in.Creds.URL)))
	}

	return appendDefaultHelmCacheHome(env)
}

// Vars parses the StackRun.Variables map as a valid JSON.
func (in *StackRun) Vars() (*string, error) {
	if in.Variables == nil {
		return nil, nil
	}

	data, err := json.Marshal(in.Variables)
	return lo.ToPtr(string(data)), err
}

type Lifecycle string

const (
	LifecyclePreStart  Lifecycle = "pre-start"
	LifecyclePostStart Lifecycle = "post-start"
)

type HookFunction func() error
