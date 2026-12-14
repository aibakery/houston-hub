package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/aibakery/houston-hub/manifest"
)

// A shared request layer must satisfy every consumer's real provider fixtures.
// Any Luau module of a bundle (its entrypoints and lib/*.luau) may hold several
// layers, each from a start marker naming its family to the common end marker.
// Run each distinct implementation in every consumer of its family, so a helper
// change is checked against all consumers without requiring identical spelling.
func TestSharedRequestLayerContracts(t *testing.T) {
	const start, end = "-- Request layer shared verbatim by the ", "-- End of the shared request layer."
	manifests, err := filepath.Glob("../../connectors/*/houston.json")
	if err != nil {
		t.Fatal(err)
	}
	type consumer struct{ dir, file, prefix, suffix string }
	type family struct {
		consumers []consumer
		layers    []string
		seen      map[string]bool
	}
	families := map[string]*family{}
	for _, path := range manifests {
		dir := filepath.Dir(path)
		raw, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		m, err := manifest.Parse(raw)
		if err != nil {
			t.Fatalf("%s: %v", path, err)
		}
		lib, err := filepath.Glob(filepath.Join(dir, "lib", "*.luau"))
		if err != nil {
			t.Fatal(err)
		}
		modules := append([]string{}, m.Files...)
		for _, file := range lib {
			modules = append(modules, filepath.ToSlash(strings.TrimPrefix(file, dir+string(filepath.Separator))))
		}
		scanned := map[string]bool{}
		for _, file := range modules {
			if scanned[file] {
				continue
			}
			scanned[file] = true
			raw, err := os.ReadFile(filepath.Join(dir, file))
			if err != nil {
				t.Fatal(err)
			}
			source := string(raw)
			for offset := 0; ; {
				at := strings.Index(source[offset:], start)
				if at < 0 {
					break
				}
				header := offset + at + len(start)
				line, _, _ := strings.Cut(source[header:], "\n")
				group, _, named := strings.Cut(line, " connectors")
				body := header + len(line) + 1
				length := strings.Index(source[min(body, len(source)):], end)
				if !named || length < 0 || strings.Contains(source[body:body+length], start) {
					t.Fatalf("cannot load shared request layer from %s/%s", dir, file)
				}
				layer := source[body : body+length]
				f := families[group]
				if f == nil {
					f = &family{seen: map[string]bool{}}
					families[group] = f
				}
				f.consumers = append(f.consumers, consumer{dir, file, source[:body], source[body+length:]})
				if !f.seen[layer] {
					f.layers = append(f.layers, layer)
					f.seen[layer] = true
				}
				offset = body + length + len(end)
			}
		}
	}
	if len(families) == 0 {
		t.Fatal("no shared request layers to exercise")
	}
	for group, f := range families {
		for i, layer := range f.layers {
			for _, c := range f.consumers {
				t.Run(fmt.Sprintf("%s/%d/%s/%s", group, i, filepath.Base(c.dir), c.file), func(t *testing.T) {
					dir := t.TempDir()
					if err := os.CopyFS(dir, os.DirFS(c.dir)); err != nil {
						t.Fatal(err)
					}
					if err := os.WriteFile(filepath.Join(dir, c.file), []byte(c.prefix+layer+c.suffix), 0600); err != nil {
						t.Fatal(err)
					}
					if err := validateBundle(dir); err != nil {
						t.Fatal(err)
					}
				})
			}
		}
	}
}
