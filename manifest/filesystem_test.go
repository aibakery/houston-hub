package manifest

import (
	"encoding/json"
	"net/http"
	"testing"
)

func filesystemManifest(t *testing.T) *Manifest {
	t.Helper()
	m, err := Parse([]byte(`{"schema_version":2,"name":"Private filesystem","config":{"token":{"type":"secret","label":"Token","required":true},"root":{"type":"string","label":"Root","default":"/"},"mode":{"type":"string","label":"Access","default":"read"}},"volumes":{".":{"native":"storage","root":"."}},"proxy":[{"match":{"protocol":"filesystem"},"storage_access":{"mode":"{{config.mode}}"},"action":{"filesystem":{"module":"filesystem.luau","root":"{{config.root}}"}}},{"scope":"filesystem","match":{"protocol":"http","host":["files.example.com"],"path":["/files/*"]},"action":{"headers":{"set":{"Authorization":"Bearer {{config.token}}"}}}},{"match":{"protocol":"http","host":["files.example.com"],"path":["/profile"]},"action":{}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func TestFilesystemResolutionAndPrivateTransportScope(t *testing.T) {
	m := filesystemManifest(t)
	for _, mode := range []string{"read", "write"} {
		r, err := m.Resolve(Inputs{Config: map[string]any{"token": "private-credential", "root": "/Projects", "mode": mode}})
		if err != nil {
			t.Fatal(err)
		}
		target, err := StorageProxy(r).ResolveFilesystem(r.Context)
		if err != nil || target.Module != "filesystem.luau" || target.Root != "/Projects" {
			t.Fatalf("target=%#v err=%v", target, err)
		}
		if _, exposed := r.PublicConfig["token"]; exposed {
			t.Fatal("credential exposed")
		}
		if m.AvailableVolumes(r)["."].Writable != (mode == "write") {
			t.Fatal("wrong write capability")
		}
		for _, rules := range []ProxyRules{r.Proxy, r.Proxy.ForScope("connector")} {
			if _, err := rules.HTTPRecipe("GET", "https://files.example.com/files/secret", nil); err == nil {
				t.Fatal("public operation acquired filesystem authority")
			}
			if _, err := rules.HTTPRecipe("GET", "https://files.example.com/profile", nil); err != nil {
				t.Fatal(err)
			}
		}
		private := r.Proxy.ForScope("filesystem")
		recipe, err := private.HTTPRecipe("GET", "https://files.example.com/files/report", nil)
		if err != nil {
			t.Fatal(err)
		}
		prepared, err := recipe.Prepare(r.Context, nil)
		if err != nil || prepared.Get("Authorization") != "Bearer private-credential" {
			t.Fatalf("private injection: %v", err)
		}
		if _, err := private.HTTPRecipe("GET", "https://files.example.com/profile", nil); err == nil {
			t.Fatal("filesystem acquired unrelated transport scope")
		}
		injected, err := recipe.Prepare(r.Context, http.Header{"Authorization": {"attacker"}})
		if err == nil && injected.Get("Authorization") != "Bearer private-credential" {
			t.Fatal("caller overrode credential")
		}
		if len(r.Proxy.ForScope("unknown")) != 0 {
			t.Fatal("unknown scope acquired authority")
		}
	}
	for _, root := range []string{"relative", "/../outside", "/a/../b", "/a\\b", "/a\nsecret"} {
		if _, err := m.Resolve(Inputs{Config: map[string]any{"token": "private", "root": root}}); err == nil {
			t.Fatalf("accepted unsafe root %q", root)
		}
	}
}

func TestFilesystemManifestRejectsUnsafeModulesAndScopes(t *testing.T) {
	for _, change := range []func(*Manifest){
		func(m *Manifest) { m.Proxy[0].Action.Filesystem.Module = "../escape.luau" },
		func(m *Manifest) { m.Proxy[0].Action.Filesystem.Module = "{{config.root}}" },
		func(m *Manifest) { m.Proxy[0].Action.Filesystem.Root = "{{config.token}}" },
		func(m *Manifest) { m.Files = []string{"filesystem.luau"} },
		func(m *Manifest) { m.Proxy[0].Scope = "filesystem" },
		func(m *Manifest) { m.Proxy[1].Scope = "unknown" },
		func(m *Manifest) { m.Proxy = m.Proxy[1:]; m.Volumes = nil; m.Files = []string{"connector.luau"} },
	} {
		m := filesystemManifest(t)
		change(m)
		raw, err := json.Marshal(m)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := Parse(raw); err == nil {
			t.Fatal("unsafe filesystem declaration accepted")
		}
	}
}
