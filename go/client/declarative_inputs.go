package client

import (
	"encoding/json"
	"fmt"
	"reflect"
	"strings"
)

// Generated inputs omit nil and empty fields, and Console keeps the stored value of omitted fields.
// These inputs describe the full desired state, so they send every field instead:
// nil pointers as null and nil lists as [] (Console rejects null for embedded lists).

// MarshalJSON sends all fields of the monitor attributes, see above.
func (in MonitorAttributes) MarshalJSON() ([]byte, error) {
	return marshalFullInput(reflect.ValueOf(in))
}

// MarshalJSON sends all fields of the dashboard attributes, see above.
func (in DashboardAttributes) MarshalJSON() ([]byte, error) {
	return marshalFullInput(reflect.ValueOf(in))
}

// MarshalJSON sends all coding attributes so an empty repositories list clears the stored value.
func (in WorkbenchCodingAttributes) MarshalJSON() ([]byte, error) {
	return marshalFullInput(reflect.ValueOf(in))
}

// MarshalJSON sends the full skills configuration, including empty file lists.
func (in WorkbenchSkillsAttributes) MarshalJSON() ([]byte, error) {
	return marshalFullInput(reflect.ValueOf(in))
}

// MarshalJSON omits nil associations and bindings and sends explicit empty lists to clear them.
func (in WorkbenchAttributes) MarshalJSON() ([]byte, error) {
	type alias WorkbenchAttributes
	return json.Marshal(struct {
		alias
		ToolAssociations []*WorkbenchToolAssociationAttributes `json:"toolAssociations,omitzero"`
		ReadBindings     []*PolicyBindingAttributes            `json:"readBindings,omitzero"`
		WriteBindings    []*PolicyBindingAttributes            `json:"writeBindings,omitzero"`
	}{
		alias:            alias(in),
		ToolAssociations: in.ToolAssociations,
		ReadBindings:     in.ReadBindings,
		WriteBindings:    in.WriteBindings,
	})
}

// MarshalJSON always sends the targets, project, tags, cluster and binding lists (empty targets as
// [KUBERNETES], a nil project as null, nil tags as {} and nil lists as []), since a temporary credential
// describes its full desired state and an omitted selector or list would keep stale targets, clusters or
// bindings.
func (in TemporaryCredentialAttributes) MarshalJSON() ([]byte, error) {
	type alias TemporaryCredentialAttributes
	tags := "{}"
	if in.Tags != nil {
		tags = *in.Tags
	}
	targets := in.Targets
	if len(targets) == 0 {
		kubernetes := TemporaryCredentialTargetKubernetes
		targets = []*TemporaryCredentialTarget{&kubernetes}
	}
	return json.Marshal(struct {
		alias
		Targets         []*TemporaryCredentialTarget            `json:"targets"`
		ProjectID       *string                                 `json:"projectId"`
		Tags            string                                  `json:"tags"`
		Clusters        []*TemporaryCredentialClusterAttributes `json:"clusters"`
		RequestBindings []*PolicyBindingAttributes              `json:"requestBindings"`
		ApproveBindings []*PolicyBindingAttributes              `json:"approveBindings"`
	}{
		alias:           alias(in),
		Targets:         targets,
		ProjectID:       in.ProjectID,
		Tags:            tags,
		Clusters:        emptyIfNil(in.Clusters),
		RequestBindings: emptyIfNil(in.RequestBindings),
		ApproveBindings: emptyIfNil(in.ApproveBindings),
	})
}

func emptyIfNil[T any](items []T) []T {
	if items == nil {
		return []T{}
	}
	return items
}

// MarshalJSON keeps omitempty for most helm fields (sending null for nested
// objects like "set"/"git"/"repository" is rejected by Console), but always
// includes the lua/python script and kustomizePostrender fields so CR updates can clear them (e.g.
// dropping luaFile when switching to pythonFile).
func (in HelmConfigAttributes) MarshalJSON() ([]byte, error) {
	type alias HelmConfigAttributes
	encoded, err := json.Marshal(alias(in))
	if err != nil {
		return nil, err
	}

	fields := map[string]any{}
	if err := json.Unmarshal(encoded, &fields); err != nil {
		return nil, err
	}

	fields["luaScript"] = in.LuaScript
	fields["luaFile"] = in.LuaFile
	fields["luaFolder"] = in.LuaFolder
	fields["pythonScript"] = in.PythonScript
	fields["pythonFile"] = in.PythonFile
	fields["pythonFolder"] = in.PythonFolder
	fields["kustomizePostrender"] = in.KustomizePostrender

	return json.Marshal(fields)
}

// marshalFullInput encodes a value without omitting fields. It walks structs directly,
// ignoring their MarshalJSON methods, which prevents infinite recursion.
func marshalFullInput(v reflect.Value) ([]byte, error) {
	switch v.Kind() {
	case reflect.Invalid:
		return []byte("null"), nil
	case reflect.Pointer, reflect.Interface:
		if v.IsNil() {
			return []byte("null"), nil
		}
		return marshalFullInput(v.Elem())
	case reflect.Slice, reflect.Array:
		items := make([]json.RawMessage, 0, v.Len())
		for i := range v.Len() {
			item, err := marshalFullInput(v.Index(i))
			if err != nil {
				return nil, err
			}
			items = append(items, item)
		}
		return json.Marshal(items)
	case reflect.Struct:
		t := v.Type()
		fields := make(map[string]json.RawMessage, t.NumField())
		for i := range t.NumField() {
			field := t.Field(i)
			if !field.IsExported() {
				continue
			}

			name := jsonFieldName(field)
			if name == "-" {
				continue
			}

			value, err := marshalFullInput(v.Field(i))
			if err != nil {
				return nil, fmt.Errorf("failed to encode %s.%s: %w", t.Name(), field.Name, err)
			}
			fields[name] = value
		}
		return json.Marshal(fields)
	default:
		// Scalars and enums (enums implement json.Marshaler).
		return json.Marshal(v.Interface())
	}
}

func jsonFieldName(field reflect.StructField) string {
	name, _, _ := strings.Cut(field.Tag.Get("json"), ",")
	if name == "" {
		return field.Name
	}
	return name
}
