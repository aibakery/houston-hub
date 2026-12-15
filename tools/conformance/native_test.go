package conformance

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/aibakery/houston-hub/manifest"
)

func TestNativePublicationValidatesAccessAndDiscoveryWithoutVM(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"schema_version":2,"name":"Native fixture","help":"Use the native filesystem.","access":[{"name":"data","label":"Files","levels":[{"value":"read","label":"Read"},{"value":"write","label":"Write"}],"default":"read"}],"config":{"password":{"type":"secret","label":"Password","required":true}},"volumes":{".":{"native":"storage","root":"."}},"proxy":[{"match":{"protocol":"sftp"},"action":{"sftp":{"host":"storage.example.com","root":"/files","user":"reader","password":"{{config.password}}","host_key":"SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}}}]} `))
	if err != nil {
		t.Fatal(err)
	}
	fixture := func(level string) nativeFixture {
		return nativeFixture{Scenario: Scenario{Config: map[string]any{"password": "protected-fixture-password"}, Access: map[string]string{"data": level}}, Protocol: "sftp", Volumes: map[string]manifest.VolumeDescriptor{".": {Native: "storage", Writable: level == "write"}}, PublicConfig: map[string]any{"password": nil}}
	}
	encode := func(value nativeFixture) string {
		raw, err := json.Marshal(value)
		if err != nil {
			t.Fatal(err)
		}
		return string(raw)
	}
	valid := map[string]string{"read.json": encode(fixture("read")), "write.json": encode(fixture("write"))}
	if err := Check(t.Context(), "/missing-connector-vm", *m, nil, valid); err != nil {
		t.Fatalf("native-only validation required a VM: %v", err)
	}
	for _, change := range []string{"no fixtures", "no read", "no write", "wrong protocol", "wrong access", "wrong projection", "wrong scopes", "missing descriptors", "missing credentials"} {
		t.Run(change, func(t *testing.T) {
			fixtures := map[string]string{"read.json": valid["read.json"], "write.json": valid["write.json"]}
			changed := fixture("read")
			switch change {
			case "no fixtures":
				fixtures = nil
			case "no read":
				delete(fixtures, "read.json")
			case "no write":
				delete(fixtures, "write.json")
			case "wrong protocol":
				changed.Protocol = "smb"
			case "wrong access":
				changed.Volumes["."] = manifest.VolumeDescriptor{Native: "storage", Writable: true}
			case "wrong projection":
				changed.PublicConfig["password"] = "protected-fixture-password"
			case "wrong scopes":
				changed.Scopes = &[]string{"files.write"}
			case "missing descriptors":
				changed.Volumes = nil
			case "missing credentials":
				changed.Scenario.Config = nil
			}
			if !strings.HasPrefix(change, "no ") {
				fixtures["read.json"] = encode(changed)
			}
			if err := Check(t.Context(), "/missing-connector-vm", *m, nil, fixtures); err == nil {
				t.Fatal("incorrect native publication evidence accepted")
			}
		})
	}
	negative := fixture("read")
	negative.Scenario.Config = nil
	negative.Scenario.SettingsError = "password"
	valid["missing-password.json"] = encode(negative)
	if err := Check(t.Context(), "/missing-connector-vm", *m, nil, valid); err != nil {
		t.Fatalf("credential rejection fixture failed: %v", err)
	}
}

func TestNativePublicationChecksConfiguredStoragePolicies(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"schema_version":2,"name":"Policy fixture","config":{"mode":{"type":"string","label":"Mode","required":true,"options":[{"value":"read","label":"Read"},{"value":"write","label":"Write"},{"value":"custom","label":"Custom"}]},"paths":{"type":"string","label":"Paths","if":"{{ is config.mode \"custom\" }}","required":true},"password":{"type":"secret","label":"Password","required":true}},"volumes":{".":{"native":"storage","root":"."}},"proxy":[{"storage_access":{"mode":"{{config.mode}}","paths":"{{config.paths}}"},"match":{"protocol":"sftp"},"action":{"sftp":{"host":"storage.example.com","root":"/files","user":"reader","password":"{{config.password}}","host_key":"SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	fixtures := map[string]string{}
	for _, mode := range []string{"read", "write", "custom"} {
		fixture := nativeFixture{Scenario: Scenario{Config: map[string]any{"mode": mode, "paths": `{"/Reports":"read-only","/Incoming":"read-write"}`, "password": "synthetic"}}, Protocol: "sftp", Volumes: map[string]manifest.VolumeDescriptor{".": {Native: "storage", Writable: mode != "read"}}}
		if mode == "custom" {
			fixture.PathAccess = map[string]string{"/Reports": "read-only", "/Incoming": "read-write"}
		}
		raw, err := json.Marshal(fixture)
		if err != nil {
			t.Fatal(err)
		}
		fixtures[mode+".json"] = string(raw)
	}
	if err := Check(t.Context(), "/missing-connector-vm", *m, nil, fixtures); err != nil {
		t.Fatal(err)
	}
	for _, mode := range []string{"read", "write", "custom"} {
		saved := fixtures[mode+".json"]
		delete(fixtures, mode+".json")
		if err := Check(t.Context(), "/missing-connector-vm", *m, nil, fixtures); err == nil {
			t.Errorf("missing %s policy fixture accepted", mode)
		}
		fixtures[mode+".json"] = saved
	}
	var incorrect nativeFixture
	if err := json.Unmarshal([]byte(fixtures["custom.json"]), &incorrect); err != nil {
		t.Fatal(err)
	}
	incorrect.PathAccess["/Reports"] = "read-write"
	raw, err := json.Marshal(incorrect)
	if err != nil {
		t.Fatal(err)
	}
	fixtures["custom.json"] = string(raw)
	if err := Check(t.Context(), "/missing-connector-vm", *m, nil, fixtures); err == nil {
		t.Fatal("wrong custom permissions accepted")
	}
}
