package manifest

import (
	"encoding/json"
	"testing"
)

func TestGeneratedSSHKeyFieldContract(t *testing.T) {
	for _, source := range []string{"config", "auth"} {
		declaration := map[string]any{"schema_version": 2, "name": "Identity", "files": []string{"main.luau"}, "proxy": []any{map[string]any{"match": map[string]any{"protocol": "http", "host": []string{"example.com"}}, "action": map[string]any{"headers": map[string]any{"set": map[string]any{"X-Fixture": "true"}}}}}}
		fields := map[string]any{"key": map[string]any{"type": "secret", "label": "SSH identity", "generate": "ssh_key", "required": true}}
		if source == "auth" {
			declaration["auth"] = map[string]any{"key": map[string]any{"type": "manual", "label": "Houston identity", "config": fields}}
		} else {
			declaration["config"] = fields
		}
		reference := "{{config.key}}"
		if source == "auth" {
			reference = "{{auth.key.key}}"
		}
		declaration["proxy"].([]any)[0].(map[string]any)["action"].(map[string]any)["headers"].(map[string]any)["set"].(map[string]any)["X-Fixture"] = reference
		raw, _ := json.Marshal(declaration)
		m, err := Parse(raw)
		if err != nil {
			t.Fatal(err)
		}
		fieldsContract := m.Config
		if source == "auth" {
			fieldsContract = m.Auth["key"].Config
		}
		if fieldsContract["key"].Generate != "ssh_key" {
			t.Fatal("generation declaration lost")
		}
		for _, change := range []func(map[string]any){
			func(f map[string]any) { f["type"] = "string" }, func(f map[string]any) { f["generate"] = "rsa" }, func(f map[string]any) { f["default"] = "private-key" }, func(f map[string]any) { f["multiline"] = true },
		} {
			copy := map[string]any{}
			for key, value := range fields["key"].(map[string]any) {
				copy[key] = value
			}
			change(copy)
			fields["key"] = copy
			raw, _ = json.Marshal(declaration)
			if _, err = Parse(raw); err == nil {
				t.Fatal("unsafe generated field accepted")
			}
			fields["key"] = map[string]any{"type": "secret", "label": "SSH identity", "generate": "ssh_key", "required": true}
		}
	}
	for _, raw := range []string{
		`{"schema_version":2,"name":"Publisher identity","files":["main.luau"],"publisher":{"key":{"type":"secret","label":"Key"}},"proxy":[{"match":{"protocol":"http","host":["provider.example.com"]},"action":{"headers":{"set":{"Authorization":"{{publisher.key}}"}}}}]}`,
		`{"schema_version":2,"name":"Multiple identities","files":["main.luau"],"config":{"one":{"type":"secret","label":"Key"},"two":{"type":"secret","label":"Key"}},"proxy":[{"match":{"protocol":"http","host":["provider.example.com"]},"action":{"headers":{"set":{"X-One":"{{config.one}}","X-Two":"{{config.two}}"}}}}]}`,
	} {
		m, err := Parse([]byte(raw))
		if err != nil {
			t.Fatal("valid secret ownership baseline", err)
		}
		for name, field := range m.Config {
			field.Generate = "ssh_key"
			m.Config[name] = field
		}
		for name, field := range m.Publisher {
			field.Generate = "ssh_key"
			m.Publisher[name] = field
		}
		if err = m.Validate(); err == nil {
			t.Fatal("unbounded or publisher-owned key generation accepted")
		}
	}
}
