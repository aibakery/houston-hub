package main

import (
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// A shared request layer must satisfy every consumer's real provider fixtures.
// Any Luau module validateBundle loads may hold several layers, each from a start
// marker naming its family to the common end marker. Run each distinct
// implementation in every consumer of its family whose own copy differs, so a
// helper change is checked against all consumers without requiring identical
// spelling; each bundle's own copy is already covered by its validation.
func TestSharedRequestLayerContracts(t *testing.T) {
	const start, end = "-- Request layer shared verbatim by the ", "-- End of the shared request layer."
	manifests, err := filepath.Glob("../../connectors/*/houston.json")
	if err != nil {
		t.Fatal(err)
	}
	type consumer struct{ dir, file, prefix, layer, suffix string }
	type family struct {
		consumers []consumer
		layers    []string
	}
	families := map[string]*family{}
	for _, path := range manifests {
		dir := filepath.Dir(path)
		modules, _, err := bundleSources(dir)
		if err != nil {
			t.Fatalf("%s: %v", dir, err)
		}
		for file, source := range modules {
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
					f = &family{}
					families[group] = f
				}
				f.consumers = append(f.consumers, consumer{dir, file, source[:body], layer, source[body+length:]})
				if !slices.Contains(f.layers, layer) {
					f.layers = append(f.layers, layer)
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
				if c.layer == layer {
					continue
				}
				t.Run(fmt.Sprintf("%s/%d/%s/%s", group, i, filepath.Base(c.dir), c.file), func(t *testing.T) {
					dir := t.TempDir()
					if err := os.CopyFS(dir, os.DirFS(c.dir)); err != nil {
						t.Fatal(err)
					}
					if err := os.WriteFile(filepath.Join(dir, filepath.FromSlash(c.file)), []byte(c.prefix+layer+c.suffix), 0600); err != nil {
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
