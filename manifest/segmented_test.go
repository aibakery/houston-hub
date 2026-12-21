package manifest

import (
	"fmt"
	"strings"
	"testing"
)

func TestSegmentedDefaultsAcrossFieldOwners(t *testing.T) {
	for _, source := range []string{"config", "publisher", "auth"} {
		t.Run(source, func(t *testing.T) {
			fieldJSON := func(value string) string {
				return fmt.Sprintf(`{"type":"string","label":"Choice","display":"segmented","required":true,"options":[{"value":"read","label":"Read"},{"value":"custom","label":"Custom"}]%s}`, value)
			}
			m, err := Parse([]byte(multilineManifest(source, fieldJSON(`,"default":"custom"`))))
			if err != nil {
				t.Fatal(err)
			}
			fields := m.Config
			input := Inputs{}
			switch source {
			case "publisher":
				fields = m.Publisher
			case "auth":
				fields = m.Auth["manual"].Config
				input.Method = "manual"
			}
			resolvedValue := func(r *Resolved) any {
				switch source {
				case "publisher":
					return r.Context.Publisher["notes"]
				case "auth":
					return r.Context.Auth["manual"]["notes"]
				default:
					return r.Context.Config["notes"]
				}
			}
			resolved, err := m.ResolveDraft(input)
			if err != nil || resolvedValue(resolved) != "custom" {
				t.Fatalf("initial draft must use the declared default, not the first option: %v %v", resolved, err)
			}
			for _, invalid := range []string{"", `,"default":null`, `,"default":""`, `,"default":false`, `,"default":3`, `,"default":"unknown"`} {
				if _, err := Parse([]byte(multilineManifest(source, fieldJSON(invalid)))); err == nil {
					t.Fatalf("accepted segmented default %q", invalid)
				}
			}
			field := fields["notes"]
			field.Default = nil
			fields["notes"] = field
			if err := m.Validate(); err == nil || !strings.Contains(err.Error(), "explicit default") {
				t.Fatalf("programmatic manifests need an actionable missing-default error: %v", err)
			}
			field.Default = "custom"
			if m.Publisher == nil {
				m.Publisher = map[string]Field{}
			}
			m.Publisher["enabled"] = Field{Type: "boolean", Label: "Enabled", Default: false}
			condition := `{{ is publisher.enabled true }}`
			field.Options[1].If = condition
			fields["notes"] = field
			if err := m.Validate(); err == nil || !strings.Contains(err.Error(), "unconditional option") {
				t.Fatalf("a default that can disappear needs an actionable error: %v", err)
			}
			field.Options[1].If = ""
			field.Options[0].If = condition
			fields["notes"] = field
			if err := m.Validate(); err != nil {
				t.Fatal("conditional nondefault options remain supported:", err)
			}
			for _, enabled := range []bool{false, true} {
				input.Publisher = map[string]any{"enabled": enabled}
				resolved, err := m.ResolveDraft(input)
				if err != nil || resolvedValue(resolved) != "custom" {
					t.Fatalf("filtering other options changed the default: %v %v", resolved, err)
				}
			}
			field.If = condition
			fields["notes"] = field
			if err := m.Validate(); err != nil {
				t.Fatal("conditional segmented fields remain supported:", err)
			}
			for _, enabled := range []bool{false, true} {
				input.Publisher = map[string]any{"enabled": enabled}
				resolved, err := m.ResolveDraft(input)
				if err != nil {
					t.Fatal(err)
				}
				value := resolvedValue(resolved)
				if enabled && value != "custom" || !enabled && value != nil {
					t.Fatalf("conditional activation must apply the default only when active: enabled=%v value=%v", enabled, value)
				}
			}
		})
	}
}

func TestSegmentedDefaultResolvesDependentFields(t *testing.T) {
	m, err := Parse(presentationManifest(`"mode":{"type":"string","label":"Mode","required":true,"default":"custom","display":"segmented","options":[{"value":"read","label":"Read"},{"value":"custom","label":"Custom"}]},"note":{"type":"markdown","content":"Configure paths.","if":"{{ is config.mode \"custom\" }}"},"paths":{"type":"string","label":"Paths","default":"/Reports","if":"{{ is config.mode \"custom\" }}"}`))
	if err != nil {
		t.Fatal(err)
	}
	for _, input := range []map[string]any{nil, {"mode": "read"}, {"mode": "custom"}} {
		r, err := m.ResolveDraft(Inputs{Config: input})
		if err != nil {
			t.Fatal(err)
		}
		visible := map[string]bool{}
		for _, field := range r.ConnectionFields {
			visible[field.Name] = true
		}
		custom := input == nil || input["mode"] == "custom"
		if !visible["mode"] || visible["note"] != custom || visible["paths"] != custom || (r.PublicConfig["paths"] == "/Reports") != custom {
			t.Fatalf("default and explicit selections must resolve matching help and dependent values: %#v", r)
		}
	}
}
