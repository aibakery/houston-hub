package manifest

import (
	"fmt"
	"strings"
	"unicode"
	"unicode/utf8"
)

// CloudConnection keeps the provider credential in the trusted transport.
// Provider origins are compiled into Houston, never supplied by a connection.
type CloudConnection struct {
	Provider string `json:"provider"`
	Token    string `json:"token"`
	Root     string `json:"root"`
	Drive    string `json:"drive,omitempty"`
}

func ValidCloudProvider(provider string) bool {
	switch provider {
	case "dropbox", "onedrive", "gdrive", "flashdrive":
		return true
	}
	return false
}

func (m *Manifest) validateCloud(c CloudConnection, used map[string]bool) error {
	if !ValidCloudProvider(c.Provider) || c.Token == "" || c.Root == "" || c.Provider == "flashdrive" && c.Drive == "" {
		return fmt.Errorf("invalid cloud provider, token, root or drive")
	}
	if err := m.template(c.Token, "header", used); err != nil {
		return err
	}
	parts, err := parseTemplate(c.Token)
	if err != nil || len(parts) != 1 || len(parts[0].refs) != 1 {
		return fmt.Errorf("cloud token requires one exact secret reference")
	}
	ref := parts[0].refs[0]
	field, err := m.reference(ref)
	_, managed := m.oauthMethod(ref)
	if err != nil || field.Type != "secret" || managed && !strings.HasSuffix(ref, ".access_token") {
		return fmt.Errorf("cloud token requires a secret or OAuth access token")
	}
	for _, v := range []string{c.Root, c.Drive} {
		if err := m.template(v, "destination", used); err != nil {
			return err
		}
	}
	if !templated(c.Root) && !validStorageRoot(c.Root) {
		return fmt.Errorf("invalid cloud root")
	}
	return nil
}

func (p Proxy) ResolveCloud(ctx Context) (CloudConnection, error) {
	if p.Match.Protocol != "cloud" || p.Action.Cloud == nil {
		return CloudConnection{}, fmt.Errorf("cloud unavailable")
	}
	out := *p.Action.Cloud
	for _, field := range []*string{&out.Token, &out.Root, &out.Drive} {
		value, err := RenderString(*field, ctx)
		if err != nil {
			return out, err
		}
		*field = value
	}
	if !ValidCloudProvider(out.Provider) || !validStorageRoot(out.Root) || out.Token == "" || len(out.Token) > 1<<20 || !ValidHeaderValue(out.Token) || strings.ContainsAny(out.Token, "\r\n") || len(out.Drive) > 1024 || !utf8.ValidString(out.Drive) || strings.ContainsFunc(out.Drive, unicode.IsControl) || strings.ContainsAny(out.Drive, "/\\") || out.Drive == "." || out.Drive == ".." || out.Provider == "flashdrive" && out.Drive == "" {
		return out, fmt.Errorf("invalid cloud target")
	}
	return out, nil
}
