package conformance

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"reflect"
	"slices"
	"strings"

	"github.com/aibakery/houston-hub/manifest"
)

// Native fixtures exercise settings, target resolution and public discovery in
// Go. They need no connector VM because a native-only bundle executes no Lua.
type nativeFixture struct {
	Scenario     Scenario                             `json:"scenario"`
	Protocol     string                               `json:"protocol"`
	Volumes      map[string]manifest.VolumeDescriptor `json:"volumes"`
	PublicConfig map[string]any                       `json:"public_config,omitempty"`
	PathAccess   map[string]string                    `json:"path_access,omitempty"`
	Scopes       *[]string                            `json:"scopes,omitempty"`
}

func checkNative(ctx context.Context, m manifest.Manifest, fixtures map[string]string) error {
	if err := m.Validate(); err != nil {
		return err
	}
	if len(fixtures) == 0 {
		return fmt.Errorf("bundle requires conformance fixtures")
	}
	methods, proxies := map[string]bool{}, map[int]bool{}
	read, write := false, false
	storageModes := map[string]bool{}
	names := make([]string, 0, len(fixtures))
	for name := range fixtures {
		names = append(names, name)
	}
	slices.Sort(names)
	for _, name := range names {
		if err := ctx.Err(); err != nil {
			return err
		}
		if !strings.HasSuffix(name, ".json") {
			return fmt.Errorf("native fixture %s must be JSON", name)
		}
		var fixture nativeFixture
		decoder := json.NewDecoder(strings.NewReader(fixtures[name]))
		decoder.DisallowUnknownFields()
		if err := decoder.Decode(&fixture); err != nil {
			return fmt.Errorf("native fixture %s: %w", name, err)
		}
		if decoder.Decode(new(any)) != io.EOF {
			return fmt.Errorf("native fixture %s: trailing JSON", name)
		}
		scenario := fixture.Scenario
		resolved, err := m.Resolve(manifest.Inputs{Publisher: scenario.Publisher, Access: withDefaults(m, scenario.Access), Config: scenario.Config, Auth: scenario.AuthConfig, Method: scenario.AuthMethod})
		if err == nil {
			// Acquisition runs outside manifest resolution. Supply a fixture grant
			// at the same boundary as connection binding before resolving targets.
			if m.Auth[scenario.AuthMethod].Type == "oauth2" {
				grant := map[string]any{"access_token": "native-fixture-access-token"}
				for name, value := range scenario.Facts {
					grant[name] = value
				}
				resolved.Context.Auth[scenario.AuthMethod] = grant
			}
			err = resolveNativeFixture(resolved)
		}
		if scenario.SettingsError != "" {
			if err == nil || !strings.Contains(err.Error(), scenario.SettingsError) {
				return fmt.Errorf("native fixture %s expected settings error %q, got %v", name, scenario.SettingsError, err)
			}
			continue
		}
		if err != nil {
			return fmt.Errorf("native fixture %s settings: %w", name, err)
		}
		if fixture.Scopes != nil && !slices.Equal(resolved.Scopes, *fixture.Scopes) {
			return fmt.Errorf("native fixture %s: requested OAuth scopes differ", name)
		}
		proxy := manifest.StorageProxy(resolved)
		if got := proxy.Match.Protocol; fixture.Protocol != got {
			return fmt.Errorf("native fixture %s protocol: got %s, want %s", name, got, fixture.Protocol)
		}
		writable := m.StorageWrites(resolved)
		policy, err := proxy.ResolveStorageAccess(resolved.Context)
		if err != nil || !reflect.DeepEqual(policy.PathAccess, fixture.PathAccess) {
			return fmt.Errorf("native fixture %s: resolved path permissions differ", name)
		}
		if declaration := proxy.StorageAccess; declaration != nil {
			mode, err := manifest.RenderString(declaration.Mode, resolved.Context)
			if err != nil {
				return err
			}
			storageModes[mode] = true
		}
		volumes := m.AvailableVolumes(resolved)
		if len(volumes) == 0 || !reflect.DeepEqual(volumes, fixture.Volumes) {
			return fmt.Errorf("native fixture %s: native volume descriptors differ", name)
		}
		for field, want := range fixture.PublicConfig {
			gotJSON, _ := json.Marshal(resolved.PublicConfig[field])
			wantJSON, _ := json.Marshal(want)
			if !bytes.Equal(gotJSON, wantJSON) {
				return fmt.Errorf("native fixture %s: public config field %s differs", name, field)
			}
		}
		methods[scenario.AuthMethod] = true
		for _, index := range resolved.ProxyIndices {
			proxies[index] = true
		}
		read, write = read || !writable, write || writable
	}
	for method := range m.Auth {
		if !methods[method] {
			return fmt.Errorf("auth method %s has no conformance fixture", method)
		}
	}
	for index := range m.Proxy {
		if !proxies[index] {
			return fmt.Errorf("proxy rule %d has no conformance fixture", index)
		}
		if declaration := m.Proxy[index].StorageAccess; declaration != nil {
			modes := []string{declaration.Mode}
			refs, _ := manifest.TemplateReferences(declaration.Mode)
			if len(refs) != 0 {
				modes = nil
				for _, ref := range refs {
					field := m.Config[strings.TrimPrefix(ref, "config.")]
					if strings.HasPrefix(ref, "publisher.") {
						field = m.Publisher[strings.TrimPrefix(ref, "publisher.")]
					}
					for _, option := range field.Options {
						modes = append(modes, option.Value)
					}
				}
			}
			for _, mode := range modes {
				if !storageModes[mode] {
					return fmt.Errorf("native storage mode %s has no conformance fixture", mode)
				}
			}
		}
	}
	if len(m.Access) > 0 {
		if !read {
			return fmt.Errorf("native read access has no conformance fixture")
		}
		for _, rule := range m.Proxy {
			row, ok := m.NativeAccessRow(rule)
			if ok && row.Rank("read") >= 0 && row.Rank("read")+1 < len(row.Levels) && !write {
				return fmt.Errorf("native write access has no conformance fixture")
			}
		}
	}
	return nil
}

func resolveNativeFixture(resolved *manifest.Resolved) error {
	proxy := manifest.StorageProxy(resolved)
	if proxy == nil {
		return fmt.Errorf("one native proxy required")
	}
	switch proxy.Match.Protocol {
	case "sftp":
		_, err := proxy.ResolveSFTP(resolved.Context)
		return err
	case "nfs":
		_, err := proxy.ResolveNFS(resolved.Context)
		return err
	case "ftp", "smb":
		_, err := proxy.ResolveStorage(resolved.Context)
		return err
	case "filesystem":
		_, err := proxy.ResolveFilesystem(resolved.Context)
		return err
	default:
		return fmt.Errorf("native storage proxy required")
	}
}
