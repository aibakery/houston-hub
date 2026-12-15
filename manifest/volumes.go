package manifest

import (
	"fmt"
	"path"
	"regexp"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"
)

const MaxVolumes = 16

// Volume binds a connection object to its configured native storage transport.
// Root only narrows the transport's configured root; neither field is a callback
// or a credential source. The map key "." binds the connection itself.
type Volume struct {
	Native string `json:"native"`
	Root   string `json:"root"`
}

// VolumeDescriptor is the public discovery projection. Provider configuration,
// including Root, stays native. Actual seek/atomic capabilities are negotiated
// when the native session opens; Writable is an authorization upper bound.
type VolumeDescriptor struct {
	Native   string `json:"native"`
	Writable bool   `json:"writable"`
}

const volumeObjectPattern = `^(\.|[A-Za-z_][A-Za-z0-9_]{0,63}(\.[A-Za-z_][A-Za-z0-9_]{0,63}){0,8})$`

var volumeObjectRE = regexp.MustCompile(volumeObjectPattern)
var reservedVolumeRoots = []string{
	"categories", "id", "type", "name", "description", "help", "functions",
	"properties", "account", "scopes", "hub_publication_id", "service_name",
	"status", "error", "http_status", "namespaces", "sharing", "volumes",
}
var reservedVolumeMembers = []string{"help", "functions", "namespaces"}

func ValidVolumeObjectPath(name string) bool {
	if name == "." {
		return true
	}
	if !volumeObjectRE.MatchString(name) {
		return false
	}
	parts := strings.Split(name, ".")
	if slices.Contains(reservedVolumeRoots, parts[0]) {
		return false
	}
	for _, part := range parts[1:] {
		if slices.Contains(reservedVolumeMembers, part) {
			return false
		}
	}
	return true
}

func validVolumeRoot(root string) bool {
	if root == "." {
		return true
	}
	if root == "" || len(root) > 4096 || !utf8.ValidString(root) || strings.HasPrefix(root, "/") || path.Clean(root) != root || strings.Contains(root, "\\") || strings.Contains(root, "{{") || strings.Contains(root, "}}") || strings.ContainsFunc(root, unicode.IsControl) {
		return false
	}
	for _, component := range strings.Split(root, "/") {
		if component == ".." || len(component) > 255 {
			return false
		}
	}
	return true
}

// StorageProtocol reports whether a protocol serves native volumes rather than a sandbox global.
func StorageProtocol(protocol string) bool {
	switch protocol {
	case "sftp", "ftp", "smb", "nfs", "filesystem":
		return true
	}
	return false
}

// StorageProxy selects the sole active volume transport. Unrelated HTTP rules
// may serve other connector features, but cannot create or widen a volume.
func StorageProxy(resolved *Resolved) *Proxy {
	if resolved == nil {
		return nil
	}
	var selected *Proxy
	for i := range resolved.Proxy {
		if !StorageProtocol(resolved.Proxy[i].Match.Protocol) {
			continue
		}
		if selected != nil {
			return nil
		}
		selected = &resolved.Proxy[i]
	}
	return selected
}

func (m *Manifest) validateVolumes() error {
	if len(m.Volumes) > MaxVolumes {
		return fmt.Errorf("volumes: at most %d native bindings are allowed", MaxVolumes)
	}
	for name, volume := range m.Volumes {
		if !ValidVolumeObjectPath(name) {
			return fmt.Errorf("volumes.%s: invalid object path", name)
		}
		if volume.Native != "storage" {
			return fmt.Errorf("volumes.%s.native: storage required", name)
		}
		if !validVolumeRoot(volume.Root) {
			return fmt.Errorf("volumes.%s.root: canonical relative root required", name)
		}
		found := false
		for _, proxy := range m.Proxy {
			if !StorageProtocol(proxy.Match.Protocol) {
				continue
			}
			found = true
			if proxy.Match.Protocol == "smb" && volume.Root != "." {
				for _, component := range strings.Split(volume.Root, "/") {
					if !ValidSMBComponent(component) {
						return fmt.Errorf("volumes.%s.root: invalid SMB component", name)
					}
				}
			}
		}
		if !found {
			return fmt.Errorf("volumes.%s: native storage proxy required", name)
		}
	}
	return nil
}

// StorageWrites includes both configured permissions and transport capability.
func (m *Manifest) StorageWrites(resolved *Resolved) bool {
	access, err := m.storageAccess(resolved)
	return err == nil && access.Writable
}

// AvailableVolumes derives discovery solely from trusted native resolution. It
// does not inspect or execute connector exports, and grants no additional access.
// Each binding narrows the storage rule's permissions and native capabilities.
func (m *Manifest) AvailableVolumes(resolved *Resolved) map[string]VolumeDescriptor {
	volumes := map[string]VolumeDescriptor{}
	if StorageProxy(resolved) == nil {
		return volumes
	}
	access, err := m.storageAccess(resolved)
	if err != nil {
		return volumes
	}
	for name, binding := range m.Volumes {
		volumes[name] = VolumeDescriptor{Native: binding.Native, Writable: access.ForRoot(binding.Root).Writable}
	}
	return volumes
}
