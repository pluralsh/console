package client

import (
	"context"
	"encoding/json"
	"reflect"
	"testing"

	"github.com/gqlgo/gqlgenc/clientv2"
)

// encodeVariables encodes the input the same way generated client methods encode request variables.
func encodeVariables(t *testing.T, attributes any) map[string]any {
	t.Helper()

	encoded, err := clientv2.MarshalJSON(context.Background(), map[string]any{"attributes": attributes})
	if err != nil {
		t.Fatalf("failed to encode variables: %v", err)
	}

	var variables map[string]any
	if err := json.Unmarshal(encoded, &variables); err != nil {
		t.Fatalf("failed to decode variables %s: %v", encoded, err)
	}

	attrs, ok := variables["attributes"].(map[string]any)
	if !ok {
		t.Fatalf("attributes are not an object: %s", encoded)
	}
	return attrs
}

func expectField(t *testing.T, object map[string]any, key string, expected any) {
	t.Helper()

	value, ok := object[key]
	if !ok {
		t.Fatalf("expected field %q to be sent, got %v", key, object)
	}
	if !reflect.DeepEqual(value, expected) {
		t.Fatalf("expected field %q to be %#v, got %#v", key, expected, value)
	}
}

func expectObject(t *testing.T, object map[string]any, key string) map[string]any {
	t.Helper()

	value, ok := object[key].(map[string]any)
	if !ok {
		t.Fatalf("expected field %q to be an object, got %#v", key, object[key])
	}
	return value
}

func TestMonitorAttributesSendAllFields(t *testing.T) {
	step := "1m"
	attrs := encodeVariables(t, MonitorAttributes{
		ServiceID:      "service-id",
		Name:           "monitor",
		Severity:       AlertSeverityHigh,
		Type:           MonitorTypeMetrics,
		EvaluationCron: "*/5 * * * *",
		Query: MonitorQueryAttributes{
			Metrics: &MonitorMetricsQueryAttributes{Query: "up", Step: &step},
		},
		Threshold: MonitorThresholdAttributes{Aggregate: MonitorAggregateMax, Value: 0.5},
	})

	expectField(t, attrs, "serviceId", "service-id")
	expectField(t, attrs, "severity", "HIGH")
	expectField(t, attrs, "type", "METRICS")
	for _, key := range []string{"workbenchId", "prompt", "modes", "description", "alertTemplate"} {
		expectField(t, attrs, key, nil)
	}

	threshold := expectObject(t, attrs, "threshold")
	expectField(t, threshold, "aggregate", "MAX")
	expectField(t, threshold, "value", 0.5)

	query := expectObject(t, attrs, "query")
	expectField(t, query, "log", nil)

	metrics := expectObject(t, query, "metrics")
	expectField(t, metrics, "query", "up")
	expectField(t, metrics, "step", "1m")
	for _, key := range []string{"tool", "duration", "options"} {
		expectField(t, metrics, key, nil)
	}
}

func TestMonitorAttributesSendEmptyLists(t *testing.T) {
	attrs := encodeVariables(t, MonitorAttributes{
		Type: MonitorTypeLog,
		Query: MonitorQueryAttributes{
			Log: &MonitorLogQueryAttributes{Query: "error", BucketSize: "5m"},
		},
		Modes: &WorkbenchJobModesAttributes{
			Kubernetes: &WorkbenchJobKubernetesModesAttributes{},
		},
	})

	log := expectObject(t, expectObject(t, attrs, "query"), "log")
	expectField(t, log, "facets", []any{})
	expectField(t, log, "options", nil)
	expectField(t, expectObject(t, attrs, "query"), "metrics", nil)

	modes := expectObject(t, attrs, "modes")
	for _, key := range []string{"plan", "verification", "model", "coding", "budget"} {
		expectField(t, modes, key, nil)
	}
	kubernetes := expectObject(t, modes, "kubernetes")
	expectField(t, kubernetes, "excludeNamespaces", []any{})
	expectField(t, kubernetes, "requireNamespaces", []any{})
	expectField(t, kubernetes, "update", nil)
}

func TestDashboardAttributesSendAllFields(t *testing.T) {
	workbenchID := "workbench-id"
	name := "dashboard"

	attrs := encodeVariables(t, DashboardAttributes{WorkbenchID: &workbenchID, Name: &name})
	expectField(t, attrs, "workbenchId", workbenchID)
	expectField(t, attrs, "name", name)
	expectField(t, attrs, "description", nil)
	expectField(t, attrs, "graphs", []any{})
	expectField(t, attrs, "inputs", []any{})

	options := `{"collapsed":true}`
	attrs = encodeVariables(t, DashboardAttributes{
		Graphs: []*DashboardGraphAttributes{{
			Identifier: "overview",
			Type:       DashboardGraphTypeSection,
			Options:    &options,
			Layout:     DashboardGraphLayoutAttributes{X: 0, Y: 1, W: 12, H: 2},
		}},
		Inputs: []*DashboardInputAttributes{{Name: "namespace", Type: DashboardInputTypeText}},
	})

	graphs, ok := attrs["graphs"].([]any)
	if !ok || len(graphs) != 1 {
		t.Fatalf("expected one graph, got %#v", attrs["graphs"])
	}
	graph := graphs[0].(map[string]any)
	expectField(t, graph, "identifier", "overview")
	expectField(t, graph, "type", "SECTION")
	expectField(t, graph, "options", options)
	expectField(t, graph, "layout", map[string]any{"x": 0.0, "y": 1.0, "w": 12.0, "h": 2.0})
	for _, key := range []string{"title", "description", "sectionId", "markdown", "datasource"} {
		expectField(t, graph, key, nil)
	}

	inputs, ok := attrs["inputs"].([]any)
	if !ok || len(inputs) != 1 {
		t.Fatalf("expected one input, got %#v", attrs["inputs"])
	}
	input := inputs[0].(map[string]any)
	expectField(t, input, "options", []any{})
	expectField(t, input, "datasource", nil)
}

func TestWorkbenchCodingAttributesSendEmptyRepositories(t *testing.T) {
	mode := AgentRunModeWrite
	attrs := encodeVariables(t, WorkbenchCodingAttributes{Mode: &mode, Repositories: []*string{}})
	expectField(t, attrs, "mode", "WRITE")
	expectField(t, attrs, "repositories", []any{})
}

func TestWorkbenchCodingRepositoriesInWorkbenchAttributes(t *testing.T) {
	mode := AgentRunModeWrite
	repository := "git@github.com:pluralsh/console.git"
	tests := []struct {
		name         string
		repositories []*string
		expected     []any
	}{
		{name: "empty", repositories: []*string{}, expected: []any{}},
		{name: "nil", expected: []any{}},
		{name: "populated", repositories: []*string{&repository}, expected: []any{repository}},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			attrs := encodeVariables(t, WorkbenchAttributes{
				Name: "workbench",
				Configuration: &WorkbenchConfigurationAttributes{
					Coding: &WorkbenchCodingAttributes{Mode: &mode, Repositories: tt.repositories},
				},
			})
			coding := expectObject(t, expectObject(t, attrs, "configuration"), "coding")
			expectField(t, coding, "repositories", tt.expected)
		})
	}
}

func TestWorkbenchAttributesPreserveExplicitEmptyLists(t *testing.T) {
	tests := []struct {
		name  string
		input WorkbenchAttributes
		key   string
	}{
		{name: "omitted"},
		{name: "empty tools", input: WorkbenchAttributes{ToolAssociations: []*WorkbenchToolAssociationAttributes{}}, key: "toolAssociations"},
		{name: "empty read bindings", input: WorkbenchAttributes{ReadBindings: []*PolicyBindingAttributes{}}, key: "readBindings"},
		{name: "empty write bindings", input: WorkbenchAttributes{WriteBindings: []*PolicyBindingAttributes{}}, key: "writeBindings"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			tt.input.Name = "workbench"
			got := encodeVariables(t, tt.input)
			want := map[string]any{"name": "workbench"}
			if tt.key != "" {
				want[tt.key] = []any{}
			}
			if !reflect.DeepEqual(got, want) {
				t.Fatalf("expected attributes %#v, got %#v", want, got)
			}
		})
	}
}

func TestTemporaryCredentialAttributesSendAllLists(t *testing.T) {
	groupID := "group-id"
	got := encodeVariables(t, TemporaryCredentialAttributes{
		Name:      "jit",
		GroupName: "plrl:jit:jit",
		Duration:  "30m",
		RequestBindings: []*PolicyBindingAttributes{
			{GroupID: &groupID},
		},
	})

	want := map[string]any{
		"name":            "jit",
		"groupName":       "plrl:jit:jit",
		"duration":        "30m",
		"targets":         []any{"KUBERNETES"},
		"projectId":       nil,
		"tags":            "{}",
		"clusters":        []any{},
		"requestBindings": []any{map[string]any{"groupId": "group-id"}},
		"approveBindings": []any{},
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("expected attributes %#v, got %#v", want, got)
	}
}

func TestTemporaryCredentialAttributesSendSelectors(t *testing.T) {
	projectID := "project-id"
	tags := `{"env":"prod"}`
	got := encodeVariables(t, TemporaryCredentialAttributes{
		Name:      "jit",
		GroupName: "plrl:jit:jit",
		Duration:  "30m",
		ProjectID: &projectID,
		Tags:      &tags,
	})

	expectField(t, got, "projectId", "project-id")
	expectField(t, got, "tags", `{"env":"prod"}`)
	expectField(t, got, "clusters", []any{})
}

func TestTemporaryCredentialAttributesSendTargets(t *testing.T) {
	console := TemporaryCredentialTargetConsole
	kubernetes := TemporaryCredentialTargetKubernetes
	got := encodeVariables(t, TemporaryCredentialAttributes{
		Name:      "jit",
		GroupName: "plrl:jit:jit",
		Duration:  "30m",
		Targets:   []*TemporaryCredentialTarget{&console, &kubernetes},
	})
	expectField(t, got, "targets", []any{"CONSOLE", "KUBERNETES"})

	got = encodeVariables(t, TemporaryCredentialAttributes{
		Name:      "jit",
		GroupName: "plrl:jit:jit",
		Duration:  "30m",
		Targets:   []*TemporaryCredentialTarget{},
	})
	expectField(t, got, "targets", []any{"KUBERNETES"})
}

func TestWorkbenchSkillsAttributesSendEmptyFiles(t *testing.T) {
	skills := WorkbenchSkillsAttributes{Files: []*string{}}
	expectField(t, encodeVariables(t, skills), "files", []any{})

	skills.Ref = &GitRefAttributes{Ref: "main", Folder: "skills", Files: []string{}}
	attrs := encodeVariables(t, WorkbenchAttributes{Skills: &skills})
	nested := expectObject(t, attrs, "skills")
	expectField(t, nested, "files", []any{})
	expectField(t, nested, "ref", map[string]any{"ref": "main", "folder": "skills", "files": []any{}})
}

func TestHelmConfigAttributesClearOmittedScriptFields(t *testing.T) {
	pythonFile := "values.py"
	attrs := encodeVariables(t, ServiceUpdateAttributes{
		Helm: &HelmConfigAttributes{
			PythonFile: &pythonFile,
		},
	})

	helm := expectObject(t, attrs, "helm")
	expectField(t, helm, "pythonFile", pythonFile)
	for _, key := range []string{
		"luaScript", "luaFile", "luaFolder",
		"pythonScript", "pythonFolder", "kustomizePostrender",
	} {
		expectField(t, helm, key, nil)
	}
	// Nested objects must stay omitted when unset; null triggers "set is invalid".
	for _, key := range []string{"set", "git", "repository", "values", "chart"} {
		if _, ok := helm[key]; ok {
			t.Fatalf("expected field %q to be omitted, got %#v", key, helm[key])
		}
	}
}

func TestOtherInputsStillOmitEmptyFields(t *testing.T) {
	// Monitor, dashboard, and Workbench coding and skills inputs send full state.
	// Helm config and Workbench attributes include selected fields so they can be cleared.
	// Other inputs use the generated omitempty tags.
	attrs := encodeVariables(t, WorkbenchJobModesAttributes{})
	if len(attrs) != 0 {
		t.Fatalf("expected empty fields to be omitted, got %v", attrs)
	}
}

func TestGlobalServiceAttributesPreserveExplicitEmptyIgnoreClusters(t *testing.T) {
	emptyIgnoreClusters := []*string{}
	attrs := encodeVariables(t, GlobalServiceAttributes{
		Name:           "global-service",
		IgnoreClusters: &emptyIgnoreClusters,
	})
	expectField(t, attrs, "ignoreClusters", []any{})

	attrs = encodeVariables(t, GlobalServiceAttributes{Name: "global-service"})
	if _, ok := attrs["ignoreClusters"]; ok {
		t.Fatalf("expected unset ignoreClusters to be omitted, got %v", attrs)
	}
}
