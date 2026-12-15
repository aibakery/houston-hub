package manifest

import (
	"encoding/json"
	"fmt"
	"reflect"
	"strings"
	"testing"
)

func volumeManifest(volumes string) []byte {
	return []byte(`{"schema_version":2,"name":"Storage","files":["main.luau"],"access":[{"name":"data","label":"Files","levels":[{"value":"read","label":"Read"},{"value":"publish","label":"Publish"}],"default":"read"}],"config":{"password":{"type":"secret","label":"Password","required":true}},"proxy":[{"match":{"protocol":"sftp"},"action":{"sftp":{"host":"storage.example.com","root":"/private-provider-root","user":"reader","password":"{{config.password}}","host_key":"SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}}}],"volumes":` + volumes + `}`)
}

func TestVolumeNativeBindingAndDiscovery(t *testing.T) {
	m, err := Parse(volumeManifest(`{".":{"native":"storage","root":"."},"files.archive":{"native":"storage","root":"reports/archive"}}`))
	if err != nil {
		t.Fatal(err)
	}
	want := map[string]Volume{".": {Native: "storage", Root: "."}, "files.archive": {Native: "storage", Root: "reports/archive"}}
	if !reflect.DeepEqual(m.Volumes, want) {
		t.Fatalf("bindings: %#v", m.Volumes)
	}
	encoded, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	restored, err := Parse(encoded)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(restored.Volumes, want) {
		t.Fatal("pinned manifest changed native roots")
	}
	for _, level := range []string{"read", "publish"} {
		resolved, err := m.Resolve(Inputs{Access: map[string]string{"data": level}, Config: map[string]any{"password": "native-secret"}})
		if err != nil {
			t.Fatal(err)
		}
		got := m.AvailableVolumes(resolved)
		descriptor := VolumeDescriptor{Native: "storage", Writable: level == "publish"}
		if !reflect.DeepEqual(got, map[string]VolumeDescriptor{".": descriptor, "files.archive": descriptor}) {
			t.Fatalf("level=%s: %#v", level, got)
		}
		raw, err := json.Marshal(got)
		if err != nil {
			t.Fatal(err)
		}
		for _, private := range []string{"native-secret", "private-provider-root", "reports/archive", "storage.example.com", "reader"} {
			if strings.Contains(string(raw), private) {
				t.Fatalf("native setting %q reached discovery", private)
			}
		}
		if !reflect.DeepEqual(m.Volumes, want) {
			t.Fatal("discovery changed shared manifest bindings")
		}
	}
	for _, resolved := range []*Resolved{nil, {}, {Proxy: ProxyRules{{Match: ProxyMatch{Protocol: "http"}}}}, {Proxy: ProxyRules{{Match: ProxyMatch{Protocol: "sftp"}}, {Match: ProxyMatch{Protocol: "smb"}}}}} {
		if got := m.AvailableVolumes(resolved); len(got) != 0 {
			t.Fatalf("ambiguous or non-native resolution exposed volumes: %#v", got)
		}
	}
}

func TestVolumeDiscoveryNativeProtocolCapabilities(t *testing.T) {
	m, err := Parse(volumeManifest(`{".":{"native":"storage","root":"."}}`))
	if err != nil {
		t.Fatal(err)
	}
	for _, protocol := range []string{"sftp", "smb", "nfs", "ftp"} {
		got := m.AvailableVolumes(&Resolved{Access: map[string]string{"data": "publish"}, Proxy: ProxyRules{{Match: ProxyMatch{Protocol: protocol}}}})
		if len(got) != 1 || got["."].Writable != (protocol != "ftp") {
			t.Fatalf("%s: %#v", protocol, got)
		}
	}
}

func TestVolumeDeclarationRejectsInvalidContracts(t *testing.T) {
	for name, volumes := range map[string]string{
		"missing binding":   `{".":{}}`,
		"missing native":    `{".":{"root":"."}}`,
		"unknown native":    `{".":{"native":"script","root":"."}}`,
		"missing root":      `{".":{"native":"storage"}}`,
		"null root":         `{".":{"native":"storage","root":null}}`,
		"duplicate root":    `{".":{"native":"storage","root":"one","root":"two"}}`,
		"credentials":       `{".":{"native":"storage","root":".","password":"secret"}}`,
		"operation mapping": `{".":{"native":"storage","root":".","operations":{"read":"files.download"}}}`,
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := Parse(volumeManifest(volumes)); err == nil {
				t.Fatal("accepted invalid native binding")
			}
		})
	}
	for _, root := range []string{"", "/absolute", "..", "../outside", "a/../b", "a//b", "a/", "a\\b", "{{config.root}}", "a\x00b", strings.Repeat("a", 256)} {
		raw, _ := json.Marshal(map[string]Volume{".": {Native: "storage", Root: root}})
		if _, err := Parse(volumeManifest(string(raw))); err == nil {
			t.Errorf("accepted root %q", root)
		}
	}
	source := []byte(`{"schema_version":2,"name":"HTTP","files":["main.luau"],"proxy":[{"match":{"protocol":"http","host":["storage.example.com"]},"action":{}}],"volumes":{".":{"native":"storage","root":"."}}}`)
	if _, err := Parse(source); err == nil {
		t.Fatal("HTTP connector acquired a native transport binding")
	}
}

func TestVolumeObjectPathsAndLimits(t *testing.T) {
	for _, name := range []string{".", "files", "Files._archive2", "files.name", strings.Repeat("a", 64), strings.Repeat("files.", 8) + "archive"} {
		raw, _ := json.Marshal(map[string]Volume{name: {Native: "storage", Root: "reports/archive"}})
		if _, err := Parse(volumeManifest(string(raw))); err != nil {
			t.Errorf("valid object %q: %v", name, err)
		}
	}
	for _, name := range []string{"", "../files", ".files", "files.", "files..archive", "files/archive", "files()", "2files", "fíles", "{{config.files}}", "help", "name.files", "properties", "files.help", "files.functions.archive", "files.namespaces", strings.Repeat("a", 65), strings.Repeat("files.", 9) + "archive"} {
		raw, _ := json.Marshal(map[string]Volume{name: {Native: "storage", Root: "."}})
		if _, err := Parse(volumeManifest(string(raw))); err == nil {
			t.Errorf("accepted object %q", name)
		}
	}
	volumes := map[string]Volume{}
	for i := range MaxVolumes {
		volumes[fmt.Sprintf("volume_%d", i)] = Volume{Native: "storage", Root: "."}
	}
	raw, _ := json.Marshal(volumes)
	if _, err := Parse(volumeManifest(string(raw))); err != nil {
		t.Fatal(err)
	}
	volumes["extra"] = Volume{Native: "storage", Root: "."}
	raw, _ = json.Marshal(volumes)
	if _, err := Parse(volumeManifest(string(raw))); err == nil {
		t.Fatal("accepted excess native bindings")
	}
}

func TestNativeOnlyManifestPreservesHelpWithoutEntrypoints(t *testing.T) {
	raw := strings.Replace(string(volumeManifest(`{".":{"native":"storage","root":"."}}`)), `"files":["main.luau"],`, `"help":"Mount café; {{config.password}} is literal documentation.",`, 1)
	m, err := Parse([]byte(raw))
	if err != nil || len(m.Files) != 0 {
		t.Fatalf("native-only manifest: %#v %v", m, err)
	}
	encoded, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	restored, err := Parse(encoded)
	if err != nil || restored.Help != m.Help || len(restored.Files) != 0 {
		t.Fatalf("native snapshot lost its help or shape: %v", err)
	}
	mixed := *m
	mixed.Files = []string{"extra.luau"}
	if err := mixed.Validate(); err != nil {
		t.Fatalf("native binding with optional functions rejected: %v", err)
	}
	for _, change := range []string{"no surface", "empty files", "invalid entrypoint", "oversized help"} {
		t.Run(change, func(t *testing.T) {
			invalid := *m
			switch change {
			case "no surface":
				invalid.Volumes = nil
			case "empty files":
				invalid.Files = []string{}
			case "invalid entrypoint":
				invalid.Files = []string{"../other.luau"}
			case "oversized help":
				invalid.Help = strings.Repeat("x", (64<<10)+1)
			}
			if err := invalid.Validate(); err == nil {
				t.Fatal("invalid public connector surface accepted")
			}
		})
	}
}

func TestStorageRulesRequireOneActiveTransport(t *testing.T) {
	m, err := Parse(volumeManifest(`{".":{"native":"storage","root":"."}}`))
	if err != nil {
		t.Fatal(err)
	}
	m.Proxy = append(m.Proxy, m.Proxy[0])
	inputs := Inputs{Access: map[string]string{"data": "publish"}, Config: map[string]any{"password": "native-secret"}}
	if _, err := m.Resolve(inputs); err == nil || !strings.Contains(err.Error(), "one storage rule at a time") {
		t.Fatalf("two active storage rules: %v", err)
	}
	m.Proxy = m.Proxy[:1]
	resolved, err := m.Resolve(inputs)
	if err != nil || !m.StorageWrites(resolved) {
		t.Fatalf("one storage rule: writes=%v err=%v", m.StorageWrites(resolved), err)
	}
}

func TestVolumeBesideHTTPKeepsStorageAuthority(t *testing.T) {
	for _, first := range []bool{false, true} {
		m, err := Parse(volumeManifest(`{".":{"native":"storage","root":"."}}`))
		if err != nil {
			t.Fatal(err)
		}
		m.Proxy[0].Access = "data"
		httpRule := Proxy{Match: ProxyMatch{Protocol: "http", Host: []string{"api.example.com"}}}
		if first {
			m.Proxy = append(ProxyRules{httpRule}, m.Proxy...)
		} else {
			m.Proxy = append(m.Proxy, httpRule)
		}
		if err := m.Validate(); err != nil {
			t.Fatal(err)
		}
		for _, level := range []string{"read", "publish"} {
			resolved, err := m.Resolve(Inputs{Access: map[string]string{"data": level}, Config: map[string]any{"password": "native-secret"}})
			if err != nil {
				t.Fatal(err)
			}
			volumes := m.AvailableVolumes(resolved)
			if len(volumes) != 1 || volumes["."].Writable != (level == "publish") {
				t.Fatalf("HTTP changed storage permissions: %#v", volumes)
			}
			selected := StorageProxy(resolved)
			if selected == nil || selected.Match.Protocol != "sftp" {
				t.Fatal("HTTP rule selected as a volume transport")
			}
			resolved.Proxy = append(resolved.Proxy, *selected)
			if len(m.AvailableVolumes(resolved)) != 0 || m.StorageWrites(resolved) {
				t.Fatal("ambiguous transport exposed storage authority")
			}
		}
	}
}
