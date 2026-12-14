package manifest

import (
	"errors"
	"strings"
	"testing"
)

func TestConditionalNativeSettings(t *testing.T) {
	fields := `,"custom":{"type":"boolean","label":"Custom","default":false},
		"port":{"type":"integer","label":"Port","if":"{{ is config.custom true }}","minimum":1,"maximum":65535},
		"tls_mode":{"type":"string","label":"TLS","if":"{{ is config.custom true }}","default":"verify-full","options":[{"value":"verify-full","label":"Full"},{"value":"verify-ca","label":"CA"},{"value":"require","label":"Require"}]},
		"ca":{"type":"string","label":"CA","format":"pem","multiline":true,"if":"{{ is config.custom true }}"}`
	raw := strings.Replace(string(tlsManifest(`{"mode":"{{config.tls_mode}}","ca":"{{config.ca}}"}`, fields)), `"database":"app"`, `"database":"app","port":"{{config.port}}"`, 1)
	m, err := Parse([]byte(raw))
	if err != nil {
		t.Fatal(err)
	}
	ca := testCertificate(t)
	for _, tc := range []struct {
		name    string
		config  map[string]any
		mode    string
		port    int
		ca      string
		invalid bool
	}{
		{name: "standard ignores hidden settings", config: map[string]any{"port": 99999, "tls_mode": "require", "ca": "invalid"}, mode: "verify-full", port: 5432},
		{name: "custom defaults", config: map[string]any{"custom": true}, mode: "verify-full", port: 5432},
		{name: "custom port and certificate", config: map[string]any{"custom": true, "port": 5433, "tls_mode": "verify-ca", "ca": ca}, mode: "verify-ca", port: 5433, ca: ca},
		{name: "custom encrypted", config: map[string]any{"custom": true, "tls_mode": "require"}, mode: "require", port: 5432},
		{name: "invalid active port", config: map[string]any{"custom": true, "port": 99999}, invalid: true},
		{name: "invalid active mode", config: map[string]any{"custom": true, "tls_mode": "plaintext"}, invalid: true},
		{name: "invalid active CA", config: map[string]any{"custom": true, "ca": "invalid"}, invalid: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			tc.config["host"], tc.config["password"] = "db.example.com", "private"
			r, err := m.Resolve(Inputs{Config: tc.config})
			if tc.invalid {
				if err == nil {
					t.Fatal("invalid active settings accepted")
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			target, err := m.Proxy[0].ResolveDatabase(r.Context)
			if err != nil || target.Port != tc.port || target.TLSMode != tc.mode || target.TLSCA != tc.ca {
				t.Fatalf("target=%#v error=%v", target, err)
			}
		})
	}
}

func TestNativePortDefaultsAndInvalidPrerequisites(t *testing.T) {
	for protocol, port := range map[string]int{"postgres": 5432, "mysql": 3306, "clickhouse": 8443, "redis": 6379, "imap": 993} {
		t.Run(protocol, func(t *testing.T) {
			database := "app"
			if protocol == "redis" {
				database = "0"
			}
			if protocol == "imap" {
				database = ""
			}
			p := Proxy{Match: ProxyMatch{Protocol: protocol}, Action: ProxyAction{Connection: &DatabaseConnection{Host: "mail.example.com", User: "ada", Database: database, Port: "{{config.port}}", TLS: &TLS{Mode: "{{config.mode}}"}}}}
			target, err := p.ResolveDatabase(Context{})
			if err != nil || target.Port != port || target.TLSMode != "verify-full" {
				t.Fatalf("missing settings target=%#v error=%v", target, err)
			}
			target, err = p.ResolveDatabase(Context{Config: map[string]any{"port": 1234, "mode": "require"}})
			if err != nil || target.Port != 1234 || target.TLSMode != "require" {
				t.Fatalf("custom settings target=%#v error=%v", target, err)
			}
			for _, config := range []map[string]any{{"port": 0}, {"port": 65536}, {"port": "invalid"}, {"mode": "plaintext"}} {
				if _, err := p.ResolveDatabase(Context{Config: config}); err == nil {
					t.Fatalf("accepted invalid settings %v", config)
				}
			}
			for _, ref := range []string{"config.port", "config.mode"} {
				blocked := errors.New("invalid setting prerequisite")
				if _, err := p.ResolveDatabase(Context{Errors: map[string]error{ref: blocked}}); !errors.Is(err, blocked) {
					t.Fatalf("%s: prerequisite error replaced by fallback: %v", ref, err)
				}
			}
		})
	}
}

func TestSMTPOptionalSettingsDefaults(t *testing.T) {
	p := mixedMailManifest(t).Proxy[1]
	p.Action.SMTP.Mode = "{{config.security}}"
	p.Action.SMTP.Connection.Port = "{{config.port}}"
	c := Context{Access: map[string]AccessLevel{"mail": {Level: "send", Includes: []string{"read", "draft", "organize", "send"}}}, Config: map[string]any{"password": "private", "smtp_host": "smtp.example.com"}}
	for _, tc := range []struct {
		mode     string
		port     any
		wantMode string
		wantPort int
	}{
		{"", nil, "tls", 465}, {"tls", nil, "tls", 465}, {"starttls", nil, "starttls", 587}, {"starttls", 2525, "starttls", 2525},
	} {
		delete(c.Config, "security")
		delete(c.Config, "port")
		if tc.mode != "" {
			c.Config["security"] = tc.mode
		}
		if tc.port != nil {
			c.Config["port"] = tc.port
		}
		target, err := p.ResolveDatabase(c)
		if err != nil || target.SMTP == nil || target.SMTP.Mode != tc.wantMode || target.SMTP.Connection.Port != tc.wantPort || target.SMTP.Connection.TLSMode != "verify-full" {
			t.Fatalf("%+v target=%#v error=%v", tc, target.SMTP, err)
		}
	}
	for _, config := range []map[string]any{{"security": "plaintext"}, {"port": 0}, {"port": 65536}} {
		c.Config = config
		c.Config["password"], c.Config["smtp_host"] = "private", "smtp.example.com"
		if _, err := p.ResolveDatabase(c); err == nil {
			t.Fatalf("accepted invalid SMTP settings %v", config)
		}
	}
	c.Config = map[string]any{"password": "private", "smtp_host": "smtp.example.com"}
	for _, ref := range []string{"config.security", "config.port"} {
		blocked := errors.New("invalid SMTP prerequisite")
		c.Errors = map[string]error{ref: blocked}
		if _, err := p.ResolveDatabase(c); !errors.Is(err, blocked) {
			t.Fatalf("%s: prerequisite error replaced by fallback: %v", ref, err)
		}
	}
}
