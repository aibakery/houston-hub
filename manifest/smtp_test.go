package manifest

import (
	"encoding/json"
	"strings"
	"testing"
)

func smtpManifest(t *testing.T) *Manifest {
	t.Helper()
	m, err := Parse([]byte(`{
		"schema_version":2,"name":"Mail","files":["main.luau"],
		"access":[
			{"name":"data","label":"Mailbox","levels":[{"value":"read","label":"Read"},{"value":"draft","label":"Draft"},{"value":"write","label":"Write"}],"default":"read"},
			{"name":"sending","label":"Sending","levels":[{"value":"none","label":"None"},{"value":"send","label":"Send"}],"default":"none"}],
		"config":{"password":{"type":"secret","label":"Password","required":true},
			"smtp_host":{"type":"string","label":"SMTP server","required":true,"if":"{{ allows access.sending \"send\" }}"}},
		"proxy":[{"match":{"protocol":"imap"},"action":{
			"connection":{"host":"imap.example.com","user":"ada@example.com","password":"{{config.password}}"},
			"smtp":{"mode":"starttls","connection":{"host":"{{config.smtp_host}}","user":"ada@example.com","password":"{{config.password}}"}}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func TestSMTPSubmissionResolvesOnlyWithSendingPermission(t *testing.T) {
	m := smtpManifest(t)
	for _, sending := range []string{"none", "send"} {
		for _, mailbox := range []string{"read", "draft", "write"} {
			config := map[string]any{"password": "private-secret"}
			if sending == "send" {
				config["smtp_host"] = "smtp.example.com"
			}
			resolved, err := m.Resolve(Inputs{Access: map[string]string{"data": mailbox, "sending": sending}, Config: config})
			if err != nil {
				t.Fatal(err)
			}
			target, err := m.Proxy[0].ResolveDatabase(resolved.Context)
			if err != nil {
				t.Fatal(err)
			}
			if (target.SMTP != nil) != (sending == "send") {
				t.Fatalf("%s/%s SMTP target=%#v", mailbox, sending, target.SMTP)
			}
			if m.NativeWrites(resolved.Access) != (mailbox != "read") {
				t.Fatalf("%s/%s changed mailbox write access", mailbox, sending)
			}
			if sending == "send" && (target.SMTP.Mode != "starttls" || target.SMTP.Connection.Host != "smtp.example.com" || target.SMTP.Connection.Port != 587 || target.SMTP.Connection.Password != "private-secret" || target.SMTP.Connection.TLSMode != "verify-full") {
				t.Fatalf("resolved SMTP: %#v", target.SMTP)
			}
			public, err := json.Marshal(resolved.PublicConfig)
			if err != nil || strings.Contains(string(public), "private-secret") {
				t.Fatalf("credentials exposed: %s; %v", public, err)
			}
		}
	}
	if _, err := m.Resolve(Inputs{Access: map[string]string{"data": "read", "sending": "send"}, Config: map[string]any{"password": "private-secret"}}); err == nil {
		t.Fatal("sending accepted without SMTP host")
	}
}

func TestSMTPCombinedMailboxAndSendingAccess(t *testing.T) {
	m := smtpManifest(t)
	m.Access = []AccessRow{{Name: "sending", Label: "Access", Default: "read", Levels: []Option{
		{Value: "read", Label: "Read"}, {Value: "draft", Label: "Draft"}, {Value: "organize", Label: "Organize"}, {Value: "send", Label: "Send"},
	}}}
	raw, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	m, err = Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	for _, level := range []string{"read", "draft", "organize", "send"} {
		config := map[string]any{"password": "private-secret"}
		if level == "send" {
			config["smtp_host"] = "smtp.example.com"
		}
		resolved, err := m.Resolve(Inputs{Access: map[string]string{"sending": level}, Config: config})
		if err != nil {
			t.Fatal(err)
		}
		target, err := m.Proxy[0].ResolveDatabase(resolved.Context)
		if err != nil {
			t.Fatal(err)
		}
		if (target.SMTP != nil) != (level == "send") || m.NativeWrites(resolved.Access) != (level != "read") {
			t.Fatalf("%s: SMTP=%v writes=%v", level, target.SMTP, m.NativeWrites(resolved.Access))
		}
	}
}

func TestSMTPSubmissionPolicyValidation(t *testing.T) {
	for _, change := range []func(*Manifest){
		func(m *Manifest) {
			m.Proxy[0].Match.Protocol = "postgres"
			m.Proxy[0].Action.Connection.Database = "app"
		},
		func(m *Manifest) { m.Proxy[0].Action.SMTP.Mode = "plaintext" },
		func(m *Manifest) { m.Proxy[0].Action.SMTP.Connection.Database = "app" },
		func(m *Manifest) { m.Access = m.Access[:1] },
		func(m *Manifest) { m.Access[1].Levels = append(m.Access[1].Levels, Option{Value: "all", Label: "All"}) },
	} {
		m := smtpManifest(t)
		change(m)
		raw, err := json.Marshal(m)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := Parse(raw); err == nil {
			t.Fatalf("invalid submission policy accepted: %s", raw)
		}
	}
}
