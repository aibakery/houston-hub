package manifest

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"
)

func bodyPath(names ...string) XMLPath {
	out := XMLPath{}
	for _, n := range names {
		out = append(out, XMLName{Name: n})
	}
	return out
}
func TestXMLCredentialsAndSignature(t *testing.T) {
	// RFC 1321 vector: MD5("abc") = 900150983cd24fb0d6963f7d28e17f72.
	recipe := HTTPRecipe{Body: &BodyAction{XML: &XMLBody{Set: []XMLSet{{Path: bodyPath("Request", "Account"), Value: "{{config.account}}"}, {Path: bodyPath("Request", "Password"), Value: "{{config.password}}"}}, Signatures: []XMLSignature{{Path: bodyPath("Request", "Security"), Algorithm: "md5_upper", Fields: []XMLPath{bodyPath("Request", "Account"), bodyPath("Request", "Value")}, Secret: "{{config.key}}"}}}}}
	c := Context{Config: map[string]any{"account": "a", "password": "a<&\"'é", "key": "c"}}
	original := []byte(`<Request><Account>forged</Account><Value>b</Value><Password/><Security>forged</Security><Other attr="retained">public</Other></Request>`)
	out, secrets, err := recipe.PrepareBody(c, original)
	if err != nil {
		t.Fatal(err)
	}
	leaves, err := xmlLeaves(out, []XMLPath{bodyPath("Request", "Account"), bodyPath("Request", "Password"), bodyPath("Request", "Security"), bodyPath("Request", "Other")})
	if err != nil {
		t.Fatal(err)
	}
	for name, want := range map[string]string{"Account": "a", "Password": "a<&\"'é", "Security": "900150983CD24FB0D6963F7D28E17F72", "Other": "public"} {
		if got := leaves[xmlPathKey(bodyPath("Request", name))][0].text.String(); got != want {
			t.Fatalf("%s=%q, want %q", name, got, want)
		}
	}
	if strings.Contains(string(original), "900150983") || !strings.Contains(string(out), `<Other attr="retained">public</Other>`) {
		t.Fatal("request snapshot or unrelated data changed")
	}
	for _, credential := range []string{"a<&\"'é", "c", "900150983CD24FB0D6963F7D28E17F72", "900150983cd24fb0d6963f7d28e17f72"} {
		if !slices.Contains(secrets, credential) {
			t.Fatal("credential echo missing from redaction")
		}
	}
}
func TestXMLCredentialRejectsAmbiguousBodies(t *testing.T) {
	path := XMLPath{{Namespace: "urn:carrier", Name: "Request"}, {Namespace: "urn:carrier", Name: "Password"}}
	r := HTTPRecipe{Body: &BodyAction{XML: &XMLBody{Set: []XMLSet{{Path: path, Value: "{{config.token}}"}}}}}
	for _, body := range []string{
		`<Request xmlns="urn:carrier"><Password></Password></Request>`,
		`<c:Request xmlns:c="urn:carrier"><c:Password/></c:Request>`,
	} {
		out, _, err := r.PrepareBody(Context{Config: map[string]any{"token": "private"}}, []byte(body))
		if err != nil || !strings.Contains(string(out), "private") {
			t.Fatalf("valid namespaces: %v", err)
		}
	}
	for _, body := range []string{
		`<Request xmlns="urn:evil"><Password/></Request>`,
		`<Request xmlns="urn:carrier"><Password xmlns="urn:evil"/></Request>`,
		`<Request xmlns="urn:carrier"><Password/><Password/></Request>`,
		`<Request xmlns="urn:carrier"><Password><Nested/></Password></Request>`,
		`<Request xmlns="urn:carrier" xmlns="urn:evil"><Password/></Request>`,
		`<Request xmlns="urn:carrier"><Password a="1" a="2"/></Request>`,
		`<Request xmlns="urn:carrier" xmlns:a="urn:a" xmlns:b="urn:a"><Password a:x="1" b:x="2"/></Request>`,
		`<Request xmlns="urn:carrier"><Password/><unknown:Other/></Request>`,
		`<!DOCTYPE Request [<!ENTITY pass SYSTEM "file:///secret">]><Request xmlns="urn:carrier"><Password>&pass;</Password></Request>`,
		`<Request xmlns="urn:carrier"><Password>&unknown;</Password></Request>`,
		`<Request xmlns="urn:carrier"><Password/></Request><Other/>`,
		`<Request xmlns="urn:carrier"><Password/></Wrong>`,
		`<Request xmlns="urn:carrier"><Password/></Request>trailing`,
		`<Request xmlns="urn:carrier"><Password/></Request><?processing bad?>`,
		`<Request xmlns="urn:carrier">` + strings.Repeat("<a>", 65) + strings.Repeat("</a>", 65) + `<Password/></Request>`,
	} {
		out, secrets, err := r.PrepareBody(Context{Config: map[string]any{"token": "private"}}, []byte(body))
		if err == nil || out != nil || secrets != nil || strings.Contains(err.Error(), "private") {
			t.Errorf("unsafe XML accepted: %s: %v", body, err)
		}
	}
}
func TestSOAPBodyCannotSmuggleAnotherOperation(t *testing.T) {
	ns := "http://schemas.xmlsoap.org/soap/envelope/"
	p := XMLPath{{Namespace: ns, Name: "Envelope"}, {Namespace: ns, Name: "Body"}, {Name: "Create"}, {Name: "Password"}}
	r := HTTPRecipe{Body: &BodyAction{XML: &XMLBody{Set: []XMLSet{{Path: p, Value: "{{config.token}}"}}}}}
	for _, inside := range []string{`<Other/><Create><Password/></Create>`, `<Create><Password/></Create><Other/>`, `<Create><Password/></Create></s:Body><s:Body><Other/>`, `text<Create><Password/></Create>`} {
		body := `<s:Envelope xmlns:s="` + ns + `"><s:Body>` + inside + `</s:Body></s:Envelope>`
		if _, _, err := r.PrepareBody(Context{Config: map[string]any{"token": "private"}}, []byte(body)); err == nil {
			t.Fatal("multiple SOAP operations accepted")
		}
	}
}
func TestJSONCredentialsAreStructural(t *testing.T) {
	r := HTTPRecipe{Body: &BodyAction{JSON: &JSONBody{Set: []JSONSet{{Path: "/context/a~1b~0c", Value: "{{config.token}}"}}}}}
	out, secrets, err := r.PrepareBody(Context{Config: map[string]any{"token": "private\"<&"}}, []byte(`{"context":{"a/b~c":"forged"},"n":9007199254740993,"label":"{{config.token}}","optional":null,"items":[]}`))
	if err != nil {
		t.Fatal(err)
	}
	var result map[string]any
	d := json.NewDecoder(strings.NewReader(string(out)))
	d.UseNumber()
	if err := d.Decode(&result); err != nil {
		t.Fatal(err)
	}
	if result["context"].(map[string]any)["a/b~c"] != "private\"<&" || result["n"] != json.Number("9007199254740993") || result["label"] != "{{config.token}}" || len(secrets) != 1 {
		t.Fatal("structural substitution changed other data")
	}
	if items, ok := result["items"].([]any); !ok || len(items) != 0 {
		t.Fatal("empty array was changed")
	}
	for _, body := range []string{`{"context":{"a/b~c":"","a/b~c":"forged"}}`, `{"context":{"a/b~c":{}}}`, `{"context":{}}`, `{"context":[""]}`, `{"context":{"a/b~c":""}} {}`, `{"context":{"a/b~c":""}} trailing`} {
		if _, _, err := r.PrepareBody(Context{Config: map[string]any{"token": "private"}}, []byte(body)); err == nil {
			t.Fatal("ambiguous JSON accepted", body)
		}
	}
}
func TestBodyManifestValidationAndResolution(t *testing.T) {
	good := `{"xml":{"set":[{"path":[{"namespace":"","name":"Request"},{"namespace":"","name":"Password"}],"value":"{{config.token}}"}]}}`
	for _, body := range []string{good, `{"json":{"set":[{"path":"/apiKey","value":"{{config.token}}"}]}}`} {
		m := parseRules(t, `[{"match":{"protocol":"http","host":["api.example.com"]},"action":{"body":`+body+`}}]`)
		data, err := json.Marshal(m)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := Parse(data); err != nil {
			t.Fatal("snapshot", err)
		}
		resolved, err := m.Resolve(Inputs{Config: map[string]any{"token": "private"}})
		if err != nil {
			t.Fatal(err)
		}
		if _, ok := resolved.PublicConfig["token"]; ok {
			t.Fatal("secret exposed in public config")
		}
	}
	for _, body := range []string{`{}`, `{"xml":{}}`, `{"json":{"set":[]}}`, `{"json":{"set":[{"path":"/x~2","value":"literal"}]}}`, `{"json":{"set":[{"path":"/x","value":"{{config.missing}}"}]}}`, strings.Replace(good, `"name":"Password"`, `"name":"*"`, 1), `{"xml":{"signatures":[{"path":[{"namespace":"","name":"Security"}],"algorithm":"sha256","fields":[[{"namespace":"","name":"Field"}]],"secret":"{{config.token}}"}]}}`} {
		if _, err := Parse([]byte(ruleManifest(`[{"match":{"protocol":"http","host":["api.example.com"]},"action":{"body":` + body + `}}]`))); err == nil {
			t.Fatal("invalid manifest body accepted", body)
		}
	}
	for _, owner := range []string{"config", "publisher"} {
		raw := `{"schema_version":2,"name":"Body","files":["main.lua"],"publisher":{"token":{"type":"secret","label":"Token"},"host":{"type":"string","label":"Host","required":true}},"config":{"host":{"type":"string","label":"Host","required":true}},"proxy":[{"match":{"protocol":"http","host":["{{` + owner + `.host}}"]},"action":{"body":{"json":{"set":[{"path":"/key","value":"{{publisher.token}}"}]}}}}]}`
		_, err := Parse([]byte(raw))
		if (err == nil) != (owner == "publisher") {
			t.Fatalf("publisher ownership %s: %v", owner, err)
		}
	}
}

func TestBodyPublicIdentifiersCannotDeclassifySecrets(t *testing.T) {
	for _, value := range []string{"{{config.token}}", "prefix={{config.token}}", "{{config.label || config.token}}", "{{auth.key.token}}"} {
		fields := `"config":{"token":{"type":"secret","label":"Token","required":true},"label":{"type":"string","label":"Identifier"}},"auth":{"key":{"type":"manual","label":"Key","config":{"token":{"type":"secret","label":"Token","required":true}}}}`
		for _, body := range []string{`{"json":{"set":[{"path":"/id","value":"` + value + `","public":true}]}}`, `{"xml":{"set":[{"path":[{"namespace":"","name":"ID"}],"value":"` + value + `","public":true}]}}`} {
			raw := `{"schema_version":2,"name":"Public fixture","files":["main.lua"],` + fields + `,"proxy":[{"match":{"protocol":"http","host":["api.example.com"]},"action":{"body":` + body + `}}]}`
			if _, err := Parse([]byte(raw)); err == nil {
				t.Fatal("public marker accepted secret reference", value)
			}
		}
	}
	m, err := Parse([]byte(`{"schema_version":2,"name":"Public fixture","files":["main.lua"],"config":{"merchant":{"type":"string","label":"Merchant","required":true},"password":{"type":"secret","label":"Password","required":true}},"proxy":[{"match":{"protocol":"http","host":["api.example.com"]},"action":{"body":{"xml":{"set":[{"path":[{"namespace":"","name":"Request"},{"namespace":"","name":"CustomerId"}],"value":"{{config.merchant}}","public":true},{"path":[{"namespace":"","name":"Request"},{"namespace":"","name":"Password"}],"value":"{{config.password}}"}]}}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	m, err = Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	r, err := m.Resolve(Inputs{Config: map[string]any{"merchant": "BDTEST", "password": "private-password"}})
	if err != nil {
		t.Fatal(err)
	}
	recipe, err := r.Proxy.HTTPRecipe("POST", "https://api.example.com/labels", nil)
	if err != nil {
		t.Fatal(err)
	}
	body, secrets, err := recipe.PrepareBody(r.Context, []byte(`<Request><CustomerId/><Password/></Request>`))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(body), "<CustomerId>BDTEST</CustomerId>") || len(secrets) != 1 || secrets[0] != "private-password" {
		t.Fatal("public merchant ID classified as credential")
	}
	if r.PublicConfig["merchant"] != "BDTEST" {
		t.Fatal("public merchant ID unavailable to connector")
	}
}
