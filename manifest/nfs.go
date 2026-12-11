package manifest

import (
	"errors"
	"fmt"
)

// NFSConnection uses NFSv4 over mandatory mutually authenticated RPC-with-TLS.
// AUTH_SYS IDs are scoped by the server's certificate-to-export policy.
type NFSConnection struct {
	Host        string `json:"host"`
	Port        any    `json:"port,omitempty"`
	Root        string `json:"root"`
	UID         any    `json:"uid,omitempty"`
	GID         any    `json:"gid,omitempty"`
	CA          string `json:"ca,omitempty"`
	Certificate string `json:"certificate"`
	PrivateKey  string `json:"private_key"`
}

type ResolvedNFS struct {
	Host, Root, CA, Certificate, PrivateKey string
	Port                                    int
	UID, GID                                uint32
}

func (m *Manifest) validateNFS(n NFSConnection, used map[string]bool) error {
	if n.Host == "" || n.Root == "" || n.Certificate == "" || n.PrivateKey == "" {
		return fmt.Errorf("NFS host, root, certificate and private_key are required")
	}
	for mode, values := range map[string][]string{"destination": {n.Host, n.Root}, "password": {n.Certificate, n.PrivateKey}} {
		for _, value := range values {
			if err := m.template(value, mode, used); err != nil {
				return err
			}
		}
	}
	if !templated(n.Host) && !ValidHost(n.Host) || !templated(n.Root) && !validStorageRoot(n.Root) {
		return fmt.Errorf("invalid NFS host or root")
	}
	if err := m.validateNativePort(n.Port, used); err != nil {
		return err
	}
	if err := m.validateTLS(TLS{Mode: "verify-full", CA: n.CA}, used); err != nil {
		return err
	}
	for _, id := range []any{n.UID, n.GID} {
		if value, ok := id.(string); ok {
			if err := m.template(value, "public", used); err != nil {
				return err
			}
		} else if _, err := resolveNFSID(id, Context{}); err != nil {
			return err
		}
	}
	destination := []string{n.Host, n.CA}
	if value, ok := n.Port.(string); ok {
		destination = append(destination, value)
	}
	return m.publisherRecipient([]string{n.Certificate, n.PrivateKey}, destination)
}

func resolveNFSID(value any, c Context) (uint32, error) {
	if value == nil {
		return 65534, nil
	}
	if template, ok := value.(string); ok {
		var err error
		value, err = Render(template, c)
		if err != nil {
			return 0, err
		}
	}
	n, ok := integer(value)
	if !ok || n < 0 || n > 2147483647 {
		return 0, fmt.Errorf("NFS uid and gid must be integers from 0 to 2147483647")
	}
	return uint32(n), nil
}

func (p Proxy) ResolveNFS(c Context) (ResolvedNFS, error) {
	var out ResolvedNFS
	n := p.Action.NFS
	if p.Match.Protocol != "nfs" || n == nil {
		return out, fmt.Errorf("NFS unavailable")
	}
	for _, field := range []struct {
		input    string
		output   *string
		optional bool
	}{
		{n.Host, &out.Host, false}, {n.Root, &out.Root, false}, {n.CA, &out.CA, true},
		{n.Certificate, &out.Certificate, false}, {n.PrivateKey, &out.PrivateKey, false},
	} {
		value, err := RenderString(field.input, c)
		if field.optional && errors.Is(err, errUnresolved) {
			continue
		}
		if err != nil {
			return out, err
		}
		*field.output = value
	}
	if !ValidHost(out.Host) || !validStorageRoot(out.Root) || out.Certificate == "" || out.PrivateKey == "" {
		return out, fmt.Errorf("invalid NFS target")
	}
	if out.CA != "" {
		if _, err := ParseCertificates(out.CA); err != nil {
			return out, err
		}
	}
	var err error
	if out.UID, err = resolveNFSID(n.UID, c); err != nil {
		return out, err
	}
	if out.GID, err = resolveNFSID(n.GID, c); err != nil {
		return out, err
	}
	out.Port, err = resolvePort(n.Port, c, 2049)
	return out, err
}
