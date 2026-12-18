package manifest

import (
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

var headerRE = regexp.MustCompile("^[!#$%&'*+.^_`|~0-9A-Za-z-]+$")
var ownedHeaders = map[string]bool{"host": true, "content-length": true, "transfer-encoding": true, "connection": true, "keep-alive": true, "te": true, "trailer": true, "upgrade": true, "proxy-authorization": true, "proxy-authenticate": true}
var httpMethods = []string{"GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"}

// webDAVMethods reach only rules that list them, so a rule without a method filter never forwards them.
var webDAVMethods = []string{"PROPFIND", "REPORT", "MKCALENDAR"}
var allMethods = slices.Concat(httpMethods, webDAVMethods)

func ValidHeaderValue(s string) bool {
	for _, r := range s {
		if r == 127 || (r < 32 && r != '\t') {
			return false
		}
	}
	return true
}

// ValidateTokenHeaders accepts literal provider metadata for both OAuth token
// exchanges and refreshes. Authentication and framing remain transport-owned.
func ValidateTokenHeaders(headers map[string]string) error {
	seen := map[string]bool{}
	for name, value := range headers {
		key := strings.ToLower(name)
		if !mutableHeader(name) || key == "authorization" || key == "content-type" || seen[key] {
			return fmt.Errorf("invalid, reserved or duplicate OAuth token header %s", name)
		}
		if !ValidHeaderValue(value) || strings.Contains(value, "{{") {
			return fmt.Errorf("OAuth token headers require literal header values")
		}
		seen[key] = true
	}
	return nil
}
func (m *Manifest) validateHeaders(headers map[string]HeaderValue, used map[string]bool) error {
	seen := map[string]bool{}
	for k, h := range headers {
		n := strings.ToLower(k)
		if !mutableHeader(k) || seen[n] {
			return fmt.Errorf("invalid, reserved or duplicate header %s", k)
		}
		seen[n] = true
		if !ValidHeaderValue(h.Value) {
			return fmt.Errorf("invalid header control character")
		}
		if e := m.validatePredicate(h.If, "header", used); e != nil {
			return e
		}
		if e := m.template(h.Value, "header", used); e != nil {
			return e
		}
	}
	return nil
}
func (m *Manifest) validateRecipe(h map[string]HeaderValue, b *BasicAuth, used map[string]bool) error {
	if e := m.validateHeaders(h, used); e != nil {
		return e
	}
	if b.Enabled() {
		for k := range h {
			if strings.EqualFold(k, "Authorization") {
				return fmt.Errorf("Basic conflicts with Authorization")
			}
		}
		if e := m.template(b.Username, "header", used); e != nil {
			return e
		}
		if !strings.Contains(b.Username, "{{") && strings.Contains(b.Username, ":") {
			return fmt.Errorf("Basic username contains colon")
		}
		if e := m.template(b.Password, "password", used); e != nil {
			return e
		}
	}
	return nil
}
func NormalizeOrigin(s string) (string, error) {
	if e := HTTPSURL(s, false); e != nil {
		return "", e
	}
	u, e := url.Parse(s)
	if e != nil || u.Path != "" || u.RawPath != "" {
		return "", fmt.Errorf("origin must not have a path")
	}
	host := strings.ToLower(u.Hostname())
	if !ValidHost(host) {
		return "", fmt.Errorf("invalid origin hostname")
	}
	port := u.Port()
	if port != "" {
		n, e := strconv.Atoi(port)
		if e != nil || n < 1 || n > 65535 {
			return "", fmt.Errorf("invalid origin port")
		}
	}
	if strings.Contains(host, ":") {
		host = "[" + host + "]"
	}
	if port != "" && port != "443" {
		host = net.JoinHostPort(u.Hostname(), port)
		host = strings.ToLower(host)
	}
	return "https://" + host, nil
}

// Origin patterns allow one leading wildcard label; request origins stay literal.
func normalizeOriginPattern(s string) (string, error) {
	if strings.Contains(s, "://") {
		return "", fmt.Errorf("host pattern must not contain a scheme")
	}
	s = "https://" + s
	const prefix = "https://*."
	if !strings.HasPrefix(s, prefix) {
		return NormalizeOrigin(s)
	}
	origin, err := NormalizeOrigin("https://" + strings.TrimPrefix(s, prefix))
	if err != nil {
		return "", err
	}
	u, _ := url.Parse(origin)
	if net.ParseIP(u.Hostname()) != nil {
		return "", fmt.Errorf("origin wildcard requires a DNS hostname")
	}
	return prefix + strings.TrimPrefix(origin, "https://"), nil
}
func ValidatePathPattern(s string) error {
	if !strings.HasPrefix(s, "/") || strings.ContainsAny(s, "?#\\%\x00") || strings.Contains(s, "//") {
		return fmt.Errorf("invalid path pattern")
	}
	for i, part := range strings.Split(s, "/")[1:] {
		if part == "." || part == ".." {
			return fmt.Errorf("dot segment forbidden")
		}
		if part == "*" && i == len(strings.Split(s, "/"))-2 {
			continue
		}
		if pathParameterRE.MatchString(part) {
			continue
		}
		if strings.ContainsAny(part, "*{}") {
			return fmt.Errorf("invalid path placeholder/wildcard")
		}
	}
	return nil
}

// validatePath accepts whole segments naming one OAuth fact, rendered per connection by RenderPaths.
func (m *Manifest) validatePath(pattern string, used map[string]bool) error {
	parts := strings.Split(pattern, "/")
	for i, part := range parts {
		if templated(part) {
			if err := m.template(part, "path", used); err != nil {
				return err
			}
			parts[i] = "{fact}"
		}
	}
	return ValidatePathPattern(strings.Join(parts, "/"))
}

var pathParameterRE = regexp.MustCompile(`^\{([A-Za-z_][A-Za-z0-9_]*)\}(?::([A-Za-z][A-Za-z0-9]*))?$`)

// pathParameter parses a placeholder segment that ValidatePathPattern
// accepted: {name}, or {name}:verb for a custom method.
func pathParameter(part string) (name, verb string, ok bool) {
	end := strings.IndexByte(part, '}')
	if !strings.HasPrefix(part, "{") || end < 2 {
		return "", "", false
	}
	if rest := part[end+1:]; rest != "" {
		if verb, ok = strings.CutPrefix(rest, ":"); !ok || verb == "" {
			return "", "", false
		}
	}
	return part[1:end], verb, true
}

// parameterValue returns a placeholder's value from one escaped request
// segment. A {name}:verb part requires that literal, unescaped suffix, so an
// encoded colon never selects a verb, and refuses a dot-segment value, which
// RequestPath cannot see inside ..:verb. The value may contain a colon, plain or
// encoded, only when the rule lists name in colon_path_parameters or
// opaque_path_parameters, so a bare {id} never matches id:delete.
func (m ProxyMatch) parameterValue(name, verb, escaped string) (string, bool) {
	value := escaped
	if verb != "" {
		var ok bool
		if value, ok = strings.CutSuffix(escaped, ":"+verb); !ok {
			return "", false
		}
		if decoded, err := url.PathUnescape(value); err != nil || decoded == "." || decoded == ".." {
			return "", false
		}
	}
	if (strings.Contains(value, ":") || encodedColon(value)) && !slices.Contains(m.ColonPathParameters, name) && !slices.Contains(m.OpaquePathParameters, name) {
		return "", false
	}
	return value, value != ""
}

// encodedColon reports whether an escaped segment holds %3A in either case.
// Callers reject %25 in non-opaque segments first, so no deeper encoding can
// hide a colon.
func encodedColon(escaped string) bool {
	return strings.Contains(escaped, "%3a") || strings.Contains(escaped, "%3A")
}

// literalMatches compares a literal pattern segment with a decoded request
// segment. A literal with a colon, such as values:batchGet, needs that colon
// unescaped, so an encoded colon never selects a custom method.
func literalMatches(part, decoded, escaped string) bool {
	return part == decoded && (!strings.Contains(part, ":") || !encodedColon(escaped))
}

// pathMatches takes the request path as decoded and escaped segments, which
// align because encoded separators are rejected first. It never matches an
// unrendered template, even a request segment spelling it.
func (m ProxyMatch) pathMatches(pattern string, decoded, escaped []string) bool {
	if templated(pattern) {
		return false
	}
	parts := strings.Split(pattern, "/")
	for i := 0; i < len(parts) && i < len(decoded); i++ {
		if parts[i] == "*" {
			return true
		}
		if literalMatches(parts[i], decoded[i], escaped[i]) {
			continue
		}
		name, verb, ok := pathParameter(parts[i])
		if !ok {
			return false
		}
		if _, ok := m.parameterValue(name, verb, escaped[i]); !ok {
			return false
		}
	}
	return len(parts) == len(decoded)
}

// RequestPath rejects encoded separators and dot segments before route matching.
func RequestPath(u *url.URL) (string, error) {
	return requestPath(u.EscapedPath())
}

func requestPath(raw string) (string, error) {
	if raw == "" {
		raw = "/"
	}
	lower := strings.ToLower(raw)
	if strings.Contains(lower, "%2f") || strings.Contains(lower, "%5c") || strings.Contains(lower, "%25") {
		return "", fmt.Errorf("encoded path separator forbidden")
	}
	p, e := url.PathUnescape(raw)
	if e != nil || !strings.HasPrefix(p, "/") || strings.Contains(p, "\\") || strings.Contains(p, "//") {
		return "", fmt.Errorf("invalid request path")
	}
	for _, b := range []byte(p) {
		if b < 32 || b == 127 {
			return "", fmt.Errorf("path control characters forbidden")
		}
	}
	for _, s := range strings.Split(p, "/") {
		if s == "." || s == ".." {
			return "", fmt.Errorf("dot segments forbidden")
		}
	}
	return p, nil
}
func (m *Manifest) validateProxy(p Proxy, used map[string]bool) error {
	if p.Scope != "" && (p.Scope != "filesystem" || p.Match.Protocol != "http") {
		return fmt.Errorf("filesystem scope requires an HTTP rule")
	}
	if p.Scope == "filesystem" {
		found := false
		for _, candidate := range m.Proxy {
			found = found || candidate.Match.Protocol == "filesystem"
		}
		if !found {
			return fmt.Errorf("filesystem HTTP scope requires a filesystem adapter")
		}
	}
	if p.Action.Filesystem != nil && p.Match.Protocol != "filesystem" {
		return fmt.Errorf("filesystem settings require a filesystem rule")
	}
	if err := m.validateStorageAccess(p, used); err != nil {
		return err
	}
	if p.Action.FTP != nil && p.Match.Protocol != "ftp" || p.Action.SMB != nil && p.Match.Protocol != "smb" || p.Action.NFS != nil && p.Match.Protocol != "nfs" {
		return fmt.Errorf("storage settings must match the transport protocol")
	}
	if p.Action.SFTP != nil && p.Match.Protocol != "sftp" {
		return fmt.Errorf("SFTP settings require an SFTP rule")
	}
	if smtp := p.Action.SMTP; smtp != nil {
		if p.Match.Protocol != "imap" {
			return fmt.Errorf("SMTP submission requires an IMAP rule")
		}
		row, ok := m.AccessRow(m.nativeAccess(p))
		if !ok || row.Rank("send") < 0 {
			return fmt.Errorf("SMTP submission requires the rule's access row to have a send level")
		}
		if err := m.validatePredicate(smtp.If, "SMTP submission", used); err != nil {
			return err
		}
		if err := m.template(smtp.Mode, "public", used); err != nil {
			return err
		}
		if !templated(smtp.Mode) && smtp.Mode != "tls" && smtp.Mode != "starttls" {
			return fmt.Errorf("SMTP mode must be tls or starttls")
		}
		if err := m.validateProxy(Proxy{Match: ProxyMatch{Protocol: "imap"}, Action: ProxyAction{Connection: &smtp.Connection}}, used); err != nil {
			return fmt.Errorf("SMTP connection: %w", err)
		}
	}
	switch p.Match.Protocol {
	case "http":
		if len(p.Match.Host) == 0 || p.Action.Connection != nil {
			return fmt.Errorf("HTTP requires match.host and forbids action.connection")
		}
		seen := map[string]bool{}
		for _, host := range p.Match.Host {
			normalized := host
			var err error
			if templated(host) {
				err = m.template(host, "host", used) // Rendered per connection.
			} else {
				normalized, err = normalizeOriginPattern(host)
			}
			if err != nil {
				return err
			}
			if seen[normalized] {
				return fmt.Errorf("duplicate normalized host")
			}
			seen[normalized] = true
		}
		for field, values := range map[string][]string{"method": p.Match.Method, "path": p.Match.Path} {
			if values != nil && len(values) == 0 {
				return fmt.Errorf("match.%s must be nonempty", field)
			}
			seen := map[string]bool{}
			for _, value := range values {
				if seen[value] {
					return fmt.Errorf("duplicate match.%s", field)
				}
				seen[value] = true
				if field == "method" && !slices.Contains(allMethods, value) {
					return fmt.Errorf("invalid HTTP method")
				}
				if field == "path" {
					if err := m.validatePath(value, used); err != nil {
						return err
					}
				}
			}
		}
		if err := validateHeaderFilters(p.Match.Header); err != nil {
			return err
		}
		if names := p.Match.OpaquePathParameters; names != nil {
			if p.Action.Rewrite != nil {
				return fmt.Errorf("opaque_path_parameters requires explicit paths without rewrite")
			}
			if err := p.Match.validatePathParameters("opaque_path_parameters", names, true); err != nil {
				return err
			}
		}
		if names := p.Match.ColonPathParameters; names != nil {
			if err := p.Match.validatePathParameters("colon_path_parameters", names, false); err != nil {
				return err
			}
		}
		if err := m.validateRecipe(p.Action.httpRecipe("").Headers, p.Action.BasicAuth, used); err != nil {
			return err
		}
		for name, value := range p.Action.Query {
			if !paramRE.MatchString(name) {
				return fmt.Errorf("invalid proxy query parameter name")
			}
			if err := m.template(value, "query", used); err != nil {
				return err
			}
		}
		if err := m.validateBody(p.Action.Body, used); err != nil {
			return err
		}
		credentials := headerValues(p.Action.Headers.Set)
		credentials = append(credentials, p.Action.Body.templates()...)
		credentials = append(credentials, mapValues(p.Action.Query)...)
		if b := p.Action.BasicAuth; b.Enabled() {
			credentials = append(credentials, b.Username, b.Password)
		}
		if err := m.publisherRecipient(credentials, p.Match.Host); err != nil {
			return err
		}
		seen = map[string]bool{}
		for _, name := range p.Action.Headers.Remove {
			key := strings.ToLower(name)
			if !mutableHeader(name) || seen[key] {
				return fmt.Errorf("invalid, reserved or duplicate removed header %s", name)
			}
			seen[key] = true
		}
		if r := p.Action.Rewrite; r != nil {
			if err := validateStripPrefix(r.StripPrefix); err != nil {
				return err
			}
		}
	case "postgres", "mysql", "clickhouse", "redis", "imap":
		c := p.Action.Connection
		if c == nil || p.hasHTTPFields() {
			return fmt.Errorf("native protocol requires action.connection and forbids HTTP filters/actions")
		}
		if c.TLS != nil {
			if err := m.validateTLS(*c.TLS, used); err != nil {
				return err
			}
		}
		if c.Host == "" || c.User == "" {
			return fmt.Errorf("connection host/user required")
		}
		// A mail server has no database; every database protocol requires one.
		if (p.Match.Protocol == "imap") != (c.Database == "") {
			return fmt.Errorf("connection database is required for databases and forbidden for IMAP")
		}
		for mode, ss := range map[string][]string{"destination": {c.Host, c.Database}, "user": {c.User}, "password": {c.Password}} {
			for _, s := range ss {
				if e := m.template(s, mode, used); e != nil {
					return e
				}
			}
		}
		if !strings.Contains(c.Host, "{{") && !ValidHost(c.Host) {
			return fmt.Errorf("invalid database host")
		}
		if p.Match.Protocol == "redis" && !strings.Contains(c.Database, "{{") && !redisDatabase(c.Database) {
			return fmt.Errorf("invalid Redis database index")
		}
		if err := m.validateNativePort(c.Port, used); err != nil {
			return err
		}
		dest := []string{c.Host}
		if s, ok := c.Port.(string); ok {
			dest = append(dest, s)
		}
		if c.TLS != nil {
			dest = append(dest, c.TLS.Mode, c.TLS.CA)
		}
		if err := m.publisherRecipient([]string{c.User, c.Password}, dest); err != nil {
			return err
		}
	case "sftp":
		if p.Action.SFTP == nil || p.Action.Connection != nil || p.hasHTTPFields() {
			return fmt.Errorf("SFTP requires action.sftp and forbids other transport settings")
		}
		return m.validateSFTP(*p.Action.SFTP, used)
	case "filesystem":
		if p.Action.Filesystem == nil || p.Action.Connection != nil || p.hasHTTPFields() {
			return fmt.Errorf("filesystem requires action.filesystem and forbids other transport settings")
		}
		return m.validateFilesystem(*p.Action.Filesystem, used)
	case "ftp":
		if p.Action.FTP == nil || p.Action.Connection != nil || p.hasHTTPFields() {
			return fmt.Errorf("FTP requires action.ftp and forbids other transport settings")
		}
		return m.validateFTP(*p.Action.FTP, used)
	case "smb":
		if p.Action.SMB == nil || p.Action.Connection != nil || p.hasHTTPFields() {
			return fmt.Errorf("SMB requires action.smb and forbids other transport settings")
		}
		return m.validateSMB(*p.Action.SMB, used)
	case "nfs":
		if p.Action.NFS == nil || p.Action.Connection != nil || p.hasHTTPFields() {
			return fmt.Errorf("NFS requires action.nfs and forbids other transport settings")
		}
		return m.validateNFS(*p.Action.NFS, used)
	default:
		return fmt.Errorf("unknown proxy protocol")
	}
	return nil
}

func (p Proxy) hasHTTPFields() bool {
	return p.Match.Host != nil || p.Match.Method != nil || p.Match.Path != nil || p.Match.OpaquePathParameters != nil || p.Match.ColonPathParameters != nil || p.Match.Header != nil || p.Action.Headers.Set != nil || p.Action.Headers.Remove != nil || p.Action.Query != nil || p.Action.Body != nil || p.Action.BasicAuth != nil || p.Action.Rewrite != nil
}

func (m *Manifest) validateNativePort(port any, used map[string]bool) error {
	if port == nil {
		return nil
	}
	if value, ok := port.(string); ok {
		return m.template(value, "port", used)
	}
	if number, ok := integer(port); !ok || number < 1 || number > 65535 {
		return fmt.Errorf("invalid native port")
	}
	return nil
}

// publisherRecipient keeps publisher secrets, including OAuth tokens obtained with
// the publisher's client, away from destinations a connection controls.
func (m *Manifest) publisherRecipient(credentials, destinations []string) error {
	if !m.publisherCredentials(credentials) {
		return nil
	}
	for _, s := range destinations {
		refs, _ := TemplateReferences(s)
		for _, r := range refs {
			if !strings.HasPrefix(r, "publisher.") {
				return fmt.Errorf("publisher-owned credentials require a publisher-controlled recipient")
			}
		}
	}
	return nil
}

func (m *Manifest) publisherCredentials(credentials []string) bool {
	bound := false
	for _, s := range credentials {
		refs, _ := TemplateReferences(s)
		for _, r := range refs {
			f, _ := m.reference(r)
			method, oauth := m.oauthMethod(r)
			bound = bound || f.Type == "secret" && (strings.HasPrefix(r, "publisher.") || oauth && method.PublisherClient())
		}
	}
	return bound
}

// HTTPRecipe is the single selected action, including its rewritten URL.
type HTTPRecipe struct {
	URL           string
	Headers       map[string]HeaderValue
	Query         map[string]string
	Body          *BodyAction
	BasicAuth     *BasicAuth
	RemoveHeaders []string
}

// Proxy and account headers use the same conditional preparation contract.
func (a ProxyAction) httpRecipe(rawURL string) HTTPRecipe {
	return HTTPRecipe{URL: rawURL, Headers: a.Headers.Set, Query: a.Query, Body: a.Body, BasicAuth: a.BasicAuth, RemoveHeaders: a.Headers.Remove}
}

func headerValues(headers map[string]HeaderValue) []string {
	values := make([]string, 0, len(headers))
	for _, header := range headers {
		values = append(values, header.Value)
	}
	return values
}

// PrepareURL injects private query values after the original request has selected
// its rule. Parameter names are case-sensitive; every existing value is replaced,
// including names PHP reads as the same parameter, such as key[] or access.token.
func (r HTTPRecipe) PrepareURL(c Context) (string, error) {
	if len(r.Query) == 0 {
		return r.URL, nil
	}
	u, err := url.Parse(r.URL)
	if err != nil {
		return "", fmt.Errorf("invalid proxy request URL")
	}
	query, err := url.ParseQuery(u.RawQuery)
	if err != nil {
		return "", fmt.Errorf("invalid proxy request query")
	}
	for name := range query {
		if _, injected := r.Query[phpName(name)]; injected {
			delete(query, name)
		}
	}
	for name, tmpl := range r.Query {
		value, err := RenderString(tmpl, c)
		if err != nil {
			return "", err
		}
		query.Set(name, value)
	}
	u.RawQuery = query.Encode()
	return u.String(), nil
}

// render fills templated HTTP hosts from connection settings. A rendered host
// names exactly one origin; only literal patterns may contain wildcards.
func (rules ProxyRules) render(c Context) (ProxyRules, error) {
	return rules.renderMatch(func(m *ProxyMatch) *[]string { return &m.Host }, func(host string) (string, error) {
		rendered, err := RenderString(host, c)
		if err != nil {
			return "", fmt.Errorf("proxy host %s: %w", host, err)
		}
		origin, err := NormalizeOrigin("https://" + rendered)
		if err != nil {
			return "", fmt.Errorf("invalid proxy host %q: %w", rendered, err)
		}
		return strings.TrimPrefix(origin, "https://"), nil
	})
}

// RenderPaths fills OAuth fact path segments once the connection's grant is in
// the context. Until then those patterns match nothing; a missing or unsafe
// fact fails the whole rule set rather than widening a route.
func (rules ProxyRules) RenderPaths(c Context) (ProxyRules, error) {
	return rules.renderMatch(func(m *ProxyMatch) *[]string { return &m.Path }, func(pattern string) (string, error) {
		parts := strings.Split(pattern, "/")
		for i, part := range parts {
			if !templated(part) {
				continue
			}
			value, err := RenderString(part, c)
			if err != nil {
				return "", fmt.Errorf("proxy path %s: %w", part, err)
			}
			if !pathSegment(value) {
				return "", fmt.Errorf("invalid proxy path segment for %s", part)
			}
			parts[i] = value
		}
		return strings.Join(parts, "/"), nil
	})
}

// renderMatch copies only the rules whose selected match values contain templates.
func (rules ProxyRules) renderMatch(values func(*ProxyMatch) *[]string, render func(string) (string, error)) (ProxyRules, error) {
	out, copied := rules, false
	for i := range rules {
		list := *values(&rules[i].Match)
		if !slices.ContainsFunc(list, templated) {
			continue
		}
		list = slices.Clone(list)
		for j, value := range list {
			if !templated(value) {
				continue
			}
			rendered, err := render(value)
			if err != nil {
				return nil, err
			}
			list[j] = rendered
		}
		if !copied {
			out, copied = slices.Clone(rules), true
		}
		*values(&out[i].Match) = list
	}
	return out, nil
}

// pathSegment accepts one non-traversing segment of unreserved URL characters, so it
// matches identically in escaped and decoded paths and cannot act as a placeholder.
func pathSegment(s string) bool {
	if strings.Trim(s, ".") == "" {
		return false
	}
	return !strings.ContainsFunc(s, func(r rune) bool {
		return !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || strings.ContainsRune("-._~", r))
	})
}

func templated(s string) bool { return strings.Contains(s, "{{") }

// OriginDeniedError contains only the normalized origin, never a path or query.
type OriginDeniedError struct{ Origin string }

func (e *OriginDeniedError) Error() string { return "origin denied: " + e.Origin }

// Native returns the rule serving a native protocol: its first rule among those given.
func (rules ProxyRules) Native(protocol string) (Proxy, bool) {
	for _, rule := range rules {
		if protocol != "http" && rule.Match.Protocol == protocol {
			return rule, true
		}
	}
	return Proxy{}, false
}

// Protocols lists the rules' distinct protocols in rule order.
func (rules ProxyRules) Protocols() []string {
	var out []string
	for _, rule := range rules {
		if !slices.Contains(out, rule.Match.Protocol) {
			out = append(out, rule.Match.Protocol)
		}
	}
	return out
}

// HTTPRecipe matches active rules in manifest order against the original request.
// A selected action's failure never falls through to another rule.
func (rules ProxyRules) HTTPRecipe(method, rawURL string, caller http.Header) (HTTPRecipe, error) {
	var out HTTPRecipe
	if !slices.Contains(allMethods, method) {
		return out, fmt.Errorf("HTTP operation unavailable")
	}
	u, err := url.Parse(rawURL)
	if err != nil || u.User != nil || u.Fragment != "" || strings.Contains(strings.SplitN(rawURL, "?", 2)[0], "\\") {
		return out, fmt.Errorf("invalid request URL")
	}
	origin, err := NormalizeOrigin(u.Scheme + "://" + u.Host)
	if err != nil {
		return out, err
	}
	if err := methodOverride(rawURL, caller); err != nil {
		return out, err
	}
	path, pathError := RequestPath(u)
	request := requestSegments{escaped: strings.Split(escapedPath(u), "/"), decoded: strings.Split(path, "/"), err: pathError}
	originFound := false
	for _, rule := range rules {
		if rule.Match.Protocol != "http" || rule.Scope != "" {
			continue
		}
		found := false
		for _, host := range rule.Match.Host {
			pattern, err := normalizeOriginPattern(host)
			if err == nil && originMatches(pattern, origin) {
				found = true
				break
			}
		}
		if !found {
			continue
		}
		originFound = true
		if !rule.Match.matchesRequest(method, request, caller) {
			continue
		}
		out = rule.Action.httpRecipe(rawURL)
		if rewrite := rule.Action.Rewrite; rewrite != nil {
			if pathError != nil || len(rule.Match.OpaquePathParameters) > 0 {
				return HTTPRecipe{}, fmt.Errorf("opaque paths cannot be rewritten")
			}
			if err := validateStripPrefix(rewrite.StripPrefix); err != nil {
				return HTTPRecipe{}, err
			}
			prefix := rewrite.StripPrefix
			if path != prefix && !strings.HasPrefix(path, prefix+"/") {
				return HTTPRecipe{}, fmt.Errorf("rewrite prefix does not match request path")
			}
			// Encoded separators are already forbidden. Slice whole escaped segments
			// so stripping a prefix never changes the remaining path's escaping.
			escaped := strings.Split(u.EscapedPath(), "/")
			u.RawPath = "/" + strings.Join(escaped[strings.Count(prefix, "/")+1:], "/")
			u.Path = strings.TrimPrefix(path, prefix)
			if u.Path == "" {
				u.Path = "/"
			}
			if _, err := RequestPath(u); err != nil {
				return HTTPRecipe{}, err
			}
			out.URL = u.String()
		}
		return out, nil
	}
	if !originFound {
		return out, &OriginDeniedError{Origin: origin}
	}
	return out, fmt.Errorf("request denied by proxy rules")
}
func originMatches(pattern, origin string) bool {
	if pattern == origin {
		return true
	}
	suffix, wildcard := strings.CutPrefix(pattern, "https://*")
	return wildcard && strings.HasSuffix(strings.TrimPrefix(origin, "https://"), suffix)
}

// requestSegments is a request path split once per request: escaped as sent,
// and decoded when it has no encoded separators (err otherwise).
type requestSegments struct {
	escaped, decoded []string
	err              error
}

func escapedPath(u *url.URL) string {
	if raw := u.EscapedPath(); raw != "" {
		return raw
	}
	return "/"
}

func (m ProxyMatch) matchesRequest(method string, request requestSegments, caller http.Header) bool {
	if m.Method == nil && !slices.Contains(httpMethods, method) || m.Method != nil && !slices.Contains(m.Method, method) {
		return false
	}
	if len(m.OpaquePathParameters) > 0 {
		if !m.matchesOpaquePath(request.escaped) {
			return false
		}
	} else if request.err != nil {
		return false
	} else if m.Path != nil {
		found := false
		for _, pattern := range m.Path {
			if m.pathMatches(pattern, request.decoded, request.escaped) {
				found = true
				break
			}
		}
		if !found {
			return false
		}
	}
	for name, filter := range m.Header {
		found := false
		for key, values := range caller {
			if !strings.EqualFold(key, name) {
				continue
			}
			for _, value := range values {
				if filter == true || filter == value {
					found = true
					break
				}
			}
		}
		if !found {
			return false
		}
	}
	return true
}
func validateHeaderFilters(filters map[string]any) error {
	seen := map[string]bool{}
	for name, value := range filters {
		key := strings.ToLower(name)
		if !headerRE.MatchString(name) || seen[key] {
			return fmt.Errorf("invalid or duplicate header filter %s", name)
		}
		seen[key] = true
		switch v := value.(type) {
		case string:
			if !ValidHeaderValue(v) {
				return fmt.Errorf("invalid header filter value")
			}
		case bool:
			if !v {
				return fmt.Errorf("header presence filter must be true")
			}
		default:
			return fmt.Errorf("header filter must be a string or true")
		}
	}
	return nil
}
func validateStripPrefix(prefix string) error {
	if err := ValidatePathPattern(prefix); err != nil {
		return fmt.Errorf("invalid rewrite prefix")
	}
	if prefix == "/" || strings.HasSuffix(prefix, "/") || strings.ContainsAny(prefix, "*{}") {
		return fmt.Errorf("invalid rewrite prefix")
	}
	return nil
}
func mutableHeader(name string) bool {
	lower := strings.ToLower(name)
	return headerRE.MatchString(name) && !ownedHeaders[lower] && !strings.HasPrefix(lower, "x-houston-")
}
func removeHeader(headers http.Header, name string) {
	for key := range headers {
		if strings.EqualFold(key, name) {
			delete(headers, key)
		}
	}
}

var methodOverrideHeaders = []string{"X-HTTP-Method-Override", "X-HTTP-Method", "X-Method-Override"}

// MethodOverrideHeaders returns the headers that ask a provider to run another
// HTTP method than the one a rule matched; Houston refuses each.
func MethodOverrideHeaders() []string { return slices.Clone(methodOverrideHeaders) }

// headerKey keeps only a header name's letters and digits, upper-cased: CGI
// gateways map "-", "_", "." and other separators to the same variable.
func headerKey(name string) string {
	return strings.ToUpper(strings.Map(func(r rune) rune {
		if r < 128 && (r >= '0' && r <= '9' || r >= 'A' && r <= 'Z' || r >= 'a' && r <= 'z') {
			return r
		}
		return -1
	}, name))
}

// methodOverride rejects a request that asks the provider to run another HTTP
// method, which would bypass the selected rule's method filter. Google honours
// $httpMethod; WordPress, Laravel and Rails honour _method.
func methodOverride(rawURL string, caller http.Header) error {
	for key := range caller {
		for _, name := range methodOverrideHeaders {
			if headerKey(key) == headerKey(name) {
				return fmt.Errorf("method override header %s forbidden", name)
			}
		}
	}
	_, query, _ := strings.Cut(rawURL, "?")
	query, _, _ = strings.Cut(query, "#")
	for _, pair := range strings.FieldsFunc(query, func(r rune) bool { return r == '&' || r == ';' }) {
		name, _, _ := strings.Cut(pair, "=")
		// A name that does not decode cannot spell an override.
		decoded, err := url.QueryUnescape(name)
		if err != nil {
			decoded = name
		}
		if name := overrideName(decoded); name == "$httpmethod" || name == "_method" {
			return fmt.Errorf("method override query parameter forbidden")
		}
	}
	return nil
}

var phpNameSeparators = strings.NewReplacer(".", "_", " ", "_")

// phpName reads a query name as PHP does: it drops leading spaces, ends the
// name at NUL, reads "." and " " as "_", and ends it at a "[" that a "]"
// closes; an unclosed "[" becomes "_" and the rest is kept as written.
func phpName(name string) string {
	name, _, _ = strings.Cut(strings.TrimLeft(name, " "), "\x00")
	base, rest, bracket := strings.Cut(name, "[")
	base = phpNameSeparators.Replace(base)
	if !bracket || strings.Contains(rest, "]") {
		return base
	}
	return base + "_" + rest
}

// overrideName compares PHP names without case, as method overrides do.
func overrideName(name string) string {
	return strings.ToLower(phpName(name))
}

func (r HTTPRecipe) Prepare(c Context, caller http.Header) (http.Header, error) {
	if err := methodOverride(r.URL, caller); err != nil {
		return nil, err
	}
	h := caller.Clone()
	if h == nil {
		h = http.Header{}
	}
	for name := range h {
		if ownedHeaders[strings.ToLower(name)] || strings.HasPrefix(strings.ToLower(name), "x-houston-") {
			delete(h, name)
		}
	}
	for _, k := range r.RemoveHeaders {
		removeHeader(h, k)
	}
	for k, v := range r.Headers {
		yes, e := EvaluatePredicate(v.If, c)
		if e != nil {
			return nil, e
		}
		if !yes {
			continue
		}
		value, e := RenderString(v.Value, c)
		if e != nil {
			return nil, e
		}
		if !ValidHeaderValue(value) {
			return nil, fmt.Errorf("invalid resolved header")
		}
		removeHeader(h, k)
		h.Set(k, value)
	}
	if r.BasicAuth.Enabled() {
		username, e := RenderString(r.BasicAuth.Username, c)
		if e != nil {
			return nil, e
		}
		password, e := RenderString(r.BasicAuth.Password, c)
		if e != nil {
			return nil, e
		}
		if strings.Contains(username, ":") {
			return nil, fmt.Errorf("invalid Basic username")
		}
		removeHeader(h, "Authorization")
		req := http.Request{Header: h}
		req.SetBasicAuth(username, password)
	}
	return h, nil
}

type ResolvedDatabase struct {
	Protocol, Host, Database, User, Password string
	Port                                     int
	TLSMode, TLSCA                           string
	SMTP                                     *ResolvedSMTP
}

type ResolvedSMTP struct {
	Connection ResolvedDatabase
	Mode       string
}

func (p Proxy) ResolveDatabase(c Context) (ResolvedDatabase, error) {
	out := ResolvedDatabase{Protocol: p.Match.Protocol, TLSMode: "verify-full"}
	v := p.Action.Connection
	if v == nil || p.Match.Protocol == "http" {
		return out, fmt.Errorf("database unavailable")
	}
	var e error
	if out.Host, e = RenderString(v.Host, c); e != nil {
		return out, e
	}
	if !ValidHost(out.Host) {
		return out, fmt.Errorf("invalid database host")
	}
	if out.Database, e = RenderString(v.Database, c); e != nil {
		return out, e
	}
	if out.User, e = RenderString(v.User, c); e != nil {
		return out, e
	}
	if (out.Database == "") != (p.Match.Protocol == "imap") || out.User == "" || strings.ContainsRune(out.Database, 0) || strings.ContainsRune(out.User, 0) {
		return out, fmt.Errorf("invalid database identity")
	}
	if out.Password, e = RenderString(v.Password, c); e != nil {
		return out, e
	}
	if v.TLS != nil {
		if out.TLSMode, out.TLSCA, e = v.TLS.resolve(c); e != nil {
			return out, e
		}
	}
	switch p.Match.Protocol {
	case "postgres":
		out.Port = 5432
	case "mysql":
		out.Port = 3306
	case "clickhouse":
		out.Port = 8443
	case "redis":
		out.Port = 6379
		if !redisDatabase(out.Database) {
			return out, fmt.Errorf("invalid Redis database index")
		}
	case "imap":
		out.Port = 993 // Implicit TLS.
	default:
		return out, fmt.Errorf("unknown database protocol")
	}
	if out.Port, e = resolvePort(v.Port, c, out.Port); e != nil {
		return out, e
	}
	if p.Action.SMTP != nil && p.Access == "" {
		return out, fmt.Errorf("SMTP needs a resolved rule that names its access row")
	}
	if smtp := p.Action.SMTP; smtp != nil && slices.Contains(c.Access[p.Access].Includes, "send") {
		enabled, err := EvaluatePredicate(smtp.If, c)
		if err != nil {
			return out, err
		}
		if enabled {
			mode, err := RenderString(smtp.Mode, c)
			if errors.Is(err, errUnresolved) {
				mode = "tls"
			} else if err != nil {
				return out, err
			}
			if mode != "tls" && mode != "starttls" {
				return out, fmt.Errorf("SMTP mode must be tls or starttls")
			}
			connection := smtp.Connection
			port := 465
			if mode == "starttls" {
				port = 587
			}
			if connection.Port, err = resolvePort(connection.Port, c, port); err != nil {
				return out, err
			}
			target, err := (Proxy{Match: ProxyMatch{Protocol: "imap"}, Action: ProxyAction{Connection: &connection}}).ResolveDatabase(c)
			if err != nil {
				return out, fmt.Errorf("SMTP connection: %w", err)
			}
			target.Protocol = "smtp"
			out.SMTP = &ResolvedSMTP{Connection: target, Mode: mode}
		}
	}
	return out, nil
}

func resolvePort(value any, c Context, fallback int) (int, error) {
	if value == nil {
		return fallback, nil
	}
	if s, ok := value.(string); ok {
		var err error
		value, err = Render(s, c)
		if errors.Is(err, errUnresolved) {
			return fallback, nil
		}
		if err != nil {
			return 0, err
		}
	}
	n, ok := integer(value)
	if !ok || n < 1 || n > 65535 {
		return 0, fmt.Errorf("invalid resolved port")
	}
	return int(n), nil
}

// redisDatabase accepts a logical database index such as "0" without signs or spaces.
func redisDatabase(s string) bool {
	n, err := strconv.Atoi(s)
	return err == nil && n >= 0 && strconv.Itoa(n) == s
}
