package manifest

import (
	"encoding/json"
	"errors"
	"testing"
)

func storageManifest(t *testing.T, protocol string) *Manifest {
	t.Helper()
	m := &Manifest{SchemaVersion: SchemaVersion, Name: "Storage", Files: []string{"main.luau"}, Config: map[string]Field{
		"host":     {Type: "string", Label: "Host", Required: true},
		"root":     {Type: "string", Label: "Root", Default: "/"},
		"user":     {Type: "string", Label: "User", Default: "reader"},
		"password": {Type: "secret", Label: "Password", Required: true},
		"port":     {Type: "integer", Label: "Port"},
	}}
	p := Proxy{Match: ProxyMatch{Protocol: protocol}}
	if protocol == "ftp" {
		m.Config["mode"] = Field{Type: "string", Label: "Mode", Default: "starttls"}
		m.Config["ca"] = Field{Type: "string", Label: "CA", Multiline: true, Format: "pem"}
		p.Action.FTP = &FTPConnection{Host: "{{config.host}}", Port: "{{config.port}}", Root: "{{config.root}}", User: "{{config.user}}", Password: "{{config.password}}", Mode: "{{config.mode}}", CA: "{{config.ca}}"}
	} else {
		m.Config["share"] = Field{Type: "string", Label: "Share", Required: true}
		m.Config["domain"] = Field{Type: "string", Label: "Domain"}
		p.Action.SMB = &SMBConnection{Host: "{{config.host}}", Port: "{{config.port}}", Root: "{{config.root}}", User: "{{config.user}}", Password: "{{config.password}}", Share: "{{config.share}}", Domain: "{{config.domain}}"}
	}
	m.Proxy = ProxyRules{p}
	raw, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	m, err = Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func TestStorageTransportResolvesPrivateCredentialsAndDefaults(t *testing.T) {
	for _, protocol := range []string{"ftp", "smb"} {
		t.Run(protocol, func(t *testing.T) {
			m := storageManifest(t, protocol)
			config := map[string]any{"host": "files.example.com", "password": "private-value"}
			port := 21
			if protocol == "smb" {
				config["share"], config["domain"], port = "files", "WORKGROUP", 445
			}
			resolved, err := m.Resolve(Inputs{Config: config})
			if err != nil {
				t.Fatal(err)
			}
			target, err := resolved.Proxy[0].ResolveStorage(resolved.Context)
			if err != nil {
				t.Fatal(err)
			}
			if target.Protocol != protocol || target.Host != "files.example.com" || target.Root != "/" || target.User != "reader" || target.Password != "private-value" || target.Port != port {
				t.Fatalf("incorrect native target: %#v", target)
			}
			if _, exposed := resolved.PublicConfig["password"]; exposed {
				t.Fatal("secret exposed to connector")
			}
			if protocol == "smb" && (target.Share != "files" || target.Domain != "WORKGROUP") {
				t.Fatal("share/domain lost")
			}
			if protocol == "ftp" {
				config["mode"] = "tls"
				resolved, err = m.Resolve(Inputs{Config: config})
				if err != nil {
					t.Fatal(err)
				}
				target, err = resolved.Proxy[0].ResolveStorage(resolved.Context)
				if err != nil || target.Mode != "tls" || target.Port != 990 {
					t.Fatalf("implicit TLS defaults: %#v %v", target, err)
				}
			}
		})
	}
}

func TestStorageRejectsInvalidResolvedDestinationsAndPrerequisites(t *testing.T) {
	for _, protocol := range []string{"ftp", "smb"} {
		m := storageManifest(t, protocol)
		invalid := map[string][]any{
			"host": {"https://files.example.com", "files.example.com:445", ""},
			"root": {"relative", "/files/../outside", "/files/", "/files\\child"},
			"user": {"", "reader\nother"}, "password": {""}, "port": {0, 65536},
		}
		if protocol == "ftp" {
			invalid["mode"], invalid["ca"] = []any{"plain", "require"}, []any{"not a certificate"}
		} else {
			invalid["share"], invalid["domain"] = []any{"", "../other", `\\other\files`, "files:stream", "files.", "IPC$", "ipc$"}, []any{"domain\nother"}
		}
		for key, values := range invalid {
			for _, value := range values {
				config := map[string]any{"host": "files.example.com", "root": "/", "user": "reader", "password": "private", "share": "files"}
				config[key] = value
				if _, err := m.Proxy[0].ResolveStorage(Context{Config: config}); err == nil {
					t.Errorf("%s accepted invalid %s=%v", protocol, key, value)
				}
			}
		}
		for _, key := range []string{"port", "password", "host", "mode", "ca", "domain"} {
			if protocol == "smb" && (key == "mode" || key == "ca") || protocol == "ftp" && key == "domain" {
				continue
			}
			blocked := errors.New("invalid prerequisite")
			c := Context{Config: map[string]any{"host": "files.example.com", "root": "/", "user": "reader", "password": "private", "share": "files"}, Errors: map[string]error{"config." + key: blocked}}
			if _, err := m.Proxy[0].ResolveStorage(c); !errors.Is(err, blocked) {
				t.Errorf("%s ignored %s prerequisite: %v", protocol, key, err)
			}
		}
	}
}

func TestStorageManifestRejectsMixedTransportsAndSecretDestinations(t *testing.T) {
	for _, protocol := range []string{"ftp", "smb"} {
		for _, change := range []func(*Manifest){
			func(m *Manifest) { m.Proxy[0].Match.Protocol = "http" },
			func(m *Manifest) { m.Proxy[0].Action.SFTP = &SFTPConnection{} },
			func(m *Manifest) { m.Proxy[0].Action.Connection = &DatabaseConnection{} },
			func(m *Manifest) { m.Proxy[0].Action.Headers.Set = map[string]HeaderValue{"x-secret": {Value: "x"}} },
			func(m *Manifest) {
				if protocol == "ftp" {
					m.Proxy[0].Action.FTP.Host = "{{config.password}}"
				} else {
					m.Proxy[0].Action.SMB.Share = "{{config.password}}"
				}
			},
			func(m *Manifest) {
				if protocol == "ftp" {
					m.Proxy[0].Action.FTP.Password = "{{config.user}}"
				} else {
					m.Proxy[0].Action.SMB.Password = "{{config.user}}"
				}
			},
		} {
			m := storageManifest(t, protocol)
			change(m)
			if err := m.Validate(); err == nil {
				t.Errorf("%s accepted unsafe declaration", protocol)
			}
		}
	}
}

func TestStoragePublisherCredentialsPinRecipient(t *testing.T) {
	for _, protocol := range []string{"ftp", "smb"} {
		m := storageManifest(t, protocol)
		m.Publisher = map[string]Field{"password": {Type: "secret", Label: "Password", Required: true}}
		delete(m.Config, "password")
		if protocol == "ftp" {
			m.Proxy[0].Action.FTP.Password = "{{publisher.password}}"
			m.Proxy[0].Action.FTP.Mode, m.Proxy[0].Action.FTP.CA = "starttls", ""
		} else {
			m.Proxy[0].Action.SMB.Password = "{{publisher.password}}"
			m.Proxy[0].Action.SMB.Share, m.Proxy[0].Action.SMB.Domain = "files", "WORKGROUP"
		}
		if err := m.Validate(); err == nil {
			t.Fatalf("%s allows publisher credential at user-controlled destination", protocol)
		}
		if protocol == "ftp" {
			m.Proxy[0].Action.FTP.Host, m.Proxy[0].Action.FTP.Port = "files.example.com", 21
		} else {
			m.Proxy[0].Action.SMB.Host, m.Proxy[0].Action.SMB.Port = "files.example.com", 445
		}
		if err := m.Validate(); err != nil {
			t.Fatalf("%s publisher-pinned recipient: %v", protocol, err)
		}
	}
}

func TestStorageSMBRejectsAmbiguousRootsBeforeConnecting(t *testing.T) {
	for _, root := range []string{"/NUL", "/folder/COM1.log", "/folder/LPT¹", "/file:stream", "/folder.", "/folder ", "/wild*", "/question?"} {
		t.Run(root, func(t *testing.T) {
			m := storageManifest(t, "smb")
			config := map[string]any{"host": "files.example.com", "root": root, "user": "reader", "password": "private", "share": "files"}
			if _, err := m.Proxy[0].ResolveStorage(Context{Config: config}); err == nil {
				t.Fatal("configured ambiguous root accepted")
			}
			m.Proxy[0].Action.SMB.Root = root
			if err := m.Validate(); err == nil {
				t.Fatal("literal ambiguous root accepted")
			}
		})
	}
	for _, root := range []string{"/", "/folder/reports", "/日本語/backup$"} {
		m := storageManifest(t, "smb")
		config := map[string]any{"host": "files.example.com", "root": root, "user": "reader", "password": "private", "share": "files"}
		target, err := m.Proxy[0].ResolveStorage(Context{Config: config})
		if err != nil || target.Root != root {
			t.Fatalf("valid root rejected or changed: %#v %v", target, err)
		}
	}
}
