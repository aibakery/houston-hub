package manifest

import (
	"reflect"
	"strings"
	"testing"
)

func conditionalAccessManifest(t *testing.T) *Manifest {
	t.Helper()
	m := accessManifest(t, `[{"values":["user"]},{"if":"{{ allows access.code \"read\" }}","values":["code"]},{"if":"{{ allows access.gists \"read\" }}","values":["gist"]}]`, `[{"match":{"protocol":"http","host":["base.example.com"]},"action":{}},{"if":"{{ allows access.gists \"write\" }}","match":{"protocol":"http","host":["gists.example.com"]},"action":{}}]`)
	m.Config = map[string]Field{
		"enabled": {Type: "boolean", Label: "Enable code", Required: true},
		"details": {Type: "string", Label: "Details", If: `{{ allows access.gists "read" }}`, Default: "active"},
	}
	m.Access[0].If = `{{ is config.enabled true }}`
	m.Access[1].If = `{{ allows access.code "read" }}`
	if err := m.Validate(); err != nil {
		t.Fatal(err)
	}
	return m
}

func TestConditionalAccessResolvesDependenciesAndAuthority(t *testing.T) {
	m := conditionalAccessManifest(t)
	for _, enabled := range []bool{false, true} {
		for _, draft := range []bool{false, true} {
			in := Inputs{Method: "oauth", Config: map[string]any{"enabled": enabled}, Access: map[string]string{"code": "write", "gists": "write"}}
			r, err := m.resolve(in, draft, false)
			if err != nil {
				t.Fatal(err)
			}
			wantLevel, wantScopes, wantRules := "none", []string{"user"}, []int{0}
			if enabled {
				wantLevel, wantScopes, wantRules = "write", []string{"user", "code", "gist"}, []int{0, 1}
			}
			for _, name := range []string{"code", "gists"} {
				if r.Access[name] != wantLevel || r.Context.Access[name].Level != wantLevel || r.InactiveAccess[name] == enabled {
					t.Fatalf("enabled=%v draft=%v: access=%v context=%v inactive=%v", enabled, draft, r.Access, r.Context.Access, r.InactiveAccess)
				}
			}
			if !reflect.DeepEqual(r.Scopes, wantScopes) || !reflect.DeepEqual(r.ProxyIndices, wantRules) {
				t.Fatalf("enabled=%v: scopes=%v rules=%v", enabled, r.Scopes, r.ProxyIndices)
			}
			if _, present := r.Context.Config["details"]; present != enabled {
				t.Fatalf("dependent config used inactive access: %v", r.Context.Config)
			}
		}
	}
}

func TestConditionalAccessDraftsAndMissingInputs(t *testing.T) {
	m := conditionalAccessManifest(t)
	r, err := m.ResolveDraft(Inputs{Config: map[string]any{"enabled": true}})
	if err != nil || r.Access["code"] != "read" || r.Access["gists"] != "none" || len(r.InactiveAccess) != 0 {
		t.Fatalf("active draft defaults: %+v, %v", r, err)
	}
	r, err = m.Resolve(Inputs{Method: "oauth", Config: map[string]any{"enabled": false}})
	if err != nil || r.Access["code"] != "none" || r.Access["gists"] != "none" {
		t.Fatalf("inactive rows require no input: %+v, %v", r, err)
	}
	for _, draft := range []bool{false, true} {
		_, err := m.resolve(Inputs{Config: map[string]any{"enabled": false}, Access: map[string]string{"code": "invalid"}}, draft, false)
		if err == nil || !strings.Contains(err.Error(), `access.code has no level "invalid"`) {
			t.Fatalf("draft=%v: malformed inactive access must be rejected: %v", draft, err)
		}
	}
	for _, config := range []map[string]any{nil, {"enabled": "invalid"}} {
		in := Inputs{Method: "oauth", Config: config, Access: map[string]string{"code": "write", "gists": "write"}}
		r, err := m.ResolveDraft(in)
		if err != nil || r.Access["code"] != "none" || r.Access["gists"] != "none" || !r.InactiveAccess["code"] || !r.InactiveAccess["gists"] || len(r.Scopes) > 1 {
			t.Fatalf("invalid dependency must fail closed in drafts: %+v, %v", r, err)
		}
		if _, err := m.Resolve(in); err == nil {
			t.Fatal("invalid dependency accepted for a saved connection")
		}
	}
}

func TestConditionalAccessValidation(t *testing.T) {
	for _, tc := range []struct {
		name   string
		change func(*Manifest)
		want   string
	}{
		{"self cycle", func(m *Manifest) { m.Access[0].If = `{{ allows access.code "read" }}` }, "dependency cycle"},
		{"row cycle", func(m *Manifest) { m.Access[0].If = `{{ allows access.gists "read" }}` }, "dependency cycle"},
		{"config cycle", func(m *Manifest) { m.Access[0].If = `{{ isDefined config.details }}` }, "dependency cycle"},
		{"unknown reference", func(m *Manifest) { m.Access[0].If = `{{ isDefined config.missing }}` }, "undeclared reference"},
		{"secret reference", func(m *Manifest) {
			m.Config["secret"] = Field{Type: "secret", Label: "Secret"}
			m.Access[0].If = `{{ isDefined config.secret }}`
		}, "secret references"},
		{"auth reference", func(m *Manifest) { m.Access[0].If = `{{ isDefined auth.oauth }}` }, "auth references forbidden"},
		{"missing none", func(m *Manifest) { m.Access[0].Levels = m.Access[0].Levels[1:] }, "require a none level"},
		{"consent opt out", func(m *Manifest) {
			f := m.Config["enabled"]
			v := false
			f.ReauthorizeOnChange = &v
			m.Config["enabled"] = f
		}, "reauthorize_on_change cannot be false"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			m := conditionalAccessManifest(t)
			tc.change(m)
			if err := m.Validate(); err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("want %q, got %v", tc.want, err)
			}
		})
	}
}
