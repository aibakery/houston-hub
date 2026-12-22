package manifest

import (
	"encoding/json"
	"reflect"
	"slices"
	"strings"
)

// Schema derives property names and JSON shapes from the same Go definitions as
// Parse. Cross-field graph, reference/sink, and lifecycle checks remain normative
// parser/runtime checks; JSON Schema alone cannot establish those boundaries.
func Schema() ([]byte, error) {
	defs := map[string]any{}
	var schemaType func(reflect.Type) map[string]any
	schemaType = func(t reflect.Type) map[string]any {
		if t.Kind() == reflect.Pointer {
			return schemaType(t.Elem())
		}
		switch t.Kind() {
		case reflect.Interface:
			return map[string]any{"type": []string{"string", "boolean", "number"}}
		case reflect.String:
			return map[string]any{"type": "string"}
		case reflect.Bool:
			return map[string]any{"type": "boolean"}
		case reflect.Int, reflect.Int64:
			return map[string]any{"type": "integer", "minimum": -MaxInteger, "maximum": MaxInteger}
		case reflect.Float64:
			return map[string]any{"type": "number"}
		case reflect.Slice:
			return map[string]any{"type": "array", "items": schemaType(t.Elem())}
		case reflect.Map:

			return map[string]any{"type": "object", "additionalProperties": schemaType(t.Elem())}
		case reflect.Struct:
			name := t.Name()
			if _, ok := defs[name]; !ok {
				defs[name] = nil
				props := map[string]any{}
				required := []string{}
				for i := 0; i < t.NumField(); i++ {
					f := t.Field(i)
					tag := strings.Split(f.Tag.Get("json"), ",")
					if tag[0] == "" || tag[0] == "-" {
						continue
					}
					props[tag[0]] = schemaType(f.Type)
					if len(tag) == 1 {
						required = append(required, tag[0])
					}
				}
				defs[name] = map[string]any{"type": "object", "additionalProperties": false, "properties": props, "required": required}
			}
			return map[string]any{"$ref": "#/$defs/" + name}
		}
		panic("unsupported manifest schema type")
	}
	schemaType(reflect.TypeOf(Manifest{}))
	def := func(n string) map[string]any { return defs[n].(map[string]any) }
	props := func(n string) map[string]any { return def(n)["properties"].(map[string]any) }
	enum := func(n, k string, values ...string) { p := props(n)[k].(map[string]any); p["enum"] = values }
	def("BodyAction")["oneOf"] = []any{map[string]any{"required": []string{"xml"}}, map[string]any{"required": []string{"json"}}}
	enum("XMLSignature", "algorithm", "md5_upper")
	props("XMLName")["name"].(map[string]any)["pattern"] = xmlLocalName.String()
	for _, item := range []struct {
		name, field string
		min, max    int
	}{{"XMLBody", "set", 1, 32}, {"XMLBody", "signatures", 1, 1}, {"XMLSignature", "fields", 1, 128}, {"XMLSignature", "path", 1, 64}, {"XMLSet", "path", 1, 64}, {"JSONBody", "set", 1, 32}} {
		p := props(item.name)[item.field].(map[string]any)
		p["minItems"], p["maxItems"] = item.min, item.max
	}
	enum("Field", "type", "string", "boolean", "integer", "number", "secret", "markdown")
	enum("Field", "display", "plain", "masked", "segmented")
	props("Field")["display"].(map[string]any)["description"] = "segmented requires an explicit nonempty string default naming an unconditional option. Other options and the field itself may be conditional."
	enum("Field", "format", formats...)
	enum("Field", "generate", "ssh_key")
	enum("AuthMethod", "type", "manual", "oauth2", "composio")
	enum("AuthAvailability", "status", "available", "preview", "disabled")
	props("HeaderActions")["set"].(map[string]any)["additionalProperties"] = map[string]any{"oneOf": []any{map[string]any{"type": "string"}, map[string]any{"$ref": "#/$defs/HeaderValue"}}}
	enum("AuthMethod", "client_auth", "basic", "body", "none")
	enum("AuthMethod", "token_encoding", "form", "json")
	enum("AuthMethod", "pkce", "S256", "none")
	enum("AuthMethod", "brand", Brands...)
	enum("OAuthAccount", "method", "GET", "POST")
	enum("OAuthShared", "method", "GET", "POST")
	enum("ConnectionLabelRequest", "method", "GET", "POST")
	enum("ResponseCheck", "op", "exists", "equals")
	enum("ProxyMatch", "protocol", "http", "postgres", "mysql", "clickhouse", "redis", "imap", "sftp", "ftp", "smb", "nfs", "filesystem")
	enum("Proxy", "scope", "filesystem")
	enum("Manifest", "icon", "icon.svg", "icon.png")
	props("ProxyMatch")["opaque_path_parameters"].(map[string]any)["minItems"] = 1
	props("ProxyMatch")["opaque_path_parameters"].(map[string]any)["uniqueItems"] = true
	props("ProxyMatch")["opaque_path_parameters"].(map[string]any)["items"] = map[string]any{"type": "string", "pattern": `^(\*|[A-Za-z_][A-Za-z0-9_]*)$`}
	props("ProxyMatch")["colon_path_parameters"].(map[string]any)["minItems"] = 1
	props("ProxyMatch")["colon_path_parameters"].(map[string]any)["uniqueItems"] = true
	props("ProxyMatch")["colon_path_parameters"].(map[string]any)["items"] = map[string]any{"type": "string", "pattern": `^[A-Za-z_][A-Za-z0-9_]*$`}
	props("ProxyMatch")["colon_path_parameters"].(map[string]any)["description"] = "Placeholder names whose values may contain a colon, plain or percent-encoded, such as a URN; other placeholders, bare or before a {name}:verb suffix, refuse colons. Opaque parameters already accept colons and cannot be repeated here."
	props("Manifest")["schema_version"] = map[string]any{"const": SchemaVersion}
	def("Manifest")["anyOf"] = []any{
		map[string]any{"required": []string{"files"}},
		map[string]any{"required": []string{"volumes"}, "properties": map[string]any{"volumes": map[string]any{"minProperties": 1}}},
	}
	props("Manifest")["files"].(map[string]any)["description"] = "Optional Luau entrypoints for functions. Required when no native filesystem binding is declared; omit for native-only connectors."
	props("Manifest")["help"].(map[string]any)["maxLength"] = 64 << 10
	props("Manifest")["help"].(map[string]any)["description"] = "Literal connector help, bounded to 64 KiB UTF-8. Prepended to configured Lua help, followed by native filesystem guidance when applicable; never template-resolved."
	props("Manifest")["access"].(map[string]any)["maxItems"] = MaxAccessRows
	props("Manifest")["access"].(map[string]any)["description"] = "The access matrix: rows the user sets to one level each, ordered by display. Predicates read them with {{ allows access.<row> \"<level>\" }}; is access.<row> is allowed only on scope groups."
	props("AccessRow")["name"].(map[string]any)["pattern"] = nameRE.String()
	props("AccessRow")["levels"].(map[string]any)["minItems"] = 2
	props("AccessRow")["levels"].(map[string]any)["maxItems"] = MaxAccessLevels
	props("AccessRow")["levels"].(map[string]any)["items"] = map[string]any{"allOf": []any{map[string]any{"$ref": "#/$defs/Option"}, map[string]any{"properties": map[string]any{"if": false}}}}
	props("AccessRow")["levels"].(map[string]any)["description"] = "Levels from least to most access; none, when present, comes first."
	props("AccessRow")["if"].(map[string]any)["description"] = "Optional predicate. When false, the row is hidden and resolves to none, regardless of submitted or saved access. Requires a none level."
	props("Option")["if"].(map[string]any)["description"] = "Field options only. Public predicate controlling eligibility. A previously selected declared option that becomes inactive falls back to the field's eligible default; unknown values are rejected."
	props("AuthMethod")["setup_url"].(map[string]any)["description"] = "Manual methods only: a literal HTTPS link where people create the credential."
	props("AuthMethod")["setup_params"].(map[string]any)["description"] = "Manual methods only: query parameter to access row; the link carries each row's level except none."
	props("Manifest")["warning"].(map[string]any)["description"] = "Markdown notice shown prominently wherever people set up or review this connector, such as a pending provider approval that affects their experience."
	props("Manifest")["rate_limits"].(map[string]any)["propertyNames"] = map[string]any{"pattern": nameRE.String()}
	props("Manifest")["rate_limits"].(map[string]any)["maxProperties"] = 64
	props("Manifest")["rate_limits"].(map[string]any)["description"] = "Connection budgets consumed explicitly by connector code. Zero blocks consumption. Changes do not require reconnecting."
	props("Manifest")["volumes"].(map[string]any)["propertyNames"] = map[string]any{"pattern": volumeObjectPattern, "not": map[string]any{"anyOf": []any{
		map[string]any{"pattern": "^(" + strings.Join(reservedVolumeRoots, "|") + `)(\.|$)`},
		map[string]any{"pattern": `\.(` + strings.Join(reservedVolumeMembers, "|") + `)(\.|$)`},
	}}}
	props("Manifest")["volumes"].(map[string]any)["maxProperties"] = MaxVolumes
	props("Manifest")["volumes"].(map[string]any)["description"] = "Native filesystem bindings by connection object path; '.' binds the connection itself. Bindings narrow the configured native storage root and grant no additional access."
	props("Volume")["native"] = map[string]any{"const": "storage"}
	props("Volume")["root"].(map[string]any)["minLength"] = 1
	props("Volume")["root"].(map[string]any)["maxLength"] = 4096
	props("Volume")["root"].(map[string]any)["description"] = "Canonical relative subdirectory of the configured native root, or '.'. Static only; templates, absolute paths and parent traversal are forbidden."
	props("RateLimit")["optional"].(map[string]any)["description"] = "Allow users to disable this budget. Budgets are enabled by default."
	props("RateLimit")["period_seconds"].(map[string]any)["description"] = "Default window duration in seconds; users may edit it from 1 second to 365 days. Existing windows retain their reset time."
	props("RateLimit")["label"].(map[string]any)["minLength"] = 1
	props("RateLimit")["if"].(map[string]any)["description"] = "Presentation-only predicate over public config and access. Hidden budgets remain enforced."
	def("RateLimit")["anyOf"] = []any{map[string]any{"required": []string{"connection"}}, map[string]any{"required": []string{"user"}}}
	for _, field := range []string{"min", "max", "default"} {
		props("RateLimitBounds")[field].(map[string]any)["minimum"] = 0
	}
	props("RateLimit")["period_seconds"].(map[string]any)["minimum"] = 1
	props("RateLimit")["period_seconds"].(map[string]any)["maximum"] = MaxRateLimitPeriodSeconds
	props("Manifest")["connection_label"].(map[string]any)["description"] = "Optional presentation rules. The first matching rule is the only source; absent, empty or failed results show no label. Rules never alter authorization or connection readiness."
	props("ConnectionLabelRule")["value"].(map[string]any)["description"] = "Literal or template using public connection config or selected auth fields; secrets and publisher fields are forbidden."
	props("ConnectionLabelRequest")["url"].(map[string]any)["description"] = "HTTPS URL with a literal scheme and optional public connection references. Publisher credentials require a publisher-controlled recipient."
	props("Manifest")["connections"].(map[string]any)["enum"] = ConnectionPolicies
	props("Manifest")["connections"].(map[string]any)["description"] = "Which connections Houston accepts: personal-only, shared-only, or unrestricted (the default). Set personal-only when the provider forbids sharing one person's authorization with other users."
	props("Manifest")["private_networks"].(map[string]any)["description"] = "Let connections reach their host through a workspace private network. Requires a required config field with format host and no if that a rule uses whole, as match.host or the host of its database or storage action; only postgres, mysql, clickhouse, redis, sftp, ftp, smb, nfs and http rules; and no OAuth or Composio method."
	for _, nk := range [][2]string{{"Manifest", "files"}, {"Manifest", "proxy"}, {"Field", "options"}, {"ScopeGroup", "values"}, {"ProxyMatch", "host"}, {"ProxyMatch", "method"}, {"ProxyMatch", "path"}} {
		props(nk[0])[nk[1]].(map[string]any)["minItems"] = 1
	}
	for _, nk := range [][2]string{{"Manifest", "files"}, {"ScopeGroup", "values"}, {"ProxyMatch", "host"}, {"ProxyMatch", "method"}, {"ProxyMatch", "path"}, {"HeaderActions", "remove"}} {
		props(nk[0])[nk[1]].(map[string]any)["uniqueItems"] = true
	}
	for _, nk := range [][2]string{{"Manifest", "name"}, {"Manifest", "verification_key"}, {"Field", "label"}, {"Option", "value"}, {"Option", "label"}, {"AuthMethod", "label"}, {"AuthMethod", "scope_separator"}, {"AuthMethod", "scope_parameter"}} {
		props(nk[0])[nk[1]].(map[string]any)["minLength"] = 1
	}
	for _, nk := range [][2]string{{"Manifest", "config"}, {"Manifest", "publisher"}, {"Manifest", "auth"}, {"AuthMethod", "config"}} {
		props(nk[0])[nk[1]].(map[string]any)["propertyNames"] = map[string]any{"pattern": nameRE.String()}
	}
	for _, n := range []string{"Field", "AuthMethod", "ScopeGroup", "Proxy", "HeaderValue", "ConnectionLabelRule", "SMTPSubmission"} {
		props(n)["if"].(map[string]any)["pattern"] = `^\s*\{\{.+\}\}\s*$`
	}
	props("Field")["min_length"].(map[string]any)["minimum"] = 0
	props("Field")["advanced"].(map[string]any)["description"] = "Place this field in the collapsed Advanced section. Presentation only: defaults, validation and saved values still apply."
	props("Field")["max_length"].(map[string]any)["minimum"] = 0

	props("ProxyMatch")["method"].(map[string]any)["items"] = map[string]any{"type": "string", "enum": slices.Clone(allMethods)}
	props("ProxyMatch")["header"].(map[string]any)["additionalProperties"] = map[string]any{"oneOf": []any{map[string]any{"type": "string"}, map[string]any{"const": true}}}
	props("ProxyMatch")["host"].(map[string]any)["description"] = "Hostnames with optional ports; HTTPS only. Leading *. matches subdomains, not the base host. A template such as {{config.host}} renders one exact origin per connection."

	props("ProxyMatch")["path"].(map[string]any)["description"] = "Path patterns. A whole segment such as {{auth.oauth.team_id}} names one declared OAuth fact, rendered per connection. {name}:verb matches a custom method, such as /items/{id}:archive."
	props("TokenResponse")["facts"].(map[string]any)["propertyNames"] = map[string]any{"pattern": nameRE.String(), "not": map[string]any{"enum": []string{"access_token", "refresh_token"}}}
	props("TokenResponse")["facts"].(map[string]any)["maxProperties"] = MaxFacts
	props("TokenResponse")["facts"].(map[string]any)["description"] = "Public string values from the initial token response, bound to the connection; method oauth exposes fact team_id as {{auth.oauth.team_id}}."
	props("OAuthAccount")["facts"].(map[string]any)["propertyNames"] = map[string]any{"pattern": nameRE.String(), "not": map[string]any{"enum": []string{"access_token", "refresh_token"}}}
	props("OAuthAccount")["facts"].(map[string]any)["maxProperties"] = MaxFacts
	props("OAuthAccount")["facts"].(map[string]any)["description"] = "Public string identities from the verified account response, bound to the connection. Names must differ from token_response.facts; at most 16 facts total. Refresh preserves them and reconnect cannot replace them."
	props("CallbackQuery")["facts"].(map[string]any)["propertyNames"] = map[string]any{"pattern": nameRE.String(), "not": map[string]any{"enum": []string{"access_token", "refresh_token"}}}
	props("CallbackQuery")["facts"].(map[string]any)["additionalProperties"] = map[string]any{"type": "string", "pattern": paramRE.String()}
	props("CallbackQuery")["facts"].(map[string]any)["minProperties"] = 1
	props("CallbackQuery")["facts"].(map[string]any)["maxProperties"] = MaxFacts
	props("CallbackQuery")["facts"].(map[string]any)["description"] = "Facts the provider returns as query parameters on the authorization redirect, mapped to the parameter name, such as {\"realm_id\": \"realmId\"}. Values are 1 to 256 letters, digits, underscores or hyphens. The account URL must use every callback fact as a whole path segment, so authorization succeeds only when the new token reaches that identity."
	props("OAuthAccount")["url"].(map[string]any)["description"] = "HTTPS URL with a literal origin. Path segments may name this method's callback facts, such as https://api.example.com/v1/{{auth.oauth.realm_id}}/profile."
	props("TokenResponse")["label"].(map[string]any)["description"] = "Account label from the initial token response, when no account request is declared."
	props("TokenResponse")["scopes_unreported"].(map[string]any)["description"] = "token_response only: the provider reports granted scopes unreliably, so Houston keeps the requested scopes on the exchange and the previous ones on refresh. Requires checks that prove the grant; forbids scopes."

	props("AuthMethod")["config"].(map[string]any)["minProperties"] = 1
	props("AuthMethod")["hide_scopes"].(map[string]any)["description"] = "Hide the requested-permissions section in the connection form. Defaults to false. Presentation only: requested scopes and grant validation are unchanged."
	// Conditional requirements mirror discriminated unions without adding aliases.
	condition := func(key string, value any) map[string]any {
		return map[string]any{"properties": map[string]any{key: map[string]any{"const": value}}, "required": []string{key}}
	}
	forbid := func(keys ...string) map[string]any {
		p := map[string]any{}
		for _, k := range keys {
			p[k] = false
		}
		return map[string]any{"properties": p}
	}
	props("Proxy")["access"].(map[string]any)["description"] = "Native rules only: the access row gating the rule. Writes need a level above read, SMTP needs send, and none turns the rule off. Optional when the manifest has one row."
	props("Proxy")["storage_access"].(map[string]any)["description"] = "Storage protocols only, without access rows: select read, write or custom path permissions from public settings."
	props("StorageAccess")["mode"].(map[string]any)["description"] = "Literal read, write or custom, or a public setting template. FTPS always remains read-only."
	props("StorageAccess")["paths"].(map[string]any)["description"] = "In custom mode, a JSON object or public setting template mapping canonical configured-root-relative paths to read-only or read-write. Nonempty, at most 64 rules and 64 KiB; duplicate keys are forbidden. Most specific rule wins; unmatched paths are blocked."
	def("Proxy")["allOf"] = []any{
		map[string]any{
			"if":   map[string]any{"properties": map[string]any{"match": map[string]any{"properties": map[string]any{"protocol": map[string]any{"enum": []string{"sftp", "ftp", "smb", "nfs", "filesystem"}}}}}},
			"else": forbid("storage_access"),
		},
		map[string]any{
			"if":   map[string]any{"properties": map[string]any{"match": condition("protocol", "imap")}},
			"else": map[string]any{"properties": map[string]any{"action": forbid("smtp")}},
		},
		map[string]any{
			"if":   map[string]any{"properties": map[string]any{"match": condition("protocol", "http")}},
			"then": map[string]any{"properties": map[string]any{"match": map[string]any{"required": []string{"host"}}, "action": forbid("connection"), "access": false}},
			"else": map[string]any{"properties": map[string]any{"match": forbid("host", "method", "path", "opaque_path_parameters", "colon_path_parameters", "header"), "action": forbid("headers", "query", "body", "rewrite", "basic_auth")}},
		},
		map[string]any{
			"if":   map[string]any{"properties": map[string]any{"match": condition("protocol", "sftp")}},
			"then": map[string]any{"properties": map[string]any{"action": map[string]any{"required": []string{"sftp"}, "properties": map[string]any{"connection": false}}}},
			"else": map[string]any{"properties": map[string]any{"action": forbid("sftp")}},
		},
		map[string]any{
			"if":   map[string]any{"properties": map[string]any{"match": map[string]any{"properties": map[string]any{"protocol": map[string]any{"enum": []string{"postgres", "mysql", "clickhouse", "redis", "imap"}}}}}},
			"then": map[string]any{"properties": map[string]any{"action": map[string]any{"required": []string{"connection"}}}},
		},
		map[string]any{
			"if":   map[string]any{"properties": map[string]any{"match": condition("protocol", "imap")}},
			"then": map[string]any{"properties": map[string]any{"action": map[string]any{"properties": map[string]any{"connection": forbid("database")}}}},
			"else": map[string]any{"properties": map[string]any{"action": map[string]any{"properties": map[string]any{"connection": map[string]any{"required": []string{"database"}}}}}},
		},
	}
	props("SMTPSubmission")["connection"] = map[string]any{"allOf": []any{props("SMTPSubmission")["connection"], forbid("database")}}
	for _, protocol := range []string{"ftp", "smb", "nfs", "filesystem"} {
		def("Proxy")["allOf"] = append(def("Proxy")["allOf"].([]any), map[string]any{
			"if":   map[string]any{"properties": map[string]any{"match": condition("protocol", protocol)}},
			"then": map[string]any{"properties": map[string]any{"action": map[string]any{"required": []string{protocol}, "properties": map[string]any{"connection": false}}}},
			"else": map[string]any{"properties": map[string]any{"action": forbid(protocol)}},
		})
	}
	for _, transport := range []string{"FTPConnection", "SMBConnection"} {
		for _, field := range []string{"host", "root", "user", "password"} {
			props(transport)[field].(map[string]any)["minLength"] = 1
		}
	}
	props("SMBConnection")["share"].(map[string]any)["minLength"] = 1
	for _, field := range []string{"host", "root", "certificate", "private_key"} {
		props("NFSConnection")[field].(map[string]any)["minLength"] = 1
	}
	for _, field := range []string{"uid", "gid"} {
		props("NFSConnection")[field] = map[string]any{"oneOf": []any{map[string]any{"type": "integer", "minimum": 0, "maximum": 2147483647}, map[string]any{"type": "string", "minLength": 1}}}
	}
	props("FTPConnection")["mode"].(map[string]any)["description"] = "starttls (default, explicit FTPS) or tls (implicit FTPS), or a nonsecret setting template. Both require verified TLS on control and data channels."
	props("FTPConnection")["ca"].(map[string]any)["description"] = "Optional PEM trust roots or a pem-formatted setting template; the configured hostname is always verified."
	props("SMTPSubmission")["mode"].(map[string]any)["description"] = "tls for implicit TLS (default port 465), or starttls for mandatory STARTTLS (default port 587); a public setting template is allowed."
	for _, name := range []string{"host", "root", "user"} {
		props("SFTPConnection")[name].(map[string]any)["minLength"] = 1
	}
	props("SFTPConnection")["host_key"].(map[string]any)["description"] = "Optional server identity: a SHA256 SSH fingerprint or one SSH authorized-key public key, or a nonsecret setting template. Omission uses connection-bound trust on first use. Publisher-owned credentials require an explicit pin."
	def("SFTPConnection")["anyOf"] = []any{map[string]any{"required": []string{"password"}}, map[string]any{"required": []string{"private_key"}}}
	def("SFTPConnection")["dependentRequired"] = map[string]any{"key_passphrase": []string{"private_key"}}

	props("AuthMethod")["refresh_response"] = map[string]any{"allOf": []any{props("AuthMethod")["refresh_response"], forbid("facts", "label")}}

	manualKeys := []string{"brand", "authorize_url", "token_url", "client_id", "client_secret", "client_auth", "token_encoding", "token_headers", "pkce", "scopes", "hide_scopes", "scope_parameter", "scope_separator", "authorize_params", "token_params", "refresh_params", "token_response", "refresh_response", "require_refresh", "callback_query", "account", "shared", "api_key", "auth_config_id", "app"}
	manual := forbid(manualKeys...)
	manual["required"] = []string{"config"}
	oauth := forbid("config", "api_key", "auth_config_id", "app", "setup_url", "setup_params")
	oauth["required"] = []string{"authorize_url", "token_url", "client_id"}
	composio := forbid("setup_url", "setup_params", "scopes", "hide_scopes", "client_id", "client_secret", "config", "authorize_url", "token_url", "client_auth", "token_encoding", "token_headers", "pkce", "scope_parameter", "scope_separator", "authorize_params", "token_params", "refresh_params", "token_response", "refresh_response", "require_refresh", "callback_query", "shared")
	composio["required"] = []string{"api_key", "auth_config_id", "app"}
	def("AuthMethod")["allOf"] = []any{
		map[string]any{"if": condition("type", "manual"), "then": manual},
		map[string]any{"if": condition("type", "oauth2"), "then": oauth},
		map[string]any{"if": condition("type", "composio"), "then": composio},
		map[string]any{"if": condition("type", "oauth2"), "then": map[string]any{"if": condition("client_auth", "none"), "then": map[string]any{"properties": map[string]any{"client_secret": false, "pkce": map[string]any{"const": "S256"}}}, "else": map[string]any{"required": []string{"client_secret"}}}},
	}
	def("BasicAuth")["oneOf"] = []any{map[string]any{"maxProperties": 0}, map[string]any{"required": []string{"username", "password"}}}
	labelValue := forbid("request", "select")
	labelValue["required"] = []string{"value"}
	labelRequest := forbid("value")
	labelRequest["required"] = []string{"request", "select"}
	def("ConnectionLabelRule")["oneOf"] = []any{labelValue, labelRequest}
	props("ConnectionLabelRule")["select"].(map[string]any)["pattern"] = `^(?:/(?:[^~]|~[01])*)+$`
	def("ConnectionLabelRequest")["allOf"] = []any{map[string]any{"if": map[string]any{"required": []string{"body"}}, "then": map[string]any{"required": []string{"method"}, "properties": map[string]any{"method": map[string]any{"const": "POST"}}}}}
	def("ResponseCheck")["allOf"] = []any{map[string]any{"if": condition("op", "equals"), "then": map[string]any{"required": []string{"value"}}, "else": forbid("value")}}
	def("Field")["allOf"] = []any{
		map[string]any{"if": map[string]any{"required": []string{"generate"}}, "then": map[string]any{"properties": map[string]any{"type": map[string]any{"const": "secret"}, "default": false, "options": false, "placeholder": false, "placeholder_rules": false, "min_length": false, "max_length": false, "multiline": false}}},
		map[string]any{"if": condition("type", "markdown"), "then": map[string]any{"required": []string{"content"}, "properties": map[string]any{"content": map[string]any{"type": "string", "minLength": 1}, "label": false, "description": false, "placeholder": false, "placeholder_rules": false, "required": false, "default": false, "options": false, "minimum": false, "maximum": false, "min_length": false, "max_length": false, "display": false, "multiline": false, "format": false, "reauthorize_on_change": false}}, "else": map[string]any{"required": []string{"label"}, "properties": map[string]any{"content": false}}},
		map[string]any{"if": condition("display", "segmented"), "then": map[string]any{"required": []string{"required", "options", "default"}, "properties": map[string]any{"type": map[string]any{"const": "string"}, "required": map[string]any{"const": true}, "default": map[string]any{"type": "string", "minLength": 1}, "options": map[string]any{"minItems": 2, "maxItems": 4}}}},
		map[string]any{"if": condition("type", "secret"), "then": forbid("default", "display", "options")},
		map[string]any{"if": map[string]any{"properties": map[string]any{"type": map[string]any{"enum": []string{"string", "secret"}}}}, "then": forbid("minimum", "maximum"), "else": forbid("min_length", "max_length", "options", "display")},
		map[string]any{"if": map[string]any{"properties": map[string]any{"type": map[string]any{"enum": []string{"boolean", "markdown"}}}}, "then": forbid("placeholder", "placeholder_rules")},
		map[string]any{"if": map[string]any{"required": []string{"options"}}, "then": map[string]any{"properties": map[string]any{"display": map[string]any{"const": "segmented"}}}},
		map[string]any{"if": map[string]any{"required": []string{"multiline"}}, "then": map[string]any{"properties": map[string]any{"type": map[string]any{"enum": []string{"string", "secret"}}, "options": false, "display": map[string]any{"const": "plain"}}}},
		map[string]any{"if": map[string]any{"required": []string{"format"}}, "then": map[string]any{"properties": map[string]any{"type": map[string]any{"const": "string"}}}},
		map[string]any{"if": condition("format", FormatHost), "then": map[string]any{"properties": map[string]any{"multiline": map[string]any{"const": false}, "options": false, "display": map[string]any{"const": "plain"}}}, "else": map[string]any{"if": map[string]any{"required": []string{"format"}}, "then": map[string]any{"required": []string{"multiline"}, "properties": map[string]any{"multiline": map[string]any{"const": true}}}}},
	}
	props("Field")["reauthorize_on_change"].(map[string]any)["description"] = "Config fields only. false lets a change to this field save on an OAuth or Composio connection without asking the account holder to authorize again; every other change re-authorizes. Only valid when no scope group, proxy rule, auth method or other field references the field."
	props("Field")["format"].(map[string]any)["description"] = "json requires valid JSON and pem one or more PEM certificates, both on multiline strings; the string value is preserved and connectors validate its meaning. host marks a single-line string holding a host name or IP address with an optional :port, never a scheme, path or user info; Houston checks it when a person saves it. A host that a native rule connects to takes no port."
	props("Field")["placeholder_rules"] = map[string]any{"type": "array", "description": "Ordered conditional placeholder hints; first matching value wins, otherwise placeholder is used. Hints never supply saved values.", "items": map[string]any{"allOf": []any{map[string]any{"$ref": "#/$defs/ConnectionLabelRule"}, map[string]any{"required": []string{"value"}, "properties": map[string]any{"request": false, "select": false}}}}}
	props("TLS")["mode"] = map[string]any{"type": "string", "anyOf": []any{map[string]any{"enum": TLSModes}, map[string]any{"pattern": `^\{\{.+\}\}$`}}, "description": "A TLS mode, or one reference to a config or publisher field whose options are TLS modes."}
	props("TLS")["ca"].(map[string]any)["description"] = "PEM certificates that replace the trusted authorities, or one reference to a pem-formatted config or publisher field."
	return json.MarshalIndent(map[string]any{"$schema": "https://json-schema.org/draft/2020-12/schema", "$id": "https://ok-houston.com/schemas/connector-manifest-v2.json", "title": "Houston connector manifest v2", "$ref": "#/$defs/Manifest", "$defs": defs}, "", "  ")
}
