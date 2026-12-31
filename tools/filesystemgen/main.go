// Command filesystemgen packages shared filesystem modules into self-contained connector bundles.
package main

import (
	"bytes"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

var adapters = map[string]string{"dropbox": "dropbox", "onedrive": "graph", "sharepoint": "graph", "gdrive": "gdrive", "flashdrive": "flashdrive"}

func generate(root string, check bool) error {
	write := func(target string, data []byte) error {
		if check {
			current, err := os.ReadFile(target)
			if err != nil || !bytes.Equal(data, current) {
				return fmt.Errorf("regenerate %s with go run ./tools/filesystemgen", target)
			}
			return nil
		}
		if err := os.MkdirAll(filepath.Dir(target), 0755); err != nil {
			return err
		}
		return os.WriteFile(target, data, 0644)
	}
	for connector, adapter := range adapters {
		setup, err := os.ReadFile(filepath.Join(root, "shared", "filesystem", "setup.fixture.luau"))
		if err != nil {
			return err
		}
		drive := ""
		if connector == "flashdrive" || connector == "sharepoint" {
			drive = `drive_id = "fixture-drive"`
		}
		auth := `publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}, auth_method = "oauth"`
		if connector == "flashdrive" {
			auth = `auth_config = {api_key = "fixture-api-key"}, auth_method = "api_key"`
		}
		prefix := "-- Generated from shared/filesystem/setup.fixture.luau; run go run ./tools/filesystemgen.\n" + `local scenario = {config = {` + drive + `}, ` + auth + `}` + "\n"
		if err := write(filepath.Join(root, "connectors", connector, "tests", "setup.luau"), append([]byte(prefix), setup...)); err != nil {
			return err
		}
		for _, module := range []string{"common", adapter} {
			source := filepath.Join(root, "shared", "filesystem", module+".luau")
			data, err := os.ReadFile(source)
			if err != nil {
				return err
			}
			data = append([]byte("-- Generated from shared/filesystem/"+module+".luau; run go run ./tools/filesystemgen.\n"), data...)
			target := filepath.Join(root, "connectors", connector, "lib", "filesystem", module+".luau")
			if err := write(target, data); err != nil {
				return err
			}
		}
		if adapter == "graph" {
			data, err := os.ReadFile(filepath.Join(root, "shared", "filesystem", "graph.fixture.luau"))
			if err != nil {
				return err
			}
			drive := ""
			if connector == "sharepoint" {
				drive = `, drive_id = "library"`
			}
			prefix := "-- Generated from shared/filesystem/graph.fixture.luau; run go run ./tools/filesystemgen.\n" + `local scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}, config = {access_mode = "write", root = "/"` + drive + `}, auth_method = "oauth"}` + "\n"
			if err := write(filepath.Join(root, "connectors", connector, "tests", "filesystem.luau"), append([]byte(prefix), data...)); err != nil {
				return err
			}
		}
	}
	// Package the same save-result policy wherever a bundle imports it.
	entries, err := filepath.Glob(filepath.Join(root, "connectors", "*", "connector.luau"))
	if err != nil {
		return err
	}
	for _, entry := range entries {
		source, err := os.ReadFile(entry)
		if err != nil {
			return err
		}
		if !strings.Contains(string(source), `require("lib/filesystem/saved.luau")`) {
			continue
		}
		data, err := os.ReadFile(filepath.Join(root, "shared", "filesystem", "saved.luau"))
		if err != nil {
			return err
		}
		data = append([]byte("-- Generated from shared/filesystem/saved.luau; run go run ./tools/filesystemgen.\n"), data...)
		if err := write(filepath.Join(filepath.Dir(entry), "lib", "filesystem", "saved.luau"), data); err != nil {
			return err
		}
	}
	return nil
}

func main() {
	check := len(os.Args) == 2 && os.Args[1] == "--check"
	if len(os.Args) > 2 || len(os.Args) == 2 && !check {
		fmt.Fprintln(os.Stderr, "usage: go run ./tools/filesystemgen [--check]")
		os.Exit(2)
	}
	if err := generate(".", check); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
