package manifest

import "fmt"

// FilesystemConnection runs a private connector module behind Houston's path,
// transfer and publication boundaries. HTTP authority is declared separately.
type FilesystemConnection struct {
	Module string `json:"module"`
	Root   string `json:"root"`
}

func (m *Manifest) validateFilesystem(c FilesystemConnection, used map[string]bool) error {
	if !BundlePath(c.Module) || c.Root == "" {
		return fmt.Errorf("filesystem requires a module path and root")
	}
	for _, entry := range m.Files {
		if entry == c.Module {
			return fmt.Errorf("filesystem module must not be a public entrypoint")
		}
	}
	if err := m.template(c.Root, "destination", used); err != nil {
		return err
	}
	if !templated(c.Root) && !validStorageRoot(c.Root) {
		return fmt.Errorf("invalid filesystem root")
	}
	return nil
}

func (p Proxy) ResolveFilesystem(ctx Context) (FilesystemConnection, error) {
	if p.Match.Protocol != "filesystem" || p.Action.Filesystem == nil {
		return FilesystemConnection{}, fmt.Errorf("filesystem unavailable")
	}
	out := *p.Action.Filesystem
	root, err := RenderString(out.Root, ctx)
	if err != nil || !BundlePath(out.Module) || !validStorageRoot(root) {
		return out, fmt.Errorf("invalid filesystem target")
	}
	out.Root = root
	return out, nil
}

// ForScope makes a private execution's HTTP rules available to the ordinary
// transport matcher. Unfiltered rules cannot use filesystem-only authority.
func (rules ProxyRules) ForScope(scope string) ProxyRules {
	if scope != "" && scope != "connector" && scope != "filesystem" {
		return nil
	}
	if scope == "connector" {
		scope = ""
	}
	var selected ProxyRules
	for _, rule := range rules {
		if rule.Scope == scope {
			rule.Scope = ""
			selected = append(selected, rule)
		}
	}
	return selected
}
