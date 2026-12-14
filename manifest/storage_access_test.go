package manifest

import (
	"encoding/json"
	"fmt"
	"reflect"
	"strings"
	"testing"
)

func storagePolicyManifest(t *testing.T) *Manifest {
	t.Helper()
	var raw map[string]any
	if err := json.Unmarshal(volumeManifest(`{".":{"native":"storage","root":"."},"reports":{"native":"storage","root":"Reports"},"incoming":{"native":"storage","root":"Incoming"},"private":{"native":"storage","root":"Incoming/private"},"blocked":{"native":"storage","root":"Other"}}`), &raw); err != nil {
		t.Fatal(err)
	}
	delete(raw, "access")
	config := raw["config"].(map[string]any)
	config["mode"] = map[string]any{"type": "string", "label": "Access", "required": true, "options": []map[string]string{{"value": "read", "label": "Read"}, {"value": "write", "label": "Write"}, {"value": "custom", "label": "Custom"}}}
	config["paths"] = map[string]any{"type": "string", "label": "Paths", "required": true, "if": `{{ is config.mode "custom" }}`}
	raw["proxy"].([]any)[0].(map[string]any)["storage_access"] = map[string]string{"mode": "{{config.mode}}", "paths": "{{config.paths}}"}
	data, err := json.Marshal(raw)
	if err != nil {
		t.Fatal(err)
	}
	m, err := Parse(data)
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func TestStoragePolicyResolutionAndNarrowedDiscovery(t *testing.T) {
	m := storagePolicyManifest(t)
	paths := `{"/Reports":"read-only","/Incoming":"read-write","/Incoming/private":"read-only","/report.csv":"read-only"}`
	for _, mode := range []string{"read", "write", "custom"} {
		t.Run(mode, func(t *testing.T) {
			resolved, err := m.Resolve(Inputs{Config: map[string]any{"password": "private-fixture", "mode": mode, "paths": paths}})
			if err != nil {
				t.Fatal(err)
			}
			policy, err := resolved.Proxy[0].ResolveStorageAccess(resolved.Context)
			if err != nil {
				t.Fatal(err)
			}
			if policy.Writable != (mode != "read") || m.StorageWrites(resolved) != (mode != "read") {
				t.Fatalf("wrong write capability: %#v", policy)
			}
			if mode == "custom" {
				want := map[string]string{"/Reports": "read-only", "/Incoming": "read-write", "/Incoming/private": "read-only", "/report.csv": "read-only"}
				if !reflect.DeepEqual(policy.PathAccess, want) {
					t.Fatalf("permissions: %#v", policy.PathAccess)
				}
			} else if policy.PathAccess != nil {
				t.Fatal("inactive custom permissions reached native target")
			}
			volumes := m.AvailableVolumes(resolved)
			for name := range m.Volumes {
				want := mode == "write" || mode == "custom" && (name == "." || name == "incoming")
				if volumes[name].Writable != want {
					t.Errorf("%s writable=%v want=%v", name, volumes[name].Writable, want)
				}
			}
			if mode != "custom" {
				if _, ok := resolved.PublicConfig["paths"]; ok {
					t.Fatal("inactive path settings remain public")
				}
			}
		})
	}
	for _, config := range []map[string]any{{"password": "private-fixture"}, {"password": "private-fixture", "mode": "custom"}, {"password": "private-fixture", "mode": "custom", "paths": `{"/x":"read-only","/x":"read-write"}`}} {
		if _, err := m.Resolve(Inputs{Config: config}); err == nil {
			t.Fatal("accepted missing or ambiguous access settings")
		}
		if _, err := m.ResolveDraft(Inputs{Config: config}); err != nil {
			t.Fatalf("incomplete draft failed: %v", err)
		}
	}
}

func TestStoragePolicyNarrowingPreservesInheritedAndDeniedPaths(t *testing.T) {
	policy := ResolvedStorageAccess{Writable: true, PathAccess: map[string]string{"/": "read-only", "/Incoming": "read-write", "/Incoming/private": "read-only", "/Incoming/private/export": "read-write", "/IncomingElse": "read-write"}}
	for _, tc := range []struct {
		root     string
		paths    map[string]string
		writable bool
	}{
		{"Incoming", map[string]string{"/": "read-write", "/private": "read-only", "/private/export": "read-write"}, true},
		{"Incoming/private", map[string]string{"/": "read-only", "/export": "read-write"}, true},
		{"Incoming/private/hidden", map[string]string{"/": "read-only"}, false},
		{"Other", map[string]string{"/": "read-only"}, false},
	} {
		got := policy.ForRoot(tc.root)
		if got.Writable != tc.writable || !reflect.DeepEqual(got.PathAccess, tc.paths) {
			t.Errorf("root %s: %#v", tc.root, got)
		}
	}
	delete(policy.PathAccess, "/")
	denied := policy.ForRoot("Other")
	if denied.PathAccess == nil || len(denied.PathAccess) != 0 || denied.Writable {
		t.Fatalf("denied subtree became unrestricted: %#v", denied)
	}
	if got := policy.ForRoot("incoming"); len(got.PathAccess) != 0 {
		t.Fatal("case folding granted another path")
	}
	if got := (ResolvedStorageAccess{Writable: true}).ForRoot("nested"); got.PathAccess != nil || !got.Writable {
		t.Fatal("global write lost")
	}
}

func TestStoragePolicyRejectsInvalidJSONAndPaths(t *testing.T) {
	invalid := []string{``, `{}`, `null`, `[]`, `{"/a":"read-only","/a":"read-write"}`, `{"/a":true}`, `{"/a":null}`, `{"/a":{"nested":"read-only"}}`, `{"/a":"write"}`, `{"a":"read-only"}`, `{"/a/":"read-only"}`, `{"/a//b":"read-only"}`, `{"/a/../b":"read-only"}`, `{"/a/./b":"read-only"}`, `{"/a\\b":"read-only"}`, `{"/a\u0000b":"read-only"}`, `{"/a":"read-only"} {}`, `{"/a":"read-only",}`, `{"/a":"read-only"`, strings.Repeat(" ", MaxStoragePathPolicyBytes+1), string([]byte{'{', 0xff, '}'})}
	for _, path := range []string{"/" + strings.Repeat("a", 256), "/" + strings.Repeat("ab/", 1400) + "x"} {
		data, _ := json.Marshal(map[string]string{path: "read-only"})
		invalid = append(invalid, string(data))
	}
	for _, path := range []string{"/.houston-upload-pending", "/folder/.HOUSTON-UPLOAD-123/child"} {
		data, _ := json.Marshal(map[string]string{path: "read-write"})
		invalid = append(invalid, string(data))
		if !IsStorageStagingPath(path) {
			t.Fatalf("staging path escaped reservation: %s", path)
		}
	}
	for _, path := range []string{"/houston-upload-file", "/file.houston-upload-123", "/.houston-upload"} {
		if IsStorageStagingPath(path) {
			t.Fatalf("ordinary path reserved: %s", path)
		}
	}
	tooMany := map[string]string{}
	for i := range MaxStoragePathRules + 1 {
		tooMany[fmt.Sprintf("/path%d", i)] = "read-only"
	}
	data, _ := json.Marshal(tooMany)
	invalid = append(invalid, string(data))
	for i, value := range invalid {
		if _, err := parseStoragePathAccess(value, "sftp"); err == nil {
			t.Errorf("invalid policy %d accepted", i)
		}
	}
	delete(tooMany, "/path0")
	data, _ = json.Marshal(tooMany)
	if _, err := parseStoragePathAccess(string(data), "sftp"); err != nil {
		t.Fatalf("boundary rule count: %v", err)
	}
	for _, path := range []string{"/CON", "/file.", "/file ", "/file:stream", "/wild*"} {
		data, _ := json.Marshal(map[string]string{path: "read-only"})
		if _, err := parseStoragePathAccess(string(data), "smb"); err == nil {
			t.Errorf("SMB alias accepted: %s", path)
		}
	}
}

func TestStoragePolicyFTPSNeverGrantsWrites(t *testing.T) {
	for _, mode := range []string{"read", "write", "custom"} {
		p := Proxy{Match: ProxyMatch{Protocol: "ftp"}, StorageAccess: &StorageAccess{Mode: mode, Paths: `{"/":"read-write"}`}}
		got, err := p.ResolveStorageAccess(Context{})
		if err != nil {
			t.Fatal(err)
		}
		if got.Writable || got.ForRoot("nested").Writable {
			t.Fatal("FTPS gained writes")
		}
	}
}

func TestStoragePolicyDeclarationsRejectOtherAuthoritySources(t *testing.T) {
	for _, tc := range []struct {
		name   string
		change func(*Manifest)
	}{
		{"secret mode", func(m *Manifest) { m.Proxy[0].StorageAccess.Mode = "{{config.password}}" }},
		{"secret paths", func(m *Manifest) { m.Proxy[0].StorageAccess.Paths = "{{config.password}}" }},
		{"unknown mode", func(m *Manifest) { m.Proxy[0].StorageAccess.Mode = "append" }},
		{"missing mode", func(m *Manifest) { m.Proxy[0].StorageAccess.Mode = "" }},
		{"custom missing paths", func(m *Manifest) { m.Proxy[0].StorageAccess = &StorageAccess{Mode: "custom"} }},
		{"invalid literal rules", func(m *Manifest) { m.Proxy[0].StorageAccess.Paths = `{"/x":"write"}` }},
		{"conflicting row", func(m *Manifest) {
			m.Access = []AccessRow{{Name: "data", Label: "Files", Default: "read", Levels: []Option{{Value: "read", Label: "Read"}, {Value: "write", Label: "Write"}}}}
			m.Proxy[0].Access = "data"
		}},
		{"nonstorage", func(m *Manifest) { m.Proxy[0].Match.Protocol = "postgres" }},
	} {
		t.Run(tc.name, func(t *testing.T) {
			m := storagePolicyManifest(t)
			tc.change(m)
			if err := m.Validate(); err == nil {
				t.Fatal("invalid authority declaration accepted")
			}
		})
	}
}

func TestStoragePolicyIndependentOfOtherFeaturePermissions(t *testing.T) {
	m := storagePolicyManifest(t)
	m.Access = []AccessRow{{Name: "data", Label: "Records", Default: "none", Levels: []Option{{Value: "none", Label: "None"}, {Value: "read", Label: "Read"}, {Value: "write", Label: "Write"}}}}
	m.Proxy = append(m.Proxy, Proxy{Match: ProxyMatch{Protocol: "http", Host: []string{"api.example.com"}}})
	if err := m.Validate(); err != nil {
		t.Fatal(err)
	}
	for _, level := range []string{"none", "read", "write"} {
		for _, mode := range []string{"read", "write"} {
			resolved, err := m.Resolve(Inputs{Access: map[string]string{"data": level}, Config: map[string]any{"password": "private-fixture", "mode": mode}})
			if err != nil {
				t.Fatal(err)
			}
			volumes := m.AvailableVolumes(resolved)
			if len(volumes) != len(m.Volumes) || volumes["."].Writable != (mode == "write") {
				t.Fatalf("feature=%s storage=%s: %#v", level, mode, volumes)
			}
		}
	}
}
