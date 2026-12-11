package manifest

import (
	"errors"
	"fmt"
	"path"
	"strings"
	"unicode"
	"unicode/utf8"
)

// FTPConnection uses mandatory certificate-verified TLS on control and data
// channels. Mode is starttls (explicit FTPS) or tls (implicit FTPS).
type FTPConnection struct {
	Host     string `json:"host"`
	Port     any    `json:"port,omitempty"`
	Root     string `json:"root"`
	User     string `json:"user"`
	Password string `json:"password"`
	Mode     string `json:"mode,omitempty"`
	CA       string `json:"ca,omitempty"`
}

// SMBConnection names one share. Native SMB requires authenticated encryption;
// there is no downgrade or cross-server referral setting.
type SMBConnection struct {
	Host     string `json:"host"`
	Port     any    `json:"port,omitempty"`
	Root     string `json:"root"`
	User     string `json:"user"`
	Password string `json:"password"`
	Share    string `json:"share"`
	Domain   string `json:"domain,omitempty"`
}

type ResolvedStorage struct {
	Protocol, Host, Root, User, Password, Mode, CA, Share, Domain string
	Port                                                          int
}

func validStorageRoot(value string) bool {
	return strings.HasPrefix(value, "/") && path.Clean(value) == value && len(value) <= 4096 && !strings.Contains(value, "\\") && !strings.ContainsFunc(value, unicode.IsControl)
}

func validStorageUser(value string) bool {
	return value != "" && len(value) <= 4096 && !strings.ContainsFunc(value, unicode.IsControl)
}

func (m *Manifest) validateStorageTarget(host, root, user, password string, port any, recipient []string, used map[string]bool) error {
	if host == "" || root == "" || user == "" || password == "" {
		return fmt.Errorf("storage host, root, user and password are required")
	}
	for mode, values := range map[string][]string{"destination": {host, root}, "user": {user}, "password": {password}} {
		for _, value := range values {
			if err := m.template(value, mode, used); err != nil {
				return err
			}
		}
	}
	if !templated(host) && !ValidHost(host) || !templated(root) && !validStorageRoot(root) || !templated(user) && !validStorageUser(user) {
		return fmt.Errorf("invalid storage host, root or user")
	}
	if err := m.validateNativePort(port, used); err != nil {
		return err
	}
	recipient = append(recipient, host)
	if value, ok := port.(string); ok {
		recipient = append(recipient, value)
	}
	return m.publisherRecipient([]string{user, password}, recipient)
}

func (m *Manifest) validateFTP(c FTPConnection, used map[string]bool) error {
	if err := m.template(c.Mode, "public", used); err != nil {
		return err
	}
	if !templated(c.Mode) && c.Mode != "" && c.Mode != "starttls" && c.Mode != "tls" {
		return fmt.Errorf("FTP mode must be starttls or tls")
	}
	// Reuse the native certificate-authority validation without adding a TLS
	// mode switch which could disable peer verification.
	if err := m.validateTLS(TLS{Mode: "verify-full", CA: c.CA}, used); err != nil {
		return err
	}
	return m.validateStorageTarget(c.Host, c.Root, c.User, c.Password, c.Port, []string{c.Mode, c.CA}, used)
}

// ValidSMBComponent rejects Windows path aliases, device names and alternate
// streams. Both manifest targets and the native request boundary use it.
func ValidSMBComponent(value string) bool {
	if value == "" || value == "." || value == ".." || len(value) > 255 || !utf8.ValidString(value) || strings.ContainsAny(value, `/\:*?"<>|`) || strings.ContainsFunc(value, unicode.IsControl) || strings.HasSuffix(value, ".") || strings.HasSuffix(value, " ") {
		return false
	}
	base, _, _ := strings.Cut(strings.ToUpper(value), ".")
	switch base {
	case "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$":
		return false
	}
	if strings.HasPrefix(base, "COM") || strings.HasPrefix(base, "LPT") {
		suffix := base[3:]
		if len([]rune(suffix)) == 1 && strings.Contains("123456789¹²³", suffix) {
			return false
		}
	}
	return true
}

func ValidSMBDomain(value string) bool {
	return len(value) <= 255 && utf8.ValidString(value) && !strings.ContainsFunc(value, unicode.IsControl) && !strings.ContainsAny(value, `/\:`)
}

// ValidSMBShare excludes the inter-process communication share: this transport
// exposes filesystem operations, never named pipes.
func ValidSMBShare(value string) bool {
	return ValidSMBComponent(value) && !strings.EqualFold(value, "IPC$")
}

func validStorageSMBRoot(value string) bool {
	if !validStorageRoot(value) {
		return false
	}
	if value == "/" {
		return true
	}
	for _, component := range strings.Split(strings.TrimPrefix(value, "/"), "/") {
		if !ValidSMBComponent(component) {
			return false
		}
	}
	return true
}

func (m *Manifest) validateSMB(c SMBConnection, used map[string]bool) error {
	for _, value := range []string{c.Share, c.Domain} {
		if err := m.template(value, "destination", used); err != nil {
			return err
		}
	}
	if !templated(c.Share) && !ValidSMBShare(c.Share) || !templated(c.Domain) && !ValidSMBDomain(c.Domain) {
		return fmt.Errorf("invalid SMB share or domain")
	}
	if !templated(c.Root) && !validStorageSMBRoot(c.Root) {
		return fmt.Errorf("invalid SMB root")
	}
	return m.validateStorageTarget(c.Host, c.Root, c.User, c.Password, c.Port, []string{c.Share, c.Domain}, used)
}

// ResolveStorage resolves FTPS and SMB settings only on the trusted host. Secret
// values are never included in PublicConfig or returned by discovery.
func (p Proxy) ResolveStorage(c Context) (ResolvedStorage, error) {
	out := ResolvedStorage{Protocol: p.Match.Protocol}
	var host, root, user, password string
	var port any
	type field struct {
		input    string
		out      *string
		optional bool
	}
	fields := []field{}
	switch p.Match.Protocol {
	case "ftp":
		v := p.Action.FTP
		if v == nil {
			return out, fmt.Errorf("FTP unavailable")
		}
		host, root, user, password, port = v.Host, v.Root, v.User, v.Password, v.Port
		fields = append(fields, field{v.Mode, &out.Mode, true}, field{v.CA, &out.CA, true})
	case "smb":
		v := p.Action.SMB
		if v == nil {
			return out, fmt.Errorf("SMB unavailable")
		}
		host, root, user, password, port = v.Host, v.Root, v.User, v.Password, v.Port
		fields = append(fields, field{v.Share, &out.Share, false}, field{v.Domain, &out.Domain, true})
	default:
		return out, fmt.Errorf("storage transport unavailable")
	}
	fields = append(fields, field{host, &out.Host, false}, field{root, &out.Root, false}, field{user, &out.User, false}, field{password, &out.Password, false})
	for _, field := range fields {
		value, err := RenderString(field.input, c)
		if field.optional && errors.Is(err, errUnresolved) {
			continue
		}
		if err != nil {
			return out, err
		}
		*field.out = value
	}
	if !ValidHost(out.Host) || !validStorageRoot(out.Root) || !validStorageUser(out.User) || out.Password == "" {
		return out, fmt.Errorf("invalid storage host, root, user or password")
	}
	defaultPort := 445
	if p.Match.Protocol == "ftp" {
		if out.Mode == "" {
			out.Mode = "starttls"
		}
		if out.Mode != "starttls" && out.Mode != "tls" {
			return out, fmt.Errorf("FTP mode must be starttls or tls")
		}
		defaultPort = 21
		if out.Mode == "tls" {
			defaultPort = 990
		}
		if out.CA != "" {
			if _, err := ParseCertificates(out.CA); err != nil {
				return out, err
			}
		}
	} else if !ValidSMBShare(out.Share) || !ValidSMBDomain(out.Domain) || !validStorageSMBRoot(out.Root) {
		return out, fmt.Errorf("invalid SMB share, domain or root")
	}
	var err error
	out.Port, err = resolvePort(port, c, defaultPort)
	return out, err
}
