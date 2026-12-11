package manifest

import (
	"errors"
	"fmt"
	"strings"
)

// SFTPConnection describes a native SSH file transport. Credentials are secret
// references resolved by the host, never connector-visible configuration.
type SFTPConnection struct {
	Host          string `json:"host"`
	Port          any    `json:"port,omitempty"`
	Root          string `json:"root"`
	User          string `json:"user"`
	Password      string `json:"password,omitempty"`
	PrivateKey    string `json:"private_key,omitempty"`
	KeyPassphrase string `json:"key_passphrase,omitempty"`
	HostKey       string `json:"host_key"`
}

type ResolvedSFTP struct {
	Host, Root, User, Password, PrivateKey, KeyPassphrase, HostKey string
	Port                                                           int
}

func (m *Manifest) validateSFTP(c SFTPConnection, used map[string]bool) error {
	if c.Host == "" || c.Root == "" || c.User == "" || strings.TrimSpace(c.HostKey) == "" {
		return fmt.Errorf("SFTP host, root, user and host_key are required")
	}
	if c.Password == "" && c.PrivateKey == "" {
		return fmt.Errorf("SFTP requires a password or private_key reference")
	}
	if c.KeyPassphrase != "" && c.PrivateKey == "" {
		return fmt.Errorf("SFTP key_passphrase requires private_key")
	}
	for mode, values := range map[string][]string{
		"destination": {c.Host, c.Root, c.HostKey}, "user": {c.User},
		"password": {c.Password, c.PrivateKey, c.KeyPassphrase},
	} {
		for _, value := range values {
			if err := m.template(value, mode, used); err != nil {
				return err
			}
		}
	}
	if !templated(c.Host) && !ValidHost(c.Host) {
		return fmt.Errorf("invalid SFTP host")
	}
	if !templated(c.Root) && !validStorageRoot(c.Root) {
		return fmt.Errorf("SFTP root must be a canonical absolute path")
	}
	if !templated(c.User) && !validStorageUser(c.User) {
		return fmt.Errorf("invalid SFTP user")
	}
	if err := m.validateNativePort(c.Port, used); err != nil {
		return err
	}
	destinations := []string{c.Host, c.HostKey}
	if port, ok := c.Port.(string); ok {
		destinations = append(destinations, port)
	}
	return m.publisherRecipient([]string{c.User, c.Password, c.PrivateKey, c.KeyPassphrase}, destinations)
}

// ResolveSFTP renders one server-private target. Missing optional credential
// fields are empty; failed field prerequisites are preserved, not defaulted.
// The native adapter validates the SSH key encoding before dialing.
func (p Proxy) ResolveSFTP(c Context) (ResolvedSFTP, error) {
	var out ResolvedSFTP
	v := p.Action.SFTP
	if p.Match.Protocol != "sftp" || v == nil {
		return out, fmt.Errorf("SFTP unavailable")
	}
	for _, field := range []struct {
		input    string
		output   *string
		optional bool
	}{
		{v.Host, &out.Host, false}, {v.Root, &out.Root, false},
		{v.User, &out.User, false}, {v.HostKey, &out.HostKey, false},
		{v.Password, &out.Password, true}, {v.PrivateKey, &out.PrivateKey, true},
		{v.KeyPassphrase, &out.KeyPassphrase, true},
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
	if !ValidHost(out.Host) || !validStorageRoot(out.Root) || !validStorageUser(out.User) || strings.TrimSpace(out.HostKey) == "" {
		return out, fmt.Errorf("invalid SFTP host, root, user or host_key")
	}
	if (out.Password == "") == (out.PrivateKey == "") || out.KeyPassphrase != "" && out.PrivateKey == "" {
		return out, fmt.Errorf("SFTP requires exactly one password or private_key; key_passphrase requires private_key")
	}
	var err error
	out.Port, err = resolvePort(v.Port, c, 22)
	return out, err
}
