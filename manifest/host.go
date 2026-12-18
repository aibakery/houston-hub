// Host-format fields and the private_networks flag: the syntax of a host value
// and the conditions under which a connector can reach a private network.
package manifest

import (
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"net"
	"slices"
	"strconv"
	"strings"
)

// FormatHost marks a single-line string field holding a host name or IP
// address, optionally followed by :port.
const FormatHost = "host"

// Host value errors, one per cause a person can fix. Houston translates them.
var (
	ErrHostEmpty        = errors.New("host is empty")
	ErrHostScheme       = errors.New("host must not include a scheme such as https://")
	ErrHostUserInfo     = errors.New("host must not include a user name or password")
	ErrHostPath         = errors.New("host must not include a path, query or fragment")
	ErrHostPort         = errors.New("host must not include a port")
	ErrHostInvalidPort  = errors.New("port must be a number from 1 to 65535")
	ErrHostIPv6Brackets = errors.New("an IPv6 address must be written in brackets, as in [fd7a::1]")
	ErrHostInvalidName  = errors.New("host must be a host name or an IP address")
)

// CheckHost checks a host-format value as a person enters it: a host name, an
// IPv4 address or an IPv6 address. When allowPort is set (a host used only as
// an HTTP match host) the value may end with :port, and an IPv6 address is
// written in brackets, as in [fd7a::1]:8443; otherwise IPv6 is written bare.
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
		if !closed || !strings.Contains(address, ":") || net.ParseIP(address) == nil || suffix != "" && !hasPort {
			return ErrHostInvalidName
		}
		if !allowPort && !hasPort {
			return ErrHostInvalidName
		}
		host = address
	} else if strings.Count(value, ":") > 1 {
		if allowPort {
			return ErrHostIPv6Brackets
		}
	} else if strings.Contains(value, ":") {
		host, port, hasPort = strings.Cut(value, ":")
	}
	if !ValidHost(host) || net.ParseIP(host) == nil && numericLabel(host) {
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

func numericLabel(host string) bool {
	labels := strings.Split(strings.TrimSuffix(host, "."), ".")
	return strings.Trim(labels[len(labels)-1], "0123456789") == ""
}

// HostAcceptsPort reports whether a host-format field's value may end with
// :port. ref names the field, such as config.host. A field that any non-HTTP
// rule uses (a database, IMAP or storage server) takes its port from that rule,
// so only fields used by HTTP rules alone, where match.host is always a whole
// reference, accept one.
func (m *Manifest) HostAcceptsPort(ref string) bool {
	for _, rule := range m.Proxy {
		if rule.Match.Protocol == "http" {
			continue
		}
		data, err := json.Marshal(rule)
		var tree any
		if err != nil || json.Unmarshal(data, &tree) != nil {
			return false
		}
		used := false
		eachString(tree, func(s string) {
			refs, err := TemplateReferences(s)
			used = used || err == nil && slices.Contains(refs, ref)
		})
		if used {
			return false
		}
	}
	return true
}

func eachString(v any, f func(string)) {
	switch v := v.(type) {
	case string:
		f(v)
	case []any:
		for _, item := range v {
			eachString(item, f)
		}
	case map[string]any:
		for _, item := range v {
			eachString(item, f)
		}
	}
}

// wholeReference returns the one reference s consists of, such as config.host
// for {{ config.host }}.
func wholeReference(s string) (string, bool) {
	parts, err := parseTemplate(s)
	if err != nil || len(parts) != 1 || len(parts[0].refs) != 1 {
		return "", false
	}
	return parts[0].refs[0], true
}

// checkHostDefault checks a host-format field's default as a person's entry.
func (m *Manifest) checkHostDefault(f Field, ref string) error {
	if f.Format != FormatHost || f.Default == nil {
		return nil
	}
	value, _ := f.Default.(string)
	if err := CheckHost(value, m.HostAcceptsPort(ref)); err != nil {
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
var privateNetworkProtocols = []string{"postgres", "mysql", "clickhouse", "redis", "sftp", "ftp", "smb", "nfs", "http"}

// validatePrivateNetworks accepts the private_networks flag only for a
// connector whose rules reach a required, unconditional host-format config
// field over supported protocols, and whose sign-in never finishes in a
// browser callback.
func (m *Manifest) validatePrivateNetworks() error {
	if !m.PrivateNetworks {
		return nil
	}
	if !slices.ContainsFunc(slices.Collect(maps.Values(m.Config)), func(f Field) bool { return f.Format == FormatHost }) {
		return fmt.Errorf("private_networks requires a config field with format host")
	}
	used := false
	for i, rule := range m.Proxy {
		if !slices.Contains(privateNetworkProtocols, rule.Match.Protocol) {
			return fmt.Errorf("private_networks: proxy[%d] uses protocol %s; private networks support %s", i, rule.Match.Protocol, strings.Join(privateNetworkProtocols, ", "))
		}
		used = used || slices.ContainsFunc(rule.Destinations(), func(d Destination) bool { return m.requiredHostReference(d.Host) })
	}
	if !used {
		return fmt.Errorf("private_networks requires a proxy rule whose host (match.host, or the host of its database or storage action) is exactly {{config.<field>}} for a required host-format field without if")
	}
	for name, method := range m.Auth {
		if method.RequiresAuthorization() {
			return fmt.Errorf("private_networks: auth.%s signs in through a browser callback (%s), which private networks do not support", name, method.Type)
		}
	}
	return nil
}

// requiredHostReference reports whether s is exactly one reference to a
// required, unconditional host-format config field, such as {{ config.host }}.
func (m *Manifest) requiredHostReference(s string) bool {
	ref, ok := wholeReference(s)
	name, config := strings.CutPrefix(ref, "config.")
	f := m.Config[name]
	return ok && config && f.Format == FormatHost && f.Required && f.If == ""
}

// Destination is a host template a rule connects to, with the port template
// that goes with it. Port is nil for an HTTP match host, which names its own.
type Destination struct {
	Host string
	Port any
}

// Destinations lists where a rule connects: each match.host, then the host and
// port of its native action (and of an IMAP rule's SMTP submission).
func (p Proxy) Destinations() []Destination {
	out := make([]Destination, 0, len(p.Match.Host)+1)
	for _, host := range p.Match.Host {
		out = append(out, Destination{Host: host})
	}
	a := p.Action
	switch {
	case a.Connection != nil:
		out = append(out, Destination{a.Connection.Host, a.Connection.Port})
		if a.SMTP != nil {
			out = append(out, Destination{a.SMTP.Connection.Host, a.SMTP.Connection.Port})
		}
	case a.SFTP != nil:
		out = append(out, Destination{a.SFTP.Host, a.SFTP.Port})
	case a.FTP != nil:
		out = append(out, Destination{a.FTP.Host, a.FTP.Port})
	case a.SMB != nil:
		out = append(out, Destination{a.SMB.Host, a.SMB.Port})
	case a.NFS != nil:
		out = append(out, Destination{a.NFS.Host, a.NFS.Port})
	}
	return out
}
