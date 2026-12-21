package manifest

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net"
	"net/url"
	"path"
	"regexp"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"
)

const MaxInteger = 9007199254740991

// Brands are the providers whose official branding an OAuth connect button can show.
var Brands = []string{"google", "microsoft", "dropbox", "slack", "notion", "github", "linear", "figma", "discord", "quickbooks"}

// formats are the string field formats. ValidateValue checks json and pem
// values; host values are checked only when a person saves them (CheckHost).
var formats = []string{"json", "pem", FormatHost}

func ValidateValue(f Field, v any) error {
	if f.Type == "markdown" {
		return fmt.Errorf("markdown is not an input")
	}
	if v == nil {
		if f.Required {
			return fmt.Errorf("required value missing")
		}
		return nil
	}
	switch f.Type {
	case "string", "secret":
		s, ok := v.(string)
		if !ok {
			return fmt.Errorf("expected string")
		}
		n := int64(utf8.RuneCountInString(s))
		if f.Required && s == "" {
			return fmt.Errorf("required value empty")
		}
		if f.Format == "json" && !json.Valid([]byte(s)) {
			return fmt.Errorf("must contain valid JSON")
		}
		if f.MinLength != nil && n < *f.MinLength {
			return fmt.Errorf("value shorter than min_length")
		}
		if f.MaxLength != nil && n > *f.MaxLength {
			return fmt.Errorf("value longer than max_length")
		}
		if f.Format == "pem" && s != "" {
			if _, err := ParseCertificates(s); err != nil {
				return err
			}
		}
		if len(f.Options) > 0 {
			found := false
			for _, o := range f.Options {
				found = found || s == o.Value
			}
			if !found {
				return fmt.Errorf("value outside options")
			}
		}
	case "boolean":
		if _, ok := v.(bool); !ok {
			return fmt.Errorf("expected boolean")
		}
	case "integer", "number":
		n, ok := number(v)
		if !ok {
			return fmt.Errorf("expected finite number")
		}
		if f.Type == "integer" {
			if _, valid := integer(v); !valid {
				return fmt.Errorf("expected safe integer")
			}
		}
		if f.Minimum != nil && n < *f.Minimum {
			return fmt.Errorf("value below minimum")
		}
		if f.Maximum != nil && n > *f.Maximum {
			return fmt.Errorf("value above maximum")
		}
	default:
		return fmt.Errorf("invalid field type")
	}
	return nil
}
func validateField(f Field) error {
	if f.Generate != "" && (f.Generate != "ssh_key" || f.Type != "secret" || f.Default != nil || f.Options != nil || f.MinLength != nil || f.MaxLength != nil || f.Multiline || f.Placeholder != "" || f.PlaceholderRules != nil) {
		return fmt.Errorf("generate requires ssh_key on an unformatted secret without a default or constraints")
	}
	if f.Order < -MaxInteger || f.Order > MaxInteger {
		return fmt.Errorf("order outside safe integer range")
	}
	if f.Type == "markdown" {
		if strings.TrimSpace(f.Content) == "" {
			return fmt.Errorf("markdown content required")
		}
		if f.Label != "" || f.Description != "" || f.Placeholder != "" || f.PlaceholderRules != nil || f.Required || f.Default != nil || f.Options != nil || f.Minimum != nil || f.Maximum != nil || f.MinLength != nil || f.MaxLength != nil || f.Display != "" || f.Multiline || f.Format != "" || f.ReauthorizeOnChange != nil {
			return fmt.Errorf("markdown accepts only content, if, order and advanced")
		}
		return nil
	}
	if f.Content != "" {
		return fmt.Errorf("content requires markdown")
	}
	if f.Label == "" {
		return fmt.Errorf("label required")
	}
	switch f.Type {
	case "string", "secret", "boolean", "integer", "number":
	default:
		return fmt.Errorf("unknown field type")
	}
	if (f.Placeholder != "" || f.PlaceholderRules != nil) && f.Type != "string" && f.Type != "secret" && f.Type != "integer" && f.Type != "number" {
		return fmt.Errorf("placeholder requires text or numeric input")
	}
	if f.Display == "segmented" {
		if f.Type != "string" || !f.Required || len(f.Options) < 2 || len(f.Options) > 4 {
			return fmt.Errorf("segmented display requires a required string with two to four options")
		}
		if f.Default == nil {
			return fmt.Errorf("segmented display requires an explicit default")
		}
	} else if f.Display != "" && (f.Type != "string" || len(f.Options) > 0 || (f.Display != "plain" && f.Display != "masked")) {
		return fmt.Errorf("display requires string without options")
	}
	if f.Multiline && (f.Type != "string" && f.Type != "secret" || f.Display == "masked" || len(f.Options) > 0) {
		return fmt.Errorf("multiline requires a plain string or secret without options")
	}
	if f.Format != "" && !formatFits(f.Format, f.Type, f.Multiline, f.Options != nil, f.Display) {
		return errFormat
	}
	if f.Options != nil {
		if f.Type != "string" || len(f.Options) == 0 {
			return fmt.Errorf("options requires nonempty string options")
		}
		seen := map[string]bool{}
		for _, o := range f.Options {
			if o.Value == "" || o.Label == "" || seen[o.Value] {
				return fmt.Errorf("invalid or duplicate option")
			}
			seen[o.Value] = true
		}
	}
	if f.Minimum != nil || f.Maximum != nil {
		if f.Type != "integer" && f.Type != "number" {
			return fmt.Errorf("bounds require numeric type")
		}
		for _, p := range []*float64{f.Minimum, f.Maximum} {
			if p != nil && (math.IsNaN(*p) || math.IsInf(*p, 0) || (f.Type == "integer" && (math.Trunc(*p) != *p || math.Abs(*p) > MaxInteger))) {
				return fmt.Errorf("invalid numeric bound")
			}
		}
		if f.Minimum != nil && f.Maximum != nil && *f.Minimum > *f.Maximum {
			return fmt.Errorf("minimum exceeds maximum")
		}
	}
	if f.MinLength != nil || f.MaxLength != nil {
		if f.Type != "string" && f.Type != "secret" {
			return fmt.Errorf("length requires string or secret")
		}
		for _, p := range []*int64{f.MinLength, f.MaxLength} {
			if p != nil && (*p < 0 || *p > MaxInteger) {
				return fmt.Errorf("invalid length")
			}
		}
		if f.MinLength != nil && f.MaxLength != nil && *f.MinLength > *f.MaxLength {
			return fmt.Errorf("min_length exceeds max_length")
		}
	}
	if f.Default != nil {
		if f.Type == "secret" {
			return fmt.Errorf("secret defaults forbidden")
		}
		if e := ValidateValue(f, f.Default); e != nil {
			return fmt.Errorf("invalid default: %w", e)
		}
		if f.Display == "segmented" {
			for _, option := range f.Options {
				if option.Value == f.Default && option.If != "" {
					return fmt.Errorf("segmented default must name an unconditional option")
				}
			}
		}
	}
	return nil
}
func BundlePath(s string) bool {
	return s != "" && !strings.ContainsAny(s, "\\:\x00") && !strings.HasPrefix(s, "/") && path.Clean(s) == s && s != "." && s != ".." && !strings.HasPrefix(s, "../") && (strings.HasSuffix(s, ".lua") || strings.HasSuffix(s, ".luau"))
}

var errReauthorizeOutsideConfig = errors.New("reauthorize_on_change is only valid on config fields")

func (m *Manifest) Validate() error {
	generatedKeys := 0
	for _, field := range m.Config {
		if field.Generate != "" {
			generatedKeys++
		}
	}
	for _, method := range m.Auth {
		for _, field := range method.Config {
			if field.Generate != "" {
				generatedKeys++
			}
		}
	}
	if generatedKeys > 1 {
		return fmt.Errorf("at most one generated SSH identity is allowed per connector")
	}

	if m.SchemaVersion != SchemaVersion {
		return fmt.Errorf("schema_version must be %d", SchemaVersion)
	}
	if m.Name == "" {
		return fmt.Errorf("name is required")
	}
	if m.Connections != "" && !slices.Contains(ConnectionPolicies, m.Connections) {
		return fmt.Errorf("connections must be one of %v", ConnectionPolicies)
	}
	if m.Connections == ConnectionsPersonalOnly && m.Stateless {
		return fmt.Errorf("personal-only connectors cannot be stateless")
	}
	if m.Icon != "" && m.Icon != "icon.svg" && m.Icon != "icon.png" {
		return fmt.Errorf("invalid icon")
	}
	if len(m.Help) > 64<<10 || !utf8.ValidString(m.Help) {
		return fmt.Errorf("help must be UTF-8 and at most 64 KiB")
	}
	if len(m.Proxy) == 0 {
		return fmt.Errorf("proxy must be a nonempty array")
	}
	if m.Files != nil && len(m.Files) == 0 {
		return fmt.Errorf("omit files or provide a nonempty entrypoint array")
	}
	if len(m.Files) == 0 && len(m.Volumes) == 0 {
		return fmt.Errorf("files or native volumes are required")
	}
	seen := map[string]bool{}
	for _, f := range m.Files {
		if !BundlePath(f) || seen[f] {
			return fmt.Errorf("invalid or duplicate entrypoint %q", f)
		}
		seen[f] = true
	}
	used := map[string]bool{}
	if err := m.validateAccess(); err != nil {
		return err
	}
	if err := m.validateVolumes(); err != nil {
		return err
	}
	for _, row := range m.Access {
		if err := m.validatePredicate(row.If, "access", used); err != nil {
			return fmt.Errorf("access.%s.if: %w", row.Name, err)
		}
	}
	if _, err := m.connectionInputOrder(); err != nil {
		return err
	}
	for source, fields := range map[string]map[string]Field{"publisher": m.Publisher, "config": m.Config} {
		for n, f := range fields {
			if !nameRE.MatchString(n) {
				return fmt.Errorf("invalid field name %s", n)
			}
			if source == "publisher" && f.Generate != "" {
				return fmt.Errorf("generated keys require connection configuration")
			}
			if source != "config" && f.ReauthorizeOnChange != nil {
				return fmt.Errorf("%s.%s: %w", source, n, errReauthorizeOutsideConfig)
			}
			if e := validateField(f); e != nil {
				return fmt.Errorf("%s.%s: %w", source, n, e)
			}
			if e := m.checkHostDefault(f, source+"."+n); e != nil {
				return fmt.Errorf("%s.%s: %w", source, n, e)
			}
			if e := m.validatePredicate(f.If, source, used); e != nil {
				return fmt.Errorf("%s.%s.if: %w", source, n, e)
			}
			for _, option := range f.Options {
				if err := m.validatePredicate(option.If, source, used); err != nil {
					return fmt.Errorf("%s.%s.options: %w", source, n, err)
				}
			}
			if e := m.validatePlaceholderRules(f, source, used); e != nil {
				return fmt.Errorf("%s.%s.placeholder_rules: %w", source, n, e)
			}
		}
	}
	for k, a := range m.Auth {
		if !nameRE.MatchString(k) || a.Label == "" || a.Order < -MaxInteger || a.Order > MaxInteger {
			return fmt.Errorf("invalid auth method %q", k)
		}
		if e := m.validatePredicate(a.If, "auth", used); e != nil {
			return fmt.Errorf("auth.%s.if: %w", k, e)
		}
		if a.Availability != nil {
			if !slices.Contains([]string{"available", "preview", "disabled"}, a.Availability.Status) {
				return fmt.Errorf("auth.%s: invalid availability status", k)
			}
			if a.Availability.Status != "available" && strings.TrimSpace(a.Availability.Message) == "" {
				return fmt.Errorf("auth.%s: unavailable methods require a message", k)
			}
		}
		switch a.Type {
		case "manual":
			if len(a.Config) == 0 {
				return fmt.Errorf("manual auth %s needs config", k)
			}
			if e := m.validateSetupLink(a); e != nil {
				return fmt.Errorf("auth.%s: %w", k, e)
			}
			for n, f := range a.Config {
				if !nameRE.MatchString(n) {
					return fmt.Errorf("invalid auth field name")
				}
				if e := validateField(f); e != nil {
					return fmt.Errorf("auth.%s.%s: %w", k, n, e)
				}
				if e := m.checkHostDefault(f, "auth."+k+"."+n); e != nil {
					return fmt.Errorf("auth.%s.%s: %w", k, n, e)
				}
				if f.ReauthorizeOnChange != nil {
					return fmt.Errorf("auth.%s.%s: %w", k, n, errReauthorizeOutsideConfig)
				}
				if e := m.validatePredicate(f.If, "manual", used); e != nil {
					return e
				}
				for _, option := range f.Options {
					if err := m.validatePredicate(option.If, "manual", used); err != nil {
						return err
					}
				}
				if e := m.validatePlaceholderRules(f, "manual", used); e != nil {
					return e
				}
			}
		case "oauth2":
			if e := m.validateOAuth(k, a, used); e != nil {
				return fmt.Errorf("auth.%s: %w", k, e)
			}
		case "composio":
			if e := m.validateComposio(a, used); e != nil {
				return fmt.Errorf("auth.%s: %w", k, e)
			}
		default:
			return fmt.Errorf("unknown auth type")
		}
	}
	for _, source := range []string{"publisher", "config"} {
		if _, e := m.fieldOrder(source); e != nil {
			return e
		}
	}
	for i, p := range m.Proxy {
		if e := m.validatePredicate(p.If, "proxy", used); e != nil {
			return fmt.Errorf("proxy[%d].if: %w", i, e)
		}
		if e := m.validateRuleAccess(p); e != nil {
			return fmt.Errorf("proxy[%d]: %w", i, e)
		}
		if e := m.validateProxy(p, used); e != nil {
			return fmt.Errorf("proxy[%d]: %w", i, e)
		}
	}

	labelUsed := map[string]bool{}
	if err := m.validateRateLimits(labelUsed); err != nil {
		return err
	}
	if err := m.validateConnectionLabels(labelUsed); err != nil {
		return err
	}
	for n, f := range m.Publisher {
		if f.Type != "markdown" && !used["publisher."+n] && !labelUsed["publisher."+n] {
			return fmt.Errorf("unused publisher field %s", n)
		}
	}
	for n, f := range m.Config {
		if f.Type == "secret" && !used["config."+n] && !labelUsed["config."+n] {
			return fmt.Errorf("unused secret config field %s", n)
		}
		if !f.Reauthorizes() && used["config."+n] {
			return fmt.Errorf("config.%s: reauthorize_on_change cannot be false on a field that scopes, proxy rules, auth methods or other fields reference", n)
		}
	}
	for k, a := range m.Auth {
		for n, f := range a.Config {
			if f.Type != "markdown" && !used["auth."+k+"."+n] && !labelUsed["auth."+k+"."+n] {
				return fmt.Errorf("unused auth field %s.%s", k, n)
			}
		}
	}
	return m.validatePrivateNetworks()
}

// MaxAccessRows and MaxAccessLevels bound the access matrix a form can present.
const (
	MaxAccessRows   = 32
	MaxAccessLevels = 5
)

// validateAccess checks the matrix: access is declared only as rows, each an
// ordered list of distinct levels that starts with none when it has one.
func (m *Manifest) validateAccess() error {
	if _, ok := m.Config["access"]; ok {
		return fmt.Errorf("access is declared in top-level access rows, not config.access")
	}
	if len(m.Access) > MaxAccessRows {
		return fmt.Errorf("access allows at most %d rows", MaxAccessRows)
	}
	rows := map[string]bool{}
	for _, row := range m.Access {
		if !nameRE.MatchString(row.Name) || rows[row.Name] {
			return fmt.Errorf("invalid or duplicate access row %q", row.Name)
		}
		rows[row.Name] = true
		if row.Label == "" {
			return fmt.Errorf("access.%s: label required", row.Name)
		}
		if len(row.Levels) < 2 || len(row.Levels) > MaxAccessLevels {
			return fmt.Errorf("access.%s: rows need 2 to %d levels", row.Name, MaxAccessLevels)
		}
		levels := map[string]bool{}
		for i, level := range row.Levels {
			if level.If != "" {
				return fmt.Errorf("access levels cannot have conditions; use the row's if predicate")
			}
			if !levelRE.MatchString(level.Value) || level.Label == "" || levels[level.Value] {
				return fmt.Errorf("access.%s: invalid or duplicate level %q", row.Name, level.Value)
			}
			if level.Value == "none" && i != 0 {
				return fmt.Errorf("access.%s: none must be the first level", row.Name)
			}
			levels[level.Value] = true
		}
		if !levels[row.Default] {
			return fmt.Errorf("access.%s: default must be one of its levels", row.Name)
		}
		if row.If != "" && !levels["none"] {
			return fmt.Errorf("access.%s: conditional rows require a none level", row.Name)
		}
	}
	return nil
}

var levelRE = regexp.MustCompile(`^[a-z][a-z0-9-]{0,31}$`)

// nativeAccess names the access row gating a native rule: its own access
// field, else the manifest's only row. Without rows it is empty.
func (m *Manifest) nativeAccess(p Proxy) string {
	if p.StorageAccess != nil {
		return ""
	}
	if p.Access == "" && len(m.Access) == 1 {
		return m.Access[0].Name
	}
	return p.Access
}

// validateRuleAccess checks a rule's access row: native rules name a row with
// a read level, unless the manifest has at most one row. HTTP rules gate
// themselves with if predicates instead.
func (m *Manifest) validateRuleAccess(p Proxy) error {
	if p.StorageAccess != nil {
		return nil // validateStorageAccess checks this independent permission model.
	}
	if p.Match.Protocol == "http" {
		if p.Access != "" {
			return fmt.Errorf("access is only for native rules; HTTP rules use if")
		}
		return nil
	}
	name := m.nativeAccess(p)
	if name == "" && len(m.Access) > 1 {
		return fmt.Errorf("a native rule must name its access row")
	}
	if p.Access == "" && len(m.Access) == 1 && slices.ContainsFunc(m.Proxy, func(other Proxy) bool { return other.Match.Protocol == "http" }) {
		return fmt.Errorf("a native rule beside HTTP rules must name its access row")
	}
	if name != "" {
		row, ok := m.AccessRow(name)
		if !ok || row.Rank("read") < 0 {
			return fmt.Errorf("access row %q must exist and have a read level", name)
		}
	}
	return nil
}

// NativeAccessRow returns the access row gating a native rule, if any.
func (m *Manifest) NativeAccessRow(rule Proxy) (AccessRow, bool) {
	return m.AccessRow(m.nativeAccess(rule))
}

// NativeWrites reports whether a native rule's access row allows writes: its
// level is above read. Without a row, native writes are refused.
func (m *Manifest) NativeWrites(rule Proxy, access map[string]string) bool {
	row, ok := m.NativeAccessRow(rule)
	return ok && row.Rank(access[row.Name]) > row.Rank("read")
}

// NativeSends reports whether a native rule's access row allows SMTP: its
// level is send or above. Rows without a send level never send.
func (m *Manifest) NativeSends(rule Proxy, access map[string]string) bool {
	row, ok := m.NativeAccessRow(rule)
	return ok && row.Rank("send") >= 0 && row.Rank(access[row.Name]) >= row.Rank("send")
}

// validateSetupLink checks a manual method's token creation link: a literal
// HTTPS URL whose setup_params name access rows.
func (m *Manifest) validateSetupLink(a AuthMethod) error {
	if a.SetupURL == "" {
		if len(a.SetupParams) > 0 {
			return fmt.Errorf("setup_params require setup_url")
		}
		return nil
	}
	if e := HTTPSURL(a.SetupURL, true); e != nil {
		return fmt.Errorf("setup_url: %w", e)
	}
	for param, row := range a.SetupParams {
		if !paramRE.MatchString(param) {
			return fmt.Errorf("invalid setup parameter %q", param)
		}
		if _, ok := m.AccessRow(row); !ok {
			return fmt.Errorf("setup parameter %s names undeclared access row %q", param, row)
		}
	}
	return nil
}

// SetupLink returns the method's token creation link with each mapped row's
// level appended, so the provider form starts from the chosen access.
func (a AuthMethod) SetupLink(access map[string]string) string {
	if a.SetupURL == "" {
		return ""
	}
	u, err := url.Parse(a.SetupURL)
	if err != nil {
		return ""
	}
	query := u.Query()
	for param, row := range a.SetupParams {
		if level := access[row]; level != "" && level != "none" {
			query.Set(param, level)
		}
	}
	u.RawQuery = query.Encode()
	return u.String()
}

// sink modes encode the documented recipient and sensitivity boundaries.
func (m *Manifest) template(s, mode string, used map[string]bool) error {
	parts, e := parseTemplate(s)
	if e != nil {
		return e
	}
	refs, e := TemplateReferences(s)
	if e != nil {
		return e
	}
	if mode == "password" && len(refs) == 0 && s != "" {
		return fmt.Errorf("password requires a secret reference or explicit empty literal")
	}
	if mode == "client_id" || mode == "client_secret" {
		if len(parts) != 1 || len(refs) != 1 || len(parts[0].refs) != 1 || clientOwner(s) == "" {
			return fmt.Errorf("OAuth client requires an exact publisher or connection config reference")
		}
	}
	if (mode == "port" || mode == "host") && (len(parts) != 1 || len(parts[0].refs) == 0) {
		return fmt.Errorf("%s must be a literal or whole-value reference", mode)
	}
	if mode == "path" && (len(parts) != 1 || len(refs) != 1 || !m.oauthFact(refs[0])) {
		return fmt.Errorf("a templated path segment must be exactly one declared OAuth fact reference")
	}
	for _, ref := range refs {
		f, e := m.reference(ref)
		if e != nil {
			return e
		}
		auth := strings.HasPrefix(ref, "auth.")
		_, managed := m.oauthMethod(ref)
		switch mode {
		case "client_id":
			if f.Type != "string" {
				return fmt.Errorf("client_id requires a string field")
			}
		case "client_secret":
			if f.Type != "secret" {
				return fmt.Errorf("client_secret requires a secret field")
			}
		case "public":
			if auth || f.Type == "secret" {
				return fmt.Errorf("browser parameters require public publisher/config values")
			}
		case "token":
			if auth {
				return fmt.Errorf("token parameters cannot reference auth")
			}
		case "host":
			setting := strings.HasPrefix(ref, "config.") || strings.HasPrefix(ref, "publisher.")
			if !setting || f.Type != "string" || f.If != "" || !f.Required && f.Default == nil {
				return fmt.Errorf("host requires a required, unconditional string setting")
			}
		case "destination", "port":
			if f.Type == "secret" || managed {
				return fmt.Errorf("destination must not use secrets or OAuth")
			}
			if mode == "port" && f.Type != "integer" {
				return fmt.Errorf("port reference must be integer")
			}
		case "user":
			if managed {
				return fmt.Errorf("database credentials cannot use OAuth")
			}
		case "password":
			if f.Type != "secret" || managed {
				return fmt.Errorf("password requires secret field")
			}
		}
		used[ref] = true
	}
	return nil
}

var paramRE = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9_-]*$`)
var brokerAppRE = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]*$`)
var reservedParams = map[string]bool{"client_id": true, "client_secret": true, "state": true, "response_type": true, "redirect_uri": true, "code": true, "grant_type": true, "refresh_token": true, "code_verifier": true, "code_challenge": true, "code_challenge_method": true}
var reservedCallbackParams = map[string]bool{"error": true, "error_description": true, "error_uri": true, "iss": true, "scope": true}

// CallbackFactValue bounds a fact read from the authorization redirect. The
// browser supplies it and it fills whole URL path segments, so it stays within
// characters that need no escaping and cannot form a dot segment.
var CallbackFactValue = regexp.MustCompile(`^[A-Za-z0-9_-]{1,256}$`)

func HTTPSURL(s string, query bool) error {
	u, e := url.Parse(s)
	if e != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || u.Fragment != "" || (!query && (u.RawQuery != "" || u.ForceQuery)) || strings.ContainsAny(s, "{}\\") {
		return fmt.Errorf("invalid literal HTTPS URL")
	}
	return nil
}
func validPointer(s string) bool {
	if !strings.HasPrefix(s, "/") {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] == '~' {
			i++
			if i == len(s) || (s[i] != '0' && s[i] != '1') {
				return false
			}
		}
	}
	return true
}
func overlapPointer(a, b string) bool {
	return a == b || strings.HasPrefix(a, b+"/") || strings.HasPrefix(b, a+"/")
}
func validateChecks(checks []ResponseCheck) error {
	for _, c := range checks {
		if !validPointer(c.Path) {
			return fmt.Errorf("invalid check pointer")
		}
		switch c.Op {
		case "exists":
			if c.Value != nil {
				return fmt.Errorf("exists forbids value")
			}
		case "equals":
			if _, e := scalarString(c.Value); e != nil {
				return fmt.Errorf("equals requires scalar")
			}
		default:
			return fmt.Errorf("unknown response check")
		}
	}
	return nil
}
func validateResponse(r TokenResponse) error {
	r = ResponseDefaults(r)
	paths := []string{r.AccessToken, r.RefreshToken, r.ExpiresIn}
	if !r.ScopesUnreported {
		paths = append(paths, r.Scopes)
	} else if r.Scopes != "" {
		return fmt.Errorf("token scopes conflict with scopes_unreported")
	}
	for _, p := range paths {
		if !validPointer(p) {
			return fmt.Errorf("invalid token pointer")
		}
	}
	for i := 0; i < len(paths); i++ {
		for j := i + 1; j < len(paths); j++ {
			if overlapPointer(paths[i], paths[j]) {
				return fmt.Errorf("token selectors overlap")
			}
		}
	}
	return validateChecks(r.Checks)
}

// MaxFacts bounds the public values one OAuth authorization can bind to a connection.
const MaxFacts = 16

// validateInitialResponse keeps bound facts and the token-response account label public:
// they come only from the initial exchange and never select its credentials. Declaring
// scopes unreported there, proven by checks, covers refreshes too.
func validateInitialResponse(a AuthMethod) error {
	r := ResponseDefaults(a.TokenResponse)
	if len(a.RefreshResponse.Facts) > 0 || a.RefreshResponse.Label != "" || a.RefreshResponse.ScopesUnreported {
		return fmt.Errorf("refresh_response forbids facts, label and scopes_unreported")
	}
	if r.ScopesUnreported && len(r.Checks) == 0 {
		return fmt.Errorf("token_response.scopes_unreported requires checks that prove the grant")
	}
	if len(a.FactNames()) > MaxFacts {
		return fmt.Errorf("OAuth authorization allows at most %d facts", MaxFacts)
	}
	if r.Label != "" && a.Account != nil {
		return fmt.Errorf("token_response.label conflicts with account")
	}
	pointers := mapValues(r.Facts)
	if r.Label != "" {
		pointers = append(pointers, r.Label)
	}
	for name := range r.Facts {
		if !nameRE.MatchString(name) || name == "access_token" || name == "refresh_token" {
			return fmt.Errorf("invalid or reserved OAuth fact name %s", name)
		}
	}
	for _, p := range pointers {
		if !validPointer(p) || targetsCredentials(p, r) {
			return fmt.Errorf("OAuth facts and label require pointers outside credentials")
		}
	}
	return nil
}
func (m *Manifest) validateOAuth(key string, a AuthMethod, used map[string]bool) error {
	if a.Brand != "" && !slices.Contains(Brands, a.Brand) {
		return fmt.Errorf("invalid brand")
	}
	if e := HTTPSURL(a.AuthorizeURL, false); e != nil {
		return e
	}
	if e := HTTPSURL(a.TokenURL, false); e != nil {
		return e
	}
	if e := m.template(a.ClientID, "client_id", used); e != nil {
		return e
	}
	if a.ClientAuth == "" {
		a.ClientAuth = "basic"
	}
	if a.PKCE == "" {
		a.PKCE = "S256"
	}
	if a.ScopeParameter == "" {
		a.ScopeParameter = "scope"
	}
	switch a.ClientAuth {
	case "basic", "body":
		if e := m.template(a.ClientSecret, "client_secret", used); e != nil {
			return e
		}
		if clientOwner(a.ClientSecret) != clientOwner(a.ClientID) {
			return fmt.Errorf("OAuth client ID and secret must have the same owner")
		}
	case "none":
		if a.ClientSecret != "" || a.PKCE != "S256" {
			return fmt.Errorf("public clients require PKCE and no client_secret")
		}
	default:
		return fmt.Errorf("invalid client_auth")
	}
	if a.PKCE != "S256" && a.PKCE != "none" {
		return fmt.Errorf("invalid pkce")
	}
	if a.TokenEncoding != "" && a.TokenEncoding != "form" && a.TokenEncoding != "json" {
		return fmt.Errorf("invalid token_encoding")
	}
	if err := ValidateTokenHeaders(a.TokenHeaders); err != nil {
		return err
	}
	if !paramRE.MatchString(a.ScopeParameter) || reservedParams[a.ScopeParameter] {
		return fmt.Errorf("invalid scope_parameter")
	}
	if e := m.validateScopes(a.Scopes, used); e != nil {
		return e
	}
	for mode, params := range map[string]map[string]string{"public": a.AuthorizeParams, "token": a.TokenParams, "refresh": a.RefreshParams} {
		for k, v := range params {
			if !paramRE.MatchString(k) || reservedParams[k] || k == "scope" || k == a.ScopeParameter {
				return fmt.Errorf("reserved or invalid OAuth parameter %s", k)
			}
			sink := mode
			if sink == "refresh" {
				sink = "token"
			}
			if e := m.template(v, sink, used); e != nil {
				return e
			}
		}
	}
	if e := validateResponse(a.TokenResponse); e != nil {
		return e
	}
	if e := validateResponse(a.RefreshResponse); e != nil {
		return e
	}
	if e := validateInitialResponse(a); e != nil {
		return e
	}
	if e := validateCallbackQuery(a); e != nil {
		return e
	}
	if e := m.validateAccount(a, used); e != nil {
		return e
	}
	if e := validateAccountURL(key, a); e != nil {
		return e
	}
	if s := a.Shared; s != nil {
		if e := HTTPSURL(s.URL, true); e != nil {
			return e
		}
		if s.Method != "" && s.Method != "GET" && s.Method != "POST" || s.Method == "GET" && s.Body != nil {
			return fmt.Errorf("invalid shared method")
		}
		if !validPointer(s.Items) {
			return fmt.Errorf("invalid shared items pointer")
		}
		for _, v := range s.Body {
			if _, e := scalarString(v); e != nil {
				return fmt.Errorf("shared body values must be scalars")
			}
		}
		if e := m.validateHeaders(s.Headers, used); e != nil {
			return e
		}
	}
	return nil
}

func (m *Manifest) validateScopes(groups []ScopeGroup, used map[string]bool) error {
	for _, g := range groups {
		if len(g.Values) == 0 {
			return fmt.Errorf("empty scope group")
		}
		seen := map[string]bool{}
		for _, s := range g.Values {
			if s == "" || seen[s] || strings.Contains(s, "{{") {
				return fmt.Errorf("invalid scope")
			}
			seen[s] = true
		}
		if e := m.validatePredicate(g.If, "scope", used); e != nil {
			return e
		}
	}
	return nil
}

func validateCallbackQuery(a AuthMethod) error {
	if a.CallbackQuery == nil {
		return nil
	}
	if len(a.CallbackQuery.Facts) == 0 {
		return fmt.Errorf("callback_query requires facts")
	}
	for name, param := range a.CallbackQuery.Facts {
		if !nameRE.MatchString(name) || name == "access_token" || name == "refresh_token" {
			return fmt.Errorf("invalid or reserved OAuth fact name %s", name)
		}
		if !paramRE.MatchString(param) || reservedParams[param] || reservedCallbackParams[param] {
			return fmt.Errorf("reserved or invalid callback parameter %s", param)
		}
		_, token := a.TokenResponse.Facts[name]
		account := false
		if a.Account != nil {
			_, account = a.Account.Facts[name]
		}
		if token || account {
			return fmt.Errorf("OAuth fact %s has multiple sources", name)
		}
	}
	if a.Account == nil {
		return fmt.Errorf("callback_query facts require an account request that verifies them")
	}
	return nil
}

// validateAccountURL keeps the account request's origin literal. Its path may
// name this method's callback facts, whose values Houston checks against
// CallbackFactValue, as whole segments, and must name every one: a successful
// request with the new token then proves the provider granted access to the
// identity the browser reported.
func validateAccountURL(key string, a AuthMethod) error {
	if a.Account == nil {
		return nil
	}
	parts, err := parseTemplate(a.Account.URL)
	if err != nil {
		return err
	}
	var sample strings.Builder
	named := map[string]bool{}
	for i, part := range parts {
		if len(part.refs) == 0 {
			sample.WriteString(part.text)
			continue
		}
		p := strings.Split(part.refs[0], ".")
		if len(part.refs) != 1 || len(p) != 3 || p[0] != "auth" || p[1] != key || a.CallbackFacts()[p[2]] == "" {
			return fmt.Errorf("account URL may only name this method's callback facts")
		}
		before := sample.String()
		rest, literal := strings.CutPrefix(before, "https://")
		next := ""
		if i+1 < len(parts) {
			next = parts[i+1].text
		}
		if !literal || strings.Index(rest, "/") < 1 || !strings.HasSuffix(before, "/") || strings.Contains(before, "?") || i+1 < len(parts) && !strings.HasPrefix(next, "/") && !strings.HasPrefix(next, "?") {
			return fmt.Errorf("account URL facts must fill whole path segments")
		}
		named[p[2]] = true
		sample.WriteString("value")
	}
	if e := HTTPSURL(sample.String(), true); e != nil {
		return e
	}
	for name := range a.CallbackFacts() {
		if !named[name] {
			return fmt.Errorf("account URL must use callback fact %s", name)
		}
	}
	return nil
}

func (m *Manifest) validateAccount(a AuthMethod, used map[string]bool) error {
	if a.Account != nil {
		c := a.Account
		if c.Method != "" && c.Method != "GET" && c.Method != "POST" {
			return fmt.Errorf("invalid account method")
		}
		if !validPointer(c.Label) {
			return fmt.Errorf("invalid account label pointer")
		}
		if e := validateChecks(c.Checks); e != nil {
			return e
		}
		if e := m.validateHeaders(c.Headers, used); e != nil {
			return e
		}
		for name, pointer := range c.Facts {
			if !nameRE.MatchString(name) || name == "access_token" || name == "refresh_token" || !validPointer(pointer) {
				return fmt.Errorf("invalid OAuth account fact %s", name)
			}
			if _, duplicate := a.TokenResponse.Facts[name]; duplicate {
				return fmt.Errorf("OAuth fact %s has multiple sources", name)
			}
		}
		for _, header := range c.Headers {
			refs, _ := TemplateReferences(header.Value)
			for _, ref := range refs {
				parts := strings.Split(ref, ".")
				if method, oauth := m.oauthMethod(ref); oauth && len(parts) == 3 && method.Account != nil {
					if _, unavailable := method.Account.Facts[parts[2]]; unavailable {
						return fmt.Errorf("account headers cannot use facts from the account response")
					}
				}
			}
		}
		for k, p := range c.Bindings {
			if _, ok := a.AuthorizeParams[k]; !ok || !validPointer(p) {
				return fmt.Errorf("invalid account binding")
			}
		}
		for _, r := range []TokenResponse{ResponseDefaults(a.TokenResponse), ResponseDefaults(a.RefreshResponse)} {
			for _, p := range append(append([]string{c.Label}, mapValues(c.Bindings)...), mapValues(c.Facts)...) {
				if targetsCredentials(p, r) {
					return fmt.Errorf("account metadata targets credentials")
				}
			}
		}
	}
	return nil
}

func (m *Manifest) validateComposio(a AuthMethod, used map[string]bool) error {
	if a.Account != nil && len(a.Account.Facts) > 0 {
		return fmt.Errorf("account facts require OAuth")
	}
	if err := validateAccountURL("", a); err != nil {
		return err
	}
	if a.Brand != "" && !slices.Contains(Brands, a.Brand) {
		return fmt.Errorf("invalid brand")
	}
	if !brokerAppRE.MatchString(a.App) {
		return fmt.Errorf("Composio app must be a literal slug")
	}
	for _, input := range []struct{ value, mode string }{{a.AuthConfigID, "client_id"}, {a.APIKey, "client_secret"}} {
		if err := m.template(input.value, input.mode, used); err != nil {
			return err
		}
		if clientOwner(input.value) != "publisher" {
			return fmt.Errorf("Composio API key and auth config must be publisher-owned")
		}
	}
	if err := m.validateAccount(a, used); err != nil {
		return err
	}
	if a.Account != nil {
		if a.Account.Method != "" && a.Account.Method != "GET" {
			return fmt.Errorf("Composio account lookup must use GET")
		}
		for _, header := range a.Account.Headers {
			refs, _ := TemplateReferences(header.Value)
			for _, ref := range refs {
				field, err := m.reference(ref)
				if err != nil || field.Type == "secret" {
					return fmt.Errorf("Composio account headers cannot contain credentials")
				}
			}
		}
	}
	// The broker can attach account credentials to every allowed destination.
	// Keep those destinations controlled by the publication, as for OAuth tokens.
	for _, rule := range m.Proxy {
		if err := m.publisherRecipient([]string{a.APIKey}, rule.Match.Host); err != nil {
			return err
		}
	}
	return nil
}
func mapValues(m map[string]string) []string {
	v := []string{}
	for _, s := range m {
		v = append(v, s)
	}
	return v
}
func ValidHost(host string) bool {
	if host == "" || strings.ContainsAny(host, "/@?#\\\x00") || strings.IndexFunc(host, unicode.IsSpace) >= 0 {
		return false
	}
	if net.ParseIP(host) != nil {
		return true
	}
	if strings.Contains(host, ":") || len(host) > 253 {
		return false
	}
	for _, label := range strings.Split(strings.TrimSuffix(host, "."), ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return false
		}
		for _, c := range label {
			if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-') {
				return false
			}
		}
	}
	return true
}

// checkPresence preserves the distinction between omitted optional members and
// explicit invalid empty values that plain Go zero values cannot represent.
func checkPresence(data []byte) error {
	var root map[string]any
	d := json.NewDecoder(strings.NewReader(string(data)))
	d.UseNumber()
	if e := d.Decode(&root); e != nil {
		return e
	}
	if limits, ok := root["rate_limits"].(map[string]any); ok {
		for name, raw := range limits {
			if limit, ok := raw.(map[string]any); ok {
				for _, field := range []string{"label", "period_seconds"} {
					if _, ok := limit[field]; !ok {
						return fmt.Errorf("rate_limits.%s.%s is required", name, field)
					}
				}
				for _, scope := range []string{"connection", "user"} {
					if bounds, ok := limit[scope].(map[string]any); ok {
						for _, field := range []string{"min", "max", "default"} {
							if _, ok := bounds[field]; !ok {
								return fmt.Errorf("rate_limits.%s.%s.%s is required", name, scope, field)
							}
						}
					}
				}
			}
		}
	}
	var walk func(any, string) error
	walk = func(v any, p string) error {
		switch x := v.(type) {
		case map[string]any:
			// Dictionary keys (including a valid HTTP header named "if") are
			// declarations, not predicate properties. Their values still recurse.
			parts := strings.Split(p, ".")
			dictionary := p == "manifest.rate_limits" || p == "manifest.config" || p == "manifest.publisher" || p == "manifest.auth" ||
				p == "manifest.proxy[].match.header" || p == "manifest.proxy[].action.headers.set" ||
				p == "manifest.proxy[].action.query" || p == "manifest.connection_label[].request.headers" || p == "manifest.connection_label[].request.body" ||
				len(parts) == 4 && parts[1] == "auth" && (parts[3] == "config" || parts[3] == "setup_params") ||
				len(parts) == 5 && parts[1] == "auth" && (parts[3] == "account" || parts[3] == "shared") && (parts[4] == "headers" || parts[4] == "body")
			for k, v := range x {
				if k == "if" && !dictionary {
					if s, ok := v.(string); !ok || s == "" {
						return fmt.Errorf("%s.if: predicate required", p)
					}
				}
				if e := walk(v, p+"."+k); e != nil {
					return e
				}
			}
		case []any:
			for _, v := range x {
				if e := walk(v, p+"[]"); e != nil {
					return e
				}
			}
		}
		return nil
	}
	if e := walk(root, "manifest"); e != nil {
		return e
	}
	if v, ok := root["verification_key"]; ok && v == "" {
		return fmt.Errorf("verification_key must be nonempty")
	}
	if v, ok := root["icon"]; ok && v == "" {
		return fmt.Errorf("icon must be nonempty")
	}
	if rules, ok := root["connection_label"].([]any); ok {
		for _, value := range rules {
			rule, _ := value.(map[string]any)
			if _, hasValue := rule["value"]; hasValue {
				if _, hasSelect := rule["select"]; hasSelect {
					return fmt.Errorf("connection label select requires request")
				}
			}
			if request, ok := rule["request"].(map[string]any); ok {
				if method, exists := request["method"]; exists && method == "" {
					return fmt.Errorf("connection label method must be nonempty")
				}
			}
		}
	}
	var fields func(any) error
	fields = func(v any) error {
		m, ok := v.(map[string]any)
		if !ok {
			return nil
		}
		for _, v := range m {
			f, ok := v.(map[string]any)
			if !ok {
				continue
			}
			t, _ := f["type"].(string)
			if t == "markdown" {
				for key := range f {
					if key != "type" && key != "content" && key != "if" && key != "order" && key != "advanced" {
						return fmt.Errorf("markdown does not accept %s", key)
					}
				}
			} else if _, ok := f["content"]; ok {
				return fmt.Errorf("content requires markdown")
			}
			if value, ok := f["generate"]; ok && (value != "ssh_key" || t != "secret") {
				return fmt.Errorf("generate requires ssh_key on a secret")
			}
			if _, ok := f["multiline"]; ok {
				if t != "string" && t != "secret" || f["display"] == "masked" {
					return fmt.Errorf("multiline requires a plain string or secret without options")
				}
				if _, ok := f["options"]; ok {
					return fmt.Errorf("multiline forbidden with options")
				}
			}
			if value, ok := f["format"]; ok {
				_, options := f["options"]
				display, _ := f["display"].(string)
				if !formatFits(fmt.Sprint(value), t, f["multiline"] == true, options, display) {
					return errFormat
				}
			}
			for _, k := range []string{"placeholder", "placeholder_rules", "min_length", "max_length"} {
				if (k == "placeholder" || k == "placeholder_rules") && (t == "integer" || t == "number") {
					continue
				}
				if _, ok := f[k]; ok && t != "string" && t != "secret" {
					return fmt.Errorf("%s forbidden for %s", k, t)
				}
			}
			if _, ok := f["display"]; ok {
				if t != "string" || f["display"] == "" {
					return fmt.Errorf("invalid display")
				}
				if _, ok := f["options"]; ok && f["display"] != "segmented" {
					return fmt.Errorf("display forbidden with options")
				}
			}
		}
		return nil
	}
	if e := fields(root["config"]); e != nil {
		return e
	}
	if e := fields(root["publisher"]); e != nil {
		return e
	}
	if auth, ok := root["auth"].(map[string]any); ok {
		for _, v := range auth {
			a, ok := v.(map[string]any)
			if !ok {
				continue
			}
			typ, _ := a["type"].(string)
			if typ == "manual" {
				for k := range a {
					switch k {
					case "if", "type", "label", "description", "order", "config", "availability", "setup_url", "setup_params":
					default:
						return fmt.Errorf("manual method forbids %s", k)
					}
				}
				if e := fields(a["config"]); e != nil {
					return e
				}
			} else if typ == "oauth2" {
				for _, field := range []string{"api_key", "auth_config_id", "app", "setup_url", "setup_params"} {
					if _, exists := a[field]; exists {
						return fmt.Errorf("OAuth forbids %s", field)
					}
				}
				if _, ok := a["config"]; ok {
					return fmt.Errorf("OAuth forbids config")
				}
				for _, k := range []string{"brand", "client_auth", "token_encoding", "pkce", "scope_parameter", "scope_separator"} {
					if v, ok := a[k]; ok && v == "" {
						return fmt.Errorf("%s must be nonempty", k)
					}
				}
				for _, k := range []string{"token_response", "refresh_response"} {
					if r, ok := a[k].(map[string]any); ok {
						for _, p := range []string{"access_token", "refresh_token", "expires_in", "scopes", "label"} {
							if v, ok := r[p]; ok && v == "" {
								return fmt.Errorf("empty token selector")
							}
						}
					}
				}
			} else if typ == "composio" {
				for field := range a {
					switch field {
					case "if", "type", "label", "description", "order", "brand", "availability", "api_key", "auth_config_id", "app", "account":
					default:
						return fmt.Errorf("Composio method forbids %s", field)
					}
				}
			}
		}
	}

	if proxies, ok := root["proxy"].([]any); ok {
		for _, v := range proxies {
			p, ok := v.(map[string]any)
			if !ok {
				continue
			}
			match, ok := p["match"].(map[string]any)
			if !ok {
				return fmt.Errorf("proxy match required")
			}
			action, ok := p["action"].(map[string]any)
			if !ok {
				return fmt.Errorf("proxy action required")
			}
			if match["protocol"] != "http" {
				for _, key := range []string{"host", "method", "path", "opaque_path_parameters", "header"} {
					if _, exists := match[key]; exists {
						return fmt.Errorf("native protocol forbids HTTP filters")
					}
				}
				for _, key := range []string{"headers", "query", "body", "rewrite", "basic_auth"} {
					if _, exists := action[key]; exists {
						return fmt.Errorf("native protocol forbids HTTP actions")
					}
				}
			}
			if c, ok := action["connection"].(map[string]any); ok {
				if _, exists := c["password"]; !exists {
					return fmt.Errorf("connection password required")
				}
			}
		}
	}
	return nil
}

// clientOwner returns the settings source ("publisher" or "config") of an exact OAuth client reference.
func clientOwner(s string) string {
	refs, e := TemplateReferences(s)
	if e != nil || len(refs) != 1 {
		return ""
	}
	owner, _, _ := strings.Cut(refs[0], ".")
	if owner != "publisher" && owner != "config" {
		return ""
	}
	return owner
}

// PublisherClient reports whether the publication, not each connection, owns the OAuth client.
// Its connections share one registered redirect URI per publication.
func (a AuthMethod) PublisherClient() bool {
	return a.Type == "composio" || clientOwner(a.ClientID) == "publisher"
}

// oauthMethod returns the OAuth method an auth.<method>[.<field>] reference names.
func (m *Manifest) oauthMethod(ref string) (AuthMethod, bool) {
	p := strings.Split(ref, ".")
	if len(p) < 2 || p[0] != "auth" || m.Auth[p[1]].Type != "oauth2" {
		return AuthMethod{}, false
	}
	return m.Auth[p[1]], true
}

// targetsCredentials reports whether pointer p selects or contains a token in r.
func targetsCredentials(p string, r TokenResponse) bool {
	return overlapPointer(p, r.AccessToken) || overlapPointer(p, r.RefreshToken)
}

// oauthFact reports whether ref names an identity captured during authorization.
func (m *Manifest) oauthFact(ref string) bool {
	p := strings.Split(ref, ".")
	a, oauth := m.oauthMethod(ref)
	return oauth && len(p) == 3 && a.HasFact(p[2])
}
