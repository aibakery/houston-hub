package manifest

import (
	"encoding/json"
	"slices"
	"testing"
)

func TestHideScopesContract(t *testing.T) {
	const method = `"type":"oauth2","label":"OAuth","authorize_url":"https://example.com/auth","token_url":"https://example.com/token","client_id":"{{config.client_id}}","client_auth":"none","scopes":[{"values":["files.read"]}]`
	for _, tc := range []struct {
		name, option string
		hidden       bool
	}{
		{"default", "", false},
		{"shown", `,"hide_scopes":false`, false},
		{"hidden", `,"hide_scopes":true`, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			m, err := Parse([]byte(brandManifest(method+tc.option, "access_token")))
			if err != nil {
				t.Fatal(err)
			}
			snapshot, err := json.Marshal(m)
			if err != nil {
				t.Fatal(err)
			}
			var restored Manifest
			if err := json.Unmarshal(snapshot, &restored); err != nil {
				t.Fatal(err)
			}
			if restored.Auth["oauth"].HideScopes != tc.hidden {
				t.Fatal("scope presentation changed across the publication snapshot")
			}
			resolved, err := restored.Resolve(Inputs{Config: map[string]any{"client_id": "client"}, Method: "oauth"})
			if err != nil || !slices.Equal(resolved.Scopes, []string{"files.read"}) {
				t.Fatalf("scope presentation changed requested permissions: %+v %v", resolved, err)
			}
		})
	}
	for _, invalid := range []string{`"true"`, `1`, `null`} {
		if _, err := Parse([]byte(brandManifest(method+`,"hide_scopes":`+invalid, "access_token"))); err == nil {
			t.Fatalf("accepted non-boolean hide_scopes: %s", invalid)
		}
	}
}
