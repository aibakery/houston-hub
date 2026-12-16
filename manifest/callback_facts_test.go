package manifest

import (
	"strings"
	"testing"
)

const callbackManifest = `{"schema_version":2,"name":"Ledger","files":["main.luau"],
 "publisher":{"client_id":{"type":"string","label":"Client","required":true},"client_secret":{"type":"secret","label":"Secret","required":true}},
 "auth":{"oauth":{"type":"oauth2","label":"Connect","authorize_url":"https://example.com/authorize","token_url":"https://example.com/token","client_id":"{{publisher.client_id}}","client_secret":"{{publisher.client_secret}}","pkce":"none",
  "callback_query":{"facts":{"realm_id":"realmId"}},
  "account":{"url":"https://api.example.com/v3/company/{{auth.oauth.realm_id}}/companyinfo/{{auth.oauth.realm_id}}","label":"/CompanyInfo/CompanyName","headers":{"Authorization":{"value":"Bearer {{auth.oauth.access_token}}"}}}}},
 "proxy":[{"match":{"protocol":"http","host":["api.example.com"],"method":["GET"],"path":["/v3/company/{{auth.oauth.realm_id}}/query"]},"action":{"headers":{"set":{"Authorization":"Bearer {{auth.oauth.access_token}}"}}}}]}`

func TestCallbackFactsValidation(t *testing.T) {
	m, err := Parse([]byte(callbackManifest))
	if err != nil {
		t.Fatal(err)
	}
	if f, err := m.reference("auth.oauth.realm_id"); err != nil || f.Type != "string" {
		t.Fatalf("callback fact did not resolve as a bound string: %v %v", f, err)
	}
	discovered := m.DiscoveryAuth("oauth", nil, map[string]string{"realm_id": "9341450000000000", "undeclared": "value"})
	if discovered.Facts["realm_id"] != "9341450000000000" || len(discovered.Facts) != 1 {
		t.Fatalf("callback fact not projected to connector code: %#v", discovered)
	}
	for _, tc := range []struct{ old, new, want string }{
		{`"realm_id":"realmId"`, `"Realm":"realmId"`, "invalid or reserved OAuth fact name"},
		{`"realm_id":"realmId"`, `"refresh_token":"realmId"`, "invalid or reserved OAuth fact name"},
		{`"realm_id":"realmId"`, `"realm_id":"code"`, "reserved or invalid callback parameter"},
		{`"realm_id":"realmId"`, `"realm_id":"error"`, "reserved or invalid callback parameter"},
		{`"realm_id":"realmId"`, `"realm_id":"realm id"`, "reserved or invalid callback parameter"},
		{`"callback_query":{"facts":{"realm_id":"realmId"}}`, `"callback_query":{"facts":{}}`, "callback_query requires facts"},
		{`"pkce":"none",`, `"pkce":"none","token_response":{"facts":{"realm_id":"/realm"}},`, "has multiple sources"},
		{`"label":"/CompanyInfo/CompanyName",`, `"label":"/CompanyInfo/CompanyName","facts":{"realm_id":"/CompanyInfo/Id"},`, "has multiple sources"},
		{`/companyinfo/{{auth.oauth.realm_id}}"`, `/companyinfo/1"`, ""},
		{`https://api.example.com/v3/company/{{auth.oauth.realm_id}}/companyinfo/{{auth.oauth.realm_id}}`, `https://api.example.com/v3/companyinfo`, "account URL must use callback fact realm_id"},
		{`https://api.example.com/v3`, `https://{{auth.oauth.realm_id}}.example.com/v3`, "whole path segments"},
		{`/companyinfo/{{auth.oauth.realm_id}}`, `/companyinfo/id-{{auth.oauth.realm_id}}`, "whole path segments"},
		{`/companyinfo/{{auth.oauth.realm_id}}`, `/companyinfo?id={{auth.oauth.realm_id}}`, "whole path segments"},
		{`/companyinfo/{{auth.oauth.realm_id}}`, `/companyinfo/{{auth.oauth.realm_id}}.json`, "whole path segments"},
		{`/companyinfo/{{auth.oauth.realm_id}}`, `/companyinfo/{{auth.oauth.access_token}}`, "may only name this method's callback facts"},
		{`/companyinfo/{{auth.oauth.realm_id}}`, `/companyinfo/{{publisher.client_id}}`, "may only name this method's callback facts"},
		{`https://api.example.com/v3/company/{{auth.oauth.realm_id}}`, `HTTPS://{{auth.oauth.realm_id}}`, "whole path segments"},
		{`"pkce":"none",`, `"pkce":"none","token_response":{"facts":{"team_id":"/team"}},`, ""},
		{`"callback_query":{"facts":{"realm_id":"realmId"}},
  "account":{"url":"https://api.example.com/v3/company/{{auth.oauth.realm_id}}/companyinfo/{{auth.oauth.realm_id}}"`, `"callback_query":{"facts":{"realm_id":"realmId"}},"token_response":{"facts":{"team_id":"/team"}},
  "account":{"url":"https://api.example.com/v3/company/{{auth.oauth.realm_id}}/companyinfo/{{auth.oauth.team_id}}"`, "may only name this method's callback facts"},
	} {
		raw := strings.Replace(callbackManifest, tc.old, tc.new, 1)
		if raw == callbackManifest {
			t.Fatalf("fixture replacement %q missing", tc.old)
		}
		_, err := Parse([]byte(raw))
		if tc.want == "" && err != nil {
			t.Errorf("%s: rejected a valid declaration: %v", tc.new, err)
		}
		if tc.want != "" && (err == nil || !strings.Contains(err.Error(), tc.want)) {
			t.Errorf("%s: want %q, got %v", tc.new, tc.want, err)
		}
	}
	unverified := strings.Replace(callbackManifest, `,
  "account":{"url":"https://api.example.com/v3/company/{{auth.oauth.realm_id}}/companyinfo/{{auth.oauth.realm_id}}","label":"/CompanyInfo/CompanyName","headers":{"Authorization":{"value":"Bearer {{auth.oauth.access_token}}"}}}`, "", 1)
	if _, err := Parse([]byte(unverified)); err == nil || !strings.Contains(err.Error(), "require an account request") {
		t.Errorf("accepted browser-supplied facts without verification: %v", err)
	}
	manual := `{"schema_version":2,"name":"Token","files":["main.luau"],
 "auth":{"token":{"type":"manual","label":"Token","config":{"token":{"type":"secret","label":"Token","required":true}},"callback_query":{"facts":{"realm_id":"realmId"}}}},
 "proxy":[{"match":{"protocol":"http","host":["api.example.com"]},"action":{"headers":{"set":{"Authorization":"Bearer {{auth.token.token}}"}}}}]}`
	if _, err := Parse([]byte(manual)); err == nil || !strings.Contains(err.Error(), "manual method forbids callback_query") {
		t.Errorf("accepted callback facts without an OAuth redirect: %v", err)
	}
}
