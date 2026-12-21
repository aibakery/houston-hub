package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSupportedBundles(t *testing.T) {
	entries, err := os.ReadDir("../../connectors")
	if err != nil {
		t.Fatal(err)
	}
	for _, entry := range entries {
		if !entry.IsDir() {
			continue
		}
		t.Run(entry.Name(), func(t *testing.T) {
			count, err := validate("../../connectors/" + entry.Name())
			if err != nil {
				t.Fatal(err)
			}
			if count != 1 {
				t.Fatalf("validated %d bundles, want 1", count)
			}
		})
	}
}

func TestFilesystemEntrypointMustBelongToBundle(t *testing.T) {
	dir := t.TempDir()
	raw := `{"schema_version":2,"name":"Filesystem","help":"Use the mounted volume.","volumes":{".":{"native":"storage","root":"."}},"proxy":[{"match":{"protocol":"filesystem"},"storage_access":{"mode":"read"},"action":{"filesystem":{"module":"adapter.luau","root":"/"}}}]}`
	if err := os.WriteFile(filepath.Join(dir, "houston.json"), []byte(raw), 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := validate(dir); err == nil || !strings.Contains(err.Error(), "filesystem entrypoint") {
		t.Fatalf("missing adapter: %v", err)
	}
	outside := filepath.Join(t.TempDir(), "adapter.luau")
	if err := os.WriteFile(outside, []byte(`return {}`), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(dir, "adapter.luau")); err != nil {
		t.Fatal(err)
	}
	if _, err := validate(dir); err == nil || !strings.Contains(err.Error(), "filesystem entrypoint") {
		t.Fatalf("escaping adapter: %v", err)
	}
}

func TestStandaloneBundleAndPrivateFiles(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "lib"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(filepath.Join(dir, "tests"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "tests", "behavior.lua"), []byte(`return {scenario={},run=function(c) assert(c.answer()==42) end}`), 0644); err != nil {
		t.Fatal(err)
	}
	for name, body := range map[string]string{"houston.json": `{"description":"Example","files":["main.luau"],"name":"Example","proxy":[{"action":{},"match":{"host":["api.example.com"],"protocol":"http"}}],"schema_version":2}`, "main.luau": `local helper = require("lib/helper.lua"); return {answer = helper.answer, help = function() return "answer() returns 42" end}`, "lib/helper.lua": `return {answer = function() return 42 end}`} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(body), 0644); err != nil {
			t.Fatal(err)
		}
	}
	n, err := validate(dir)
	if err != nil || n != 1 {
		t.Fatalf("%d %v", n, err)
	}
	// File-backed documentation can replace inline text without changing source
	// publication. Keep the preceding inline-only case as compatibility coverage.
	manifestPath := filepath.Join(dir, "houston.json")
	raw, err := os.ReadFile(manifestPath)
	if err != nil {
		t.Fatal(err)
	}
	raw = bytes.Replace(raw, []byte(`"description":"Example",`), nil, 1)
	if err := os.WriteFile(manifestPath, raw, 0644); err != nil {
		t.Fatal(err)
	}
	for name, source := range map[string]string{"README.md": "---\ndescription: Example card\n---\n# Example\n\nRead example records.", "SETUP.md": "Create and enter an API token."} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(source), 0644); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := validate(dir); err != nil {
		t.Fatal(err)
	}
	outside := filepath.Join(t.TempDir(), "secret.lua")
	os.WriteFile(outside, []byte("private"), 0644)
	if err := os.Symlink(outside, filepath.Join(dir, "lib", "escape.lua")); err != nil {
		t.Fatal(err)
	}
	if _, err := validate(dir); err == nil {
		t.Fatal("bundle accepted an escaping private source")
	}
}
func TestManifestUsesAuthoritativeValidation(t *testing.T) {
	dir := t.TempDir()
	os.WriteFile(filepath.Join(dir, "houston.json"), []byte(`{"description":"Example","files":["main.lua"],"name":"Example","proxy":[{"action":{"headers":{"set":{"Authorization":{}}}},"match":{"host":["api.example.com"],"protocol":"http"}}],"schema_version":2}`), 0644)
	os.WriteFile(filepath.Join(dir, "main.lua"), []byte(`return {}`), 0644)
	if _, err := validate(dir); err == nil {
		t.Fatal("accepted non-object header recipe")
	}
}

func TestBundleRejectsSegmentedChoiceWithoutDefault(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "tests"), 0755); err != nil {
		t.Fatal(err)
	}
	for name, source := range map[string]string{
		"main.luau":          `return {answer = function() return 42 end, help = function() return "answer() returns 42" end}`,
		"tests/behavior.lua": `return {scenario={},run=function(c) assert(c.answer()==42) end}`,
	} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(source), 0644); err != nil {
			t.Fatal(err)
		}
	}
	var document map[string]any
	if err := json.Unmarshal([]byte(`{"schema_version":2,"name":"Choice","description":"Explicit initial selection","files":["main.luau"],"config":{"mode":{"type":"string","label":"Mode","display":"segmented","required":true,"options":[{"value":"read","label":"Read"},{"value":"write","label":"Write"}]}},"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{}}]}`), &document); err != nil {
		t.Fatal(err)
	}
	for _, corrected := range []bool{false, true} {
		if corrected {
			document["config"].(map[string]any)["mode"].(map[string]any)["default"] = "read"
		}
		raw, err := json.Marshal(document)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dir, "houston.json"), raw, 0644); err != nil {
			t.Fatal(err)
		}
		count, err := validate(dir)
		if !corrected {
			if err == nil || !strings.Contains(err.Error(), "config.mode") || !strings.Contains(err.Error(), "explicit default") {
				t.Fatalf("bundle gate must identify the missing choice default: %v", err)
			}
		} else if err != nil || count != 1 {
			t.Fatalf("correcting the declared default must make the bundle valid: count=%d err=%v", count, err)
		}
	}
}
