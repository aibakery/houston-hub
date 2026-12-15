package manifest

import (
	"encoding/json"
	"testing"
)

func TestAccountFactsValidationAndDiscovery(t *testing.T) {
	base, err := Parse([]byte(factsManifest))
	if err != nil {
		t.Fatal(err)
	}
	method := base.Auth["oauth"]
	method.TokenResponse.Label = ""
	method.Account = &OAuthAccount{URL: "https://api.example.com/account", Label: "/name", Facts: map[string]string{"root_id": "/root"}, Headers: map[string]HeaderValue{"X-Team": {Value: "{{auth.oauth.team_id}}"}}}
	base.Auth["oauth"] = method
	base.Proxy[0].Action.Headers.Set["X-Root"] = HeaderValue{Value: "{{auth.oauth.root_id}}"}
	if err := base.Validate(); err != nil {
		t.Fatal(err)
	}
	discovered := base.DiscoveryAuth("oauth", nil, map[string]string{"root_id": "root-one", "team_id": "team-one", "undeclared": "secret"})
	if discovered.Facts["root_id"] != "root-one" || discovered.Facts["team_id"] != "team-one" || len(discovered.Facts) != 2 {
		t.Fatalf("account facts not projected: %#v", discovered)
	}
	for _, tc := range []struct {
		name string
		edit func(*OAuthAccount)
	}{
		{"duplicate", func(a *OAuthAccount) { a.Facts["team_id"] = "/other" }},
		{"credential name", func(a *OAuthAccount) { a.Facts["access_token"] = "/other" }},
		{"credential selector", func(a *OAuthAccount) { a.Facts["root_id"] = "/access_token" }},
		{"invalid pointer", func(a *OAuthAccount) { a.Facts["root_id"] = "root" }},
		{"self dependency", func(a *OAuthAccount) { a.Headers["X-Root"] = HeaderValue{Value: "{{auth.oauth.root_id}}"} }},
		{"combined bound", func(a *OAuthAccount) {
			for i := range MaxFacts {
				a.Facts[string(rune('a'+i))] = "/root"
			}
		}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			encoded, _ := json.Marshal(base)
			candidate, err := Parse(encoded)
			if err != nil {
				t.Fatal(err)
			}
			tc.edit(candidate.Auth["oauth"].Account)
			if err := candidate.Validate(); err == nil {
				t.Fatal("accepted invalid account identity declaration")
			}
		})
	}
}
