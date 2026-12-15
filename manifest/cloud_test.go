package manifest

import (
	"encoding/json"
	"testing"
)

func cloudManifest(t *testing.T) *Manifest {
	t.Helper()
	m, e := Parse([]byte(`{"schema_version":2,"name":"Cloud volume","config":{"token":{"type":"secret","label":"Token","required":true},"root":{"type":"string","label":"Root","default":"/"},"mode":{"type":"string","label":"Access","default":"read"}},"volumes":{".":{"native":"storage","root":"."}},"proxy":[{"match":{"protocol":"cloud"},"storage_access":{"mode":"{{config.mode}}"},"action":{"cloud":{"provider":"dropbox","root":"{{config.root}}","token":"{{config.token}}"}}}]}`))
	if e != nil {
		t.Fatal(e)
	}
	return m
}
func TestCloudVolumeResolutionKeepsCredentialPrivateAndEnforcesRoot(t *testing.T) {
	m := cloudManifest(t)
	for _, mode := range []string{"read", "write"} {
		r, e := m.Resolve(Inputs{Config: map[string]any{"token": "private-credential", "root": "/Projects", "mode": mode}})
		if e != nil {
			t.Fatal(e)
		}
		target, e := StorageProxy(r).ResolveCloud(r.Context)
		if e != nil || target.Token != "private-credential" || target.Root != "/Projects" {
			t.Fatalf("incorrect target: %v", e)
		}
		if _, ok := r.PublicConfig["token"]; ok {
			t.Fatal("credential exposed to discovery")
		}
		if m.AvailableVolumes(r)["."].Writable != (mode == "write") {
			t.Fatal("wrong native write permission")
		}
	}
	for _, root := range []string{"relative", "/../outside", "/a/../b", "/a\\b", "/a\nsecret"} {
		if _, e := m.Resolve(Inputs{Config: map[string]any{"token": "private-credential", "root": root}}); e == nil {
			t.Fatalf("unsafe root accepted %q", root)
		}
	}
}
func TestCloudManifestRejectsPublicTokensAndDynamicProviders(t *testing.T) {
	for _, mutate := range []func(*Manifest){func(m *Manifest) { m.Proxy[0].Action.Cloud.Token = "literal-credential" }, func(m *Manifest) { m.Proxy[0].Action.Cloud.Token = "{{config.root}}" }, func(m *Manifest) { m.Proxy[0].Action.Cloud.Root = "{{config.token}}" }, func(m *Manifest) { m.Proxy[0].Action.Cloud.Provider = "{{config.root}}" }, func(m *Manifest) { m.Proxy[0].Action.Cloud.Token = "prefix{{config.token}}" }, func(m *Manifest) { m.Proxy[0].Action.Cloud.Drive = "{{config.token}}" }} {
		m := cloudManifest(t)
		mutate(m)
		b, e := json.Marshal(m)
		if e != nil {
			t.Fatal(e)
		}
		if _, e = Parse(b); e == nil {
			t.Fatal("unsafe cloud binding accepted")
		}
	}
	m := cloudManifest(t)
	m.Proxy[0].Action.Cloud.Token = "{{ config.token }}"
	b, _ := json.Marshal(m)
	if _, e := Parse(b); e != nil {
		t.Fatalf("valid exact secret expression rejected: %v", e)
	}
}
