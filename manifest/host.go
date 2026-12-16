// Host-format fields and the private_networks flag: the syntax of a host value
// and the conditions under which a connector can reach a private network.
package manifest

import (
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
)

// FormatHost marks a single-line string field holding a host name or IP
// address, optionally followed by :port.
const FormatHost = "host"

// Host value errors, one per cause a person can fix. Houston translates them.
var (
	ErrHostEmpty       = errors.New("host is empty")
	ErrHostScheme      = errors.New("host must not include a scheme such as https://")
	ErrHostUserInfo    = errors.New("host must not include a user name or password")
	ErrHostPath        = errors.New("host must not include a path, query or fragment")
	ErrHostPort        = errors.New("host must not include a port; use the port setting")
	ErrHostInvalidPort = errors.New("port must be a number from 1 to 65535")
	ErrHostInvalidName = errors.New("host must be a host name or an IP address")
)

// CheckHost checks a host-format value as a person enters it: a host name, an
// IPv4 address or an IPv6 address, with an optional :port when allowPort is
// set. An IPv6 address with a port is written in brackets, as in [::1]:5432.
// Saved values are never checked again, so ValidateValue does not call it.
func CheckHost(value string, allowPort bool) error {
	switch {
	case value == "":
		return ErrHostEmpty
	case strings.Contains(value, "://"):
		return ErrHostScheme
	case strings.Contains(value, "@"):
		return ErrHostUserInfo
	case strings.ContainsAny(value, "/?#"):
		return ErrHostPath
	}
	host, port, hasPort := value, "", false
	if rest, bracketed := strings.CutPrefix(value, "["); bracketed {
		address, suffix, closed := strings.Cut(rest, "]")
		port, hasPort = strings.CutPrefix(suffix, ":")
		if !closed || !hasPort || !strings.Contains(address, ":") {
			return ErrHostInvalidName
		}
		host = address
	} else if strings.Count(value, ":") == 1 {
		host, port, hasPort = strings.Cut(value, ":")
	}
	if !ValidHost(host) {
		return ErrHostInvalidName
	}
	if !hasPort {
		return nil
	}
	if !allowPort {
		return ErrHostPort
	}
	n, err := strconv.Atoi(port)
	if err != nil || n < 1 || n > 65535 || port != strconv.Itoa(n) {
		return ErrHostInvalidPort
	}
	return nil
}

// HostAcceptsPort reports whether a host-format field's value may end with
// :port. ref names the field, such as config.host. A host that a native rule
// (a database, IMAP or storage server) connects to takes its port from the
// rule, so only fields used solely as HTTP hosts accept one.
func (m *Manifest) HostAcceptsPort(ref string) bool {
	for _, rule := range m.Proxy {
		for _, host := range rule.nativeHosts() {
			if refs, err := TemplateReferences(host); err == nil && slices.Contains(refs, ref) {
				return false
			}
		}
	}
	return true
}

func (p Proxy) nativeHosts() []string {
	var hosts []string
	a := p.Action
	if a.Connection != nil {
		hosts = append(hosts, a.Connection.Host)
	}
	if a.SMTP != nil {
		hosts = append(hosts, a.SMTP.Connection.Host)
	}
	if a.SFTP != nil {
		hosts = append(hosts, a.SFTP.Host)
	}
	if a.FTP != nil {
		hosts = append(hosts, a.FTP.Host)
	}
	if a.SMB != nil {
		hosts = append(hosts, a.SMB.Host)
	}
	if a.NFS != nil {
		hosts = append(hosts, a.NFS.Host)
	}
	return hosts
}

// checkHostDefault checks a host-format field's default as a person's entry.
func checkHostDefault(f Field, allowPort bool) error {
	if f.Format != FormatHost || f.Default == nil {
		return nil
	}
	value, _ := f.Default.(string)
	if err := CheckHost(value, allowPort); err != nil {
		return fmt.Errorf("invalid default: %w", err)
	}
	return nil
}

// formatFits reports whether a string format suits a field's shape: json and
// pem need a multiline string, host a single-line plain one without options.
func formatFits(format, typ string, multiline, options bool, display string) bool {
	if !slices.Contains(formats, format) || typ != "string" {
		return false
	}
	if format == FormatHost {
		return !multiline && !options && display != "masked"
	}
	return multiline
}

var errFormat = errors.New("format must be json or pem on a multiline string, or host on a single-line plain string without options")

// privateNetworkProtocols are the rule protocols Houston can carry through a
// private network.
var privateNetworkProtocols = []string{"postgres", "mysql", "clickhouse", "redis", "http"}

// validatePrivateNetworks accepts the private_networks flag only for a
// connector whose rules reach a host-format config field over supported
// protocols, and whose sign-in never finishes in a browser callback.
func (m *Manifest) validatePrivateNetworks() error {
	if !m.PrivateNetworks {
		return nil
	}
	hostField := false
	for _, f := range m.Config {
		hostField = hostField || f.Format == FormatHost
	}
	if !hostField {
		return fmt.Errorf("private_networks requires a config field with format host")
	}
	used := false
	for i, rule := range m.Proxy {
		if !slices.Contains(privateNetworkProtocols, rule.Match.Protocol) {
			return fmt.Errorf("private_networks: proxy[%d] uses protocol %s; private networks support %s", i, rule.Match.Protocol, strings.Join(privateNetworkProtocols, ", "))
		}
		hosts := rule.Match.Host
		if rule.Action.Connection != nil {
			hosts = append(slices.Clone(hosts), rule.Action.Connection.Host)
		}
		used = used || slices.ContainsFunc(hosts, m.hostFieldReference)
	}
	if !used {
		return fmt.Errorf("private_networks requires a proxy rule whose match.host or action.connection.host is exactly {{config.<field>}} for a host-format field")
	}
	for name, method := range m.Auth {
		if method.RequiresAuthorization() {
			return fmt.Errorf("private_networks: auth.%s signs in through a browser callback (%s), which private networks do not support", name, method.Type)
		}
	}
	return nil
}

// hostFieldReference reports whether s is exactly one reference to a
// host-format config field, such as {{ config.host }}.
func (m *Manifest) hostFieldReference(s string) bool {
	parts, err := parseTemplate(s)
	if err != nil || len(parts) != 1 || len(parts[0].refs) != 1 {
		return false
	}
	name, config := strings.CutPrefix(parts[0].refs[0], "config.")
	return config && m.Config[name].Format == FormatHost
}
