package manifest

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"
)

// mixedMailManifest serves calendars over HTTP and mail over IMAP and SMTP,
// each gated by its own access row.
func mixedMailManifest(t *testing.T) *Manifest {
	t.Helper()
	m, err := Parse([]byte(`{
		"schema_version":2,"name":"Mail","files":["main.luau"],
		"access":[
			{"name":"events","label":"Events","levels":[{"value":"none","label":"None"},{"value":"read","label":"Read"},{"value":"write","label":"Write"}],"default":"read"},
			{"name":"mail","label":"Mail","levels":[{"value":"none","label":"None"},{"value":"read","label":"Read"},{"value":"draft","label":"Draft"},{"value":"organize","label":"Organize"},{"value":"send","label":"Send"}],"default":"none"}],
		"config":{"password":{"type":"secret","label":"Password","required":true},
			"smtp_host":{"type":"string","label":"SMTP server","required":true,"if":"{{ allows access.mail \"send\" }}"}},
		"proxy":[
			{"if":"{{ allows access.events \"read\" }}","match":{"protocol":"http","host":["calendar.example.com"]},"action":{"basic_auth":{"username":"ada@example.com","password":"{{config.password}}"}}},
			{"access":"mail","match":{"protocol":"imap"},"action":{
				"connection":{"host":"imap.example.com","user":"ada@example.com","password":"{{config.password}}"},
				"smtp":{"mode":"starttls","connection":{"host":"{{config.smtp_host}}","user":"ada@example.com","password":"{{config.password}}"}}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func TestMixedConnectionGatesMailOnItsRow(t *testing.T) {
	m := mixedMailManifest(t)
	for _, events := range []string{"none", "read"} {
		for _, mail := range []string{"none", "read", "draft", "organize", "send"} {
			config := map[string]any{"password": "private-secret"}
			if mail == "send" {
				config["smtp_host"] = "smtp.example.com"
			}
			resolved, err := m.Resolve(Inputs{Access: map[string]string{"events": events, "mail": mail}, Config: config})
			if events == "none" && mail == "none" {
				if err == nil || !strings.Contains(err.Error(), "raise an access row above none") {
					t.Fatalf("a connection without any active rule: %v", err)
				}
				continue
			}
			if err != nil {
				t.Fatalf("%s/%s: %v", events, mail, err)
			}
			var want []string
			if events != "none" {
				want = append(want, "http")
			}
			if mail != "none" {
				want = append(want, "imap")
			}
			if got := resolved.Proxy.Protocols(); !slices.Equal(got, want) {
				t.Fatalf("%s/%s protocols=%v", events, mail, got)
			}
			if m.NativeWrites(resolved.Access) != (mail != "none" && mail != "read") {
				t.Fatalf("%s/%s native writes", events, mail)
			}
			_, httpErr := resolved.Proxy.HTTPRecipe("GET", "https://calendar.example.com/home", nil)
			if (httpErr == nil) != (events != "none") {
				t.Fatalf("%s/%s HTTP routing: %v", events, mail, httpErr)
			}
			rule, native := resolved.Proxy.Native()
			if native != (mail != "none") {
				t.Fatalf("%s/%s native rule active=%v", events, mail, native)
			}
			if !native {
				continue
			}
			target, err := rule.ResolveDatabase(resolved.Context)
			if err != nil {
				t.Fatal(err)
			}
			if (target.SMTP != nil) != (mail == "send") {
				t.Fatalf("%s/%s SMTP target=%#v", events, mail, target.SMTP)
			}
			if mail == "send" && (target.SMTP.Mode != "starttls" || target.SMTP.Connection.Host != "smtp.example.com" || target.SMTP.Connection.Port != 587 || target.SMTP.Connection.Password != "private-secret" || target.SMTP.Connection.TLSMode != "verify-full") {
				t.Fatalf("resolved SMTP: %#v", target.SMTP)
			}
			public, err := json.Marshal(resolved.PublicConfig)
			if err != nil || strings.Contains(string(public), "private-secret") {
				t.Fatalf("credentials exposed: %s; %v", public, err)
			}
		}
	}
	if _, err := m.Resolve(Inputs{Access: map[string]string{"events": "read", "mail": "send"}, Config: map[string]any{"password": "private-secret"}}); err == nil {
		t.Fatal("sending accepted without SMTP host")
	}
}

// The Email connector's layout: one row combines mailbox and sending levels,
// and its IMAP rule relies on that only row without naming it.
func TestSMTPSingleRowWithoutNamedAccess(t *testing.T) {
	m, err := Parse([]byte(`{
		"schema_version":2,"name":"Mail","files":["main.luau"],
		"access":[{"name":"sending","label":"Access","levels":[{"value":"read","label":"Read"},{"value":"draft","label":"Draft"},{"value":"organize","label":"Organize"},{"value":"send","label":"Send"}],"default":"read"}],
		"config":{"password":{"type":"secret","label":"Password","required":true}},
		"proxy":[{"match":{"protocol":"imap"},"action":{
			"connection":{"host":"imap.example.com","user":"ada@example.com","password":"{{config.password}}"},
			"smtp":{"mode":"tls","connection":{"host":"smtp.example.com","user":"ada@example.com","password":"{{config.password}}"}}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	for _, level := range []string{"read", "draft", "organize", "send"} {
		resolved, err := m.Resolve(Inputs{Access: map[string]string{"sending": level}, Config: map[string]any{"password": "private-secret"}})
		if err != nil {
			t.Fatal(err)
		}
		rule, ok := resolved.Proxy.Native()
		if !ok {
			t.Fatalf("%s: no native rule", level)
		}
		target, err := rule.ResolveDatabase(resolved.Context)
		if err != nil {
			t.Fatal(err)
		}
		if (target.SMTP != nil) != (level == "send") || m.NativeWrites(resolved.Access) != (level != "read") {
			t.Fatalf("%s: SMTP=%v writes=%v", level, target.SMTP, m.NativeWrites(resolved.Access))
		}
	}
}

func TestSMTPSubmissionPolicyValidation(t *testing.T) {
	for want, change := range map[string]func(*Manifest){
		"SMTP submission requires an IMAP rule": func(m *Manifest) {
			m.Proxy[1].Match.Protocol = "postgres"
			m.Proxy[1].Action.Connection.Database = "app"
		},
		"SMTP mode must be tls or starttls": func(m *Manifest) { m.Proxy[1].Action.SMTP.Mode = "plaintext" },
		"SMTP connection":                   func(m *Manifest) { m.Proxy[1].Action.SMTP.Connection.Database = "app" },
		"the rule's access row to have a send level": func(m *Manifest) {
			m.Access[1].Levels = m.Access[1].Levels[:4]
			m.Config["smtp_host"] = Field{Type: "string", Label: "SMTP server", Required: true}
		},
		"a native rule must name its access row":                 func(m *Manifest) { m.Proxy[1].Access = "" },
		`access row "calendar" must exist and have a read level`: func(m *Manifest) { m.Proxy[1].Access = "calendar" },
		`access row "events" must exist and have a read level`: func(m *Manifest) {
			m.Proxy[1].Access = "events"
			m.Proxy[1].Action.SMTP = nil
			delete(m.Config, "smtp_host")
			m.Access[0].Levels = []Option{{Value: "none", Label: "None"}, {Value: "write", Label: "Write"}}
			m.Access[0].Default = "none"
			m.Proxy[0].If = `{{ allows access.events "write" }}`
		},
		"access is only for native rules": func(m *Manifest) { m.Proxy[0].Access = "events" },
		"native rules must share one access row": func(m *Manifest) {
			second := *m.Proxy[1].Action.Connection
			m.Proxy = append(m.Proxy, Proxy{Access: "events", Match: ProxyMatch{Protocol: "imap"}, Action: ProxyAction{Connection: &second}})
		},
	} {
		m := mixedMailManifest(t)
		change(m)
		raw, err := json.Marshal(m)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := Parse(raw); err == nil || !strings.Contains(err.Error(), want) {
			t.Fatalf("want %q, got %v", want, err)
		}
	}
}

func TestMixedConnectionsAllowOneNativeProtocol(t *testing.T) {
	m := mixedMailManifest(t)
	m.Proxy[1].Action.SMTP = nil
	second := m.Proxy[1]
	second.Match.Protocol = "postgres"
	second.Action.Connection = &DatabaseConnection{Host: "db.example.com", Database: "app", User: "app", Password: "{{config.password}}"}
	m.Proxy = append(m.Proxy, second)
	raw, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	if m, err = Parse(raw); err != nil {
		t.Fatal(err)
	}
	if _, err := m.Resolve(Inputs{Access: map[string]string{"events": "read", "mail": "read"}, Config: map[string]any{"password": "secret"}}); err == nil || !strings.Contains(err.Error(), "at most one native protocol") {
		t.Fatalf("IMAP and Postgres resolved together: %v", err)
	}
}
