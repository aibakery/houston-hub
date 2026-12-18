package manifest

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"
)

func sftpManifest(t *testing.T) *Manifest {
	t.Helper()
	m, err := Parse([]byte(`{
		"schema_version":2,"name":"Storage","files":["main.luau"],
		"access":[{"name":"data","label":"Files","levels":[{"value":"read","label":"Read"},{"value":"write","label":"Write"}],"default":"read"}],
		"config":{
			"host":{"type":"string","label":"Host","required":true},
			"root":{"type":"string","label":"Root","default":"/"},
			"user":{"type":"string","label":"User","default":"reader"},
			"port":{"type":"integer","label":"Port","minimum":1,"maximum":65535},
			"host_key":{"type":"string","label":"Host key","required":true},
			"use_key":{"type":"boolean","label":"Use private key","default":false},
			"password":{"type":"secret","label":"Password","required":true,"if":"{{ is config.use_key false }}"},
			"private_key":{"type":"secret","label":"Private key","required":true,"if":"{{ is config.use_key true }}"},
			"key_passphrase":{"type":"secret","label":"Key passphrase","if":"{{ is config.use_key true }}"}
		},
		"proxy":[{"match":{"protocol":"sftp"},"action":{"sftp":{
			"host":"{{config.host}}","root":"{{config.root}}","user":"{{config.user}}","port":"{{config.port}}",
			"password":"{{config.password}}","private_key":"{{config.private_key}}","key_passphrase":"{{config.key_passphrase}}","host_key":"{{config.host_key}}"
		}}}]
	}`))
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func TestSFTPResolvesNativeCredentialsAndAccess(t *testing.T) {
	m := sftpManifest(t)
	for _, useKey := range []bool{false, true} {
		for _, access := range []string{"read", "write"} {
			config := map[string]any{
				"host": "files.example.com", "host_key": "SHA256:" + strings.Repeat("A", 43),
				"use_key": useKey, "password": "private-password", "private_key": "private-key", "key_passphrase": "private-passphrase",
			}
			if useKey {
				config["port"], config["root"], config["user"] = 2222, "/reports", "writer"
			}
			resolved, err := m.Resolve(Inputs{Access: map[string]string{"data": access}, Config: config})
			if err != nil {
				t.Fatal(err)
			}
			target, err := resolved.Proxy[0].ResolveSFTP(resolved.Context)
			if err != nil {
				t.Fatal(err)
			}
			want := ResolvedSFTP{Host: "files.example.com", Root: "/", User: "reader", Password: "private-password", HostKey: config["host_key"].(string), Port: 22}
			if useKey {
				want.Root, want.User, want.Port = "/reports", "writer", 2222
				want.Password, want.PrivateKey, want.KeyPassphrase = "", "private-key", "private-passphrase"
			}
			if target != want {
				t.Fatal("resolved target lost native settings or retained inactive credentials")
			}
			if m.NativeWrites(resolved.Proxy[0], resolved.Access) != (access == "write") {
				t.Fatalf("incorrect native write authority for %s", access)
			}
			for _, name := range []string{"password", "private_key", "key_passphrase"} {
				if _, exposed := resolved.PublicConfig[name]; exposed {
					t.Fatalf("credential %s exposed to connector code", name)
				}
			}
		}
	}
}

func TestSFTPRejectsInvalidResolvedSettings(t *testing.T) {
	m := sftpManifest(t)
	p := m.Proxy[0]
	valid := func() Context {
		return Context{Config: map[string]any{
			"host": "files.example.com", "root": "/", "user": "reader",
			"host_key": "SHA256:" + strings.Repeat("A", 43), "password": "private-password",
		}}
	}
	for _, setting := range []struct {
		name  string
		value any
	}{
		{"host", "https://files.example.com"}, {"host", ""},
		{"root", "relative"}, {"root", "/root/../outside"}, {"root", "/root/"}, {"root", "/root\\child"}, {"root", "/root\x00"},
		{"user", ""}, {"user", "reader\nother"},
		{"port", 0}, {"port", 65536}, {"port", "22"},
		{"password", ""}, {"private_key", "another-credential"}, {"key_passphrase", "no-key"},
	} {
		c := valid()
		c.Config[setting.name] = setting.value
		if _, err := p.ResolveSFTP(c); err == nil {
			t.Errorf("accepted invalid %s", setting.name)
		}
	}
	for _, required := range []string{"host", "root", "user", "password"} {
		c := valid()
		delete(c.Config, required)
		if _, err := p.ResolveSFTP(c); err == nil {
			t.Errorf("resolved missing %s", required)
		}
	}
	for _, setting := range []string{"port", "host_key", "password", "private_key", "key_passphrase"} {
		c := valid()
		blocked := errors.New("invalid active prerequisite")
		c.Errors = map[string]error{"config." + setting: blocked}
		if _, err := p.ResolveSFTP(c); !errors.Is(err, blocked) {
			t.Errorf("%s prerequisite was ignored: %v", setting, err)
		}
	}
	// SSH key encoding belongs to the native adapter; manifest resolution must
	// preserve both supported pin forms rather than interpreting either as TLS.
	c := valid()
	c.Config["host_key"] = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA pinned-server"
	if target, err := p.ResolveSFTP(c); err != nil || target.HostKey != c.Config["host_key"] {
		t.Fatalf("public-key pin was not preserved: %v", err)
	}
}

func TestSFTPManifestTransportAndSecretBoundaries(t *testing.T) {
	for name, change := range map[string]func(*Manifest){
		"missing target": func(m *Manifest) { m.Proxy[0].Action.SFTP = nil },
		"wrong protocol": func(m *Manifest) { m.Proxy[0].Match.Protocol = "http" },
		"HTTP filter":    func(m *Manifest) { m.Proxy[0].Match.Host = []string{"files.example.com"} },
		"HTTP action":    func(m *Manifest) { m.Proxy[0].Action.Query = map[string]string{"token": "x"} },
		"database target": func(m *Manifest) {
			m.Proxy[0].Action.Connection = &DatabaseConnection{Host: "files.example.com", User: "reader", Password: "{{config.password}}"}
		},
		"SMTP target":          func(m *Manifest) { m.Proxy[0].Action.SMTP = &SMTPSubmission{Mode: "tls"} },
		"missing root":         func(m *Manifest) { m.Proxy[0].Action.SFTP.Root = "" },
		"relative root":        func(m *Manifest) { m.Proxy[0].Action.SFTP.Root = "reports" },
		"invalid literal host": func(m *Manifest) { m.Proxy[0].Action.SFTP.Host = "files.example.com:22" },
		"invalid literal port": func(m *Manifest) { m.Proxy[0].Action.SFTP.Port = 65536 },
		"literal credential": func(m *Manifest) {
			m.Proxy[0].Action.SFTP.PrivateKey = "private-key"
			delete(m.Config, "private_key")
		},
		"public credential": func(m *Manifest) {
			m.Proxy[0].Action.SFTP.Password = "{{config.user}}"
			delete(m.Config, "password")
		},
		"secret destination":     func(m *Manifest) { m.Proxy[0].Action.SFTP.Root = "{{config.password}}" },
		"secret server identity": func(m *Manifest) { m.Proxy[0].Action.SFTP.HostKey = "{{config.private_key}}" },
	} {
		t.Run(name, func(t *testing.T) {
			m := sftpManifest(t)
			change(m)
			raw, err := json.Marshal(m)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := Parse(raw); err == nil {
				t.Fatal("accepted invalid SFTP transport declaration")
			}
		})
	}
}

func TestSFTPOptionalPinUsesConnectionTrust(t *testing.T) {
	m := sftpManifest(t)
	field := m.Config["host_key"]
	field.Required = false
	m.Config["host_key"] = field
	for _, useKey := range []bool{false, true} {
		for _, pin := range []any{nil, "", " \t\n ", " SHA256:" + strings.Repeat("A", 43) + " "} {
			config := map[string]any{"host": "files.example.com", "use_key": useKey, "password": "secret", "private_key": "fixture-key"}
			if pin != nil {
				config["host_key"] = pin
			}
			r, err := m.Resolve(Inputs{Config: config, Access: map[string]string{"data": "read"}})
			if err != nil {
				t.Fatal(err)
			}
			target, err := r.Proxy[0].ResolveSFTP(r.Context)
			if err != nil {
				t.Fatal(err)
			}
			want := ""
			if pin != nil {
				want = strings.TrimSpace(pin.(string))
			}
			if target.HostKey != want {
				t.Fatalf("pin normalization: %q", target.HostKey)
			}
		}
	}
}

func TestSFTPPublisherCredentialsRequirePinnedRecipient(t *testing.T) {
	m := sftpManifest(t)
	m.Publisher = map[string]Field{"password": {Type: "secret", Label: "Password", Required: true}}
	m.Proxy[0].Action.SFTP.Password = "{{publisher.password}}"
	delete(m.Config, "password")
	for _, recipient := range []string{"host", "port", "host_key"} {
		target := *m.Proxy[0].Action.SFTP
		target.Host, target.Port, target.HostKey = "files.example.com", 22, "SHA256:"+strings.Repeat("A", 43)
		switch recipient {
		case "host":
			target.Host = "{{config.host}}"
		case "port":
			target.Port = "{{config.port}}"
		case "host_key":
			target.HostKey = "{{config.host_key}}"
		}
		m.Proxy[0].Action.SFTP = &target
		if err := m.Validate(); err == nil {
			t.Errorf("publisher credentials accepted with connection-controlled %s", recipient)
		}
	}
	m.Proxy[0].Action.SFTP.Host = "files.example.com"
	m.Proxy[0].Action.SFTP.Port = 22
	m.Proxy[0].Action.SFTP.HostKey = "SHA256:" + strings.Repeat("A", 43)
	if err := m.Validate(); err != nil {
		t.Fatalf("publisher-pinned recipient: %v", err)
	}
	m.Proxy[0].Action.SFTP.HostKey = ""
	if err := m.Validate(); err == nil {
		t.Fatal("publisher credentials accepted without an explicit server pin")
	}
	m.Publisher["pin"] = Field{Type: "string", Label: "Server pin"}
	m.Proxy[0].Action.SFTP.HostKey = "{{publisher.pin}}"
	if err := m.Validate(); err != nil {
		t.Fatal(err)
	}
	context := Context{Publisher: map[string]any{"password": "secret"}, Config: map[string]any{"root": "/", "user": "reader"}}
	for _, pin := range []string{"", "  "} {
		context.Publisher["pin"] = pin
		if _, err := m.Proxy[0].ResolveSFTP(context); err == nil {
			t.Fatal("empty dynamic publisher pin accepted")
		}
	}
	context.Publisher["pin"] = "SHA256:" + strings.Repeat("A", 43)
	if _, err := m.Proxy[0].ResolveSFTP(context); err != nil {
		t.Fatalf("publisher pin failed: %v", err)
	}
}
