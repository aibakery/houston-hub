package manifest

import (
	"encoding/json"
	"errors"
	"testing"
)

func nfsManifest(t *testing.T) *Manifest {
	t.Helper()
	m, err := Parse([]byte(`{"schema_version":2,"name":"Remote files","files":["main.luau"],"config":{
	"host":{"type":"string","label":"Host","required":true},"root":{"type":"string","label":"Root","default":"/"},
	"uid":{"type":"integer","label":"User ID","default":65534},"gid":{"type":"integer","label":"Group ID","default":65534},
	"certificate":{"type":"secret","label":"Certificate","required":true},"key":{"type":"secret","label":"Key","required":true}
	},"proxy":[{"match":{"protocol":"nfs"},"action":{"nfs":{"host":"{{config.host}}","root":"{{config.root}}","uid":"{{config.uid}}","gid":"{{config.gid}}","certificate":"{{config.certificate}}","private_key":"{{config.key}}"}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func TestNFSPrivateCredentialResolutionAndIdentityBounds(t *testing.T) {
	m := nfsManifest(t)
	config := map[string]any{"host": "files.example.com", "certificate": "private-certificate", "key": "private-key", "uid": 1001, "gid": 1002}
	resolved, err := m.Resolve(Inputs{Config: config})
	if err != nil {
		t.Fatal(err)
	}
	target, err := resolved.Proxy[0].ResolveNFS(resolved.Context)
	if err != nil || target.Host != "files.example.com" || target.Root != "/" || target.Port != 2049 || target.UID != 1001 || target.GID != 1002 || target.Certificate != "private-certificate" || target.PrivateKey != "private-key" {
		t.Fatalf("target=%#v error=%v", target, err)
	}
	if resolved.PublicConfig["certificate"] != nil || resolved.PublicConfig["key"] != nil {
		t.Fatal("NFS credentials exposed to connector")
	}
	for key, values := range map[string][]any{"host": {"files.example.com:2049", "https://files.example.com"}, "root": {"../files", "/a/../b"}, "uid": {-1, 2147483648, 1.5}, "gid": {-1, 2147483648}} {
		for _, value := range values {
			c := resolved.Context
			c.Config = map[string]any{}
			for k, v := range resolved.Context.Config {
				c.Config[k] = v
			}
			c.Config[key] = value
			if _, err := resolved.Proxy[0].ResolveNFS(c); err == nil {
				t.Fatalf("accepted %s=%v", key, value)
			}
		}
	}
	c := resolved.Context
	blocked := errors.New("configuration prerequisite failed")
	c.Errors = map[string]error{"config.uid": blocked}
	if _, err := resolved.Proxy[0].ResolveNFS(c); !errors.Is(err, blocked) {
		t.Fatalf("lost prerequisite: %v", err)
	}
}

func TestNFSDeclarationSecretSinksAndMixedTransports(t *testing.T) {
	for name, mutate := range map[string]func(*Manifest){
		"secret destination":  func(m *Manifest) { m.Proxy[0].Action.NFS.Host = "{{config.key}}" },
		"public key":          func(m *Manifest) { m.Proxy[0].Action.NFS.PrivateKey = "{{config.host}}" },
		"literal key":         func(m *Manifest) { m.Proxy[0].Action.NFS.PrivateKey = "PRIVATE KEY" },
		"missing certificate": func(m *Manifest) { m.Proxy[0].Action.NFS.Certificate = "" },
		"mixed transport":     func(m *Manifest) { m.Proxy[0].Action.SMB = &SMBConnection{} },
		"invalid ID":          func(m *Manifest) { m.Proxy[0].Action.NFS.UID = -1 },
		"secret ID":           func(m *Manifest) { m.Proxy[0].Action.NFS.UID = "{{config.key}}" },
	} {
		t.Run(name, func(t *testing.T) {
			m := nfsManifest(t)
			mutate(m)
			raw, _ := json.Marshal(m)
			if _, err := Parse(raw); err == nil {
				t.Fatal("accepted unsafe NFS declaration")
			}
		})
	}
	m := nfsManifest(t)
	m.Publisher = map[string]Field{"key": {Type: "secret", Label: "Key", Required: true}}
	delete(m.Config, "key")
	m.Proxy[0].Action.NFS.PrivateKey = "{{publisher.key}}"
	raw, _ := json.Marshal(m)
	if _, err := Parse(raw); err == nil {
		t.Fatal("publisher credential accepted with user-selected recipient")
	}
	m.Proxy[0].Action.NFS.Host = "files.example.com"
	raw, _ = json.Marshal(m)
	if _, err := Parse(raw); err != nil {
		t.Fatal(err)
	}
}
