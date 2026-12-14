package manifest

import (
	"encoding/json"
	"fmt"
	"io"
	"strings"
	"unicode/utf8"
)

const MaxStoragePathRules = 64
const MaxStoragePathPolicyBytes = 64 << 10
const StorageStagingPrefix = ".houston-upload-"

// IsStorageStagingPath reserves upload staging files across case-sensitive and
// case-insensitive servers, including paths below a reserved directory name.
func IsStorageStagingPath(name string) bool {
	for _, component := range strings.Split(name, "/") {
		if len(component) >= len(StorageStagingPrefix) && strings.EqualFold(component[:len(StorageStagingPrefix)], StorageStagingPrefix) {
			return true
		}
	}
	return false
}

// StorageAccess selects whole-root read/write access or a custom path policy.
type StorageAccess struct {
	Mode  string `json:"mode"`
	Paths string `json:"paths,omitempty"`
}

type ResolvedStorageAccess struct {
	Writable bool
	// Nil means global access; an empty nonnil map denies every path.
	PathAccess map[string]string
}

func (m *Manifest) validateStorageAccess(p Proxy, used map[string]bool) error {
	if p.StorageAccess == nil {
		return nil
	}
	if !StorageProtocol(p.Match.Protocol) || p.Access != "" || len(m.Access) != 0 {
		return fmt.Errorf("storage_access requires a storage protocol without access rows")
	}
	for _, value := range []string{p.StorageAccess.Mode, p.StorageAccess.Paths} {
		if err := m.template(value, "public", used); err != nil {
			return fmt.Errorf("storage_access: %w", err)
		}
	}
	if !templated(p.StorageAccess.Mode) {
		switch p.StorageAccess.Mode {
		case "read", "write":
		case "custom":
			if p.StorageAccess.Paths == "" {
				return fmt.Errorf("custom storage_access requires paths")
			}
		default:
			return fmt.Errorf("storage_access mode must be read, write or custom")
		}
	}
	if p.StorageAccess.Paths != "" && !templated(p.StorageAccess.Paths) {
		_, err := parseStoragePathAccess(p.StorageAccess.Paths, p.Match.Protocol)
		return err
	}
	return nil
}

// ResolveStorageAccess validates trusted connection settings before native use.
// Paths are relative to the configured storage root, including a leading slash.
func (p Proxy) ResolveStorageAccess(c Context) (ResolvedStorageAccess, error) {
	var out ResolvedStorageAccess
	if p.StorageAccess == nil {
		return out, nil
	}
	mode, err := RenderString(p.StorageAccess.Mode, c)
	if err != nil {
		return out, err
	}
	switch mode {
	case "read":
	case "write":
		out.Writable = true
	case "custom":
		paths, err := RenderString(p.StorageAccess.Paths, c)
		if err != nil {
			return out, err
		}
		out.PathAccess, err = parseStoragePathAccess(paths, p.Match.Protocol)
		if err != nil {
			return out, fmt.Errorf("storage_access paths: %w", err)
		}
		out.Writable = storagePathsWritable(out.PathAccess)
	default:
		return out, fmt.Errorf("storage_access mode must be read, write or custom")
	}
	out.Writable = out.Writable && p.Match.Protocol != "ftp"
	return out, nil
}

func parseStoragePathAccess(value, protocol string) (map[string]string, error) {
	if len(value) > MaxStoragePathPolicyBytes || !utf8.ValidString(value) {
		return nil, fmt.Errorf("path policy must be UTF-8 and at most %d bytes", MaxStoragePathPolicyBytes)
	}
	d := json.NewDecoder(strings.NewReader(value))
	token, err := d.Token()
	if err != nil || token != json.Delim('{') {
		return nil, fmt.Errorf("path policy must be a JSON object")
	}
	paths := map[string]string{}
	for d.More() {
		token, err := d.Token()
		if err != nil {
			return nil, err
		}
		path, ok := token.(string)
		if !ok || !validStorageRoot(path) || !utf8.ValidString(path) || IsStorageStagingPath(path) {
			return nil, fmt.Errorf("path rules require canonical absolute paths relative to the configured root")
		}
		for _, component := range strings.Split(strings.TrimPrefix(path, "/"), "/") {
			if len(component) > 255 || protocol == "smb" && path != "/" && !ValidSMBComponent(component) {
				return nil, fmt.Errorf("invalid path rule component")
			}
		}
		if _, exists := paths[path]; exists {
			return nil, fmt.Errorf("duplicate path rule")
		}
		if len(paths) == MaxStoragePathRules {
			return nil, fmt.Errorf("path policy permits at most %d rules", MaxStoragePathRules)
		}
		var permission string
		if err := d.Decode(&permission); err != nil || permission != "read-only" && permission != "read-write" {
			return nil, fmt.Errorf("path rule values must be read-only or read-write")
		}
		paths[path] = permission
	}
	if _, err := d.Token(); err != nil {
		return nil, err
	}
	if _, err := d.Token(); err != io.EOF {
		return nil, fmt.Errorf("trailing path policy JSON value")
	}
	if len(paths) == 0 {
		return nil, fmt.Errorf("custom path policy requires at least one rule")
	}
	return paths, nil
}

func storagePathsWritable(paths map[string]string) bool {
	for _, permission := range paths {
		if permission == "read-write" {
			return true
		}
	}
	return false
}

func storagePathWithin(path, root string) bool {
	return root == "/" || path == root || strings.HasPrefix(path, root+"/")
}

// ForRoot projects permissions for discovery under a validated volume root.
// Enforcement retains the original policy and mount prefix so server aliases
// cannot discard a protected path outside this lexical projection.
func (a ResolvedStorageAccess) ForRoot(root string) ResolvedStorageAccess {
	if a.PathAccess == nil || root == "." {
		return a
	}
	base := "/" + root
	out := ResolvedStorageAccess{PathAccess: map[string]string{}}
	longest := 0
	for path, permission := range a.PathAccess {
		if storagePathWithin(base, path) && len(path) > longest {
			out.PathAccess["/"] = permission
			longest = len(path)
		}
		if path != base && storagePathWithin(path, base) {
			out.PathAccess[strings.TrimPrefix(path, base)] = permission
		}
	}
	out.Writable = a.Writable && storagePathsWritable(out.PathAccess)
	return out
}

func (m *Manifest) storageAccess(resolved *Resolved) (ResolvedStorageAccess, error) {
	if resolved == nil || len(resolved.Proxy) != 1 || !StorageProtocol(resolved.Proxy[0].Match.Protocol) {
		return ResolvedStorageAccess{}, fmt.Errorf("storage rule unavailable")
	}
	rule := resolved.Proxy[0]
	if rule.StorageAccess != nil {
		return rule.ResolveStorageAccess(resolved.Context)
	}
	return ResolvedStorageAccess{Writable: m.NativeWrites(rule, resolved.Access) && rule.Match.Protocol != "ftp"}, nil
}
