package manifest

import (
	"fmt"
	"sort"
	"strings"
)

type FormField struct {
	Source string `json:"source"`
	Name   string `json:"name"`
	Field  Field  `json:"field"`
	// AfterAccess places fields controlled by access after the access selector.
	AfterAccess bool `json:"after_access,omitempty"`
	// ContentHTML is safe server-rendered presentation, never manifest input.
	ContentHTML string `json:"content_html,omitempty"`
}
type MethodAvailability struct {
	Availability *AuthAvailability `json:"availability,omitempty"`
	Key          string            `json:"key"`
	Label        string            `json:"label"`
	Description  string            `json:"description,omitempty"`
	Type         string            `json:"type"`
	Eligible     bool              `json:"eligible"`
	Available    bool              `json:"available"`
	Brand        string            `json:"brand,omitempty"`
	Error        string            `json:"error,omitempty"`
	// PublisherClient marks OAuth methods whose client and redirect URI belong to the publication.
	PublisherClient bool `json:"publisher_client,omitempty"`
}

// Inputs are a connection's saved or submitted values for one resolution.
type Inputs struct {
	Publisher map[string]any
	Access    map[string]string
	Config    map[string]any
	Auth      map[string]any
	Method    string
}

type Resolved struct {
	Context Context
	// Access holds effective levels. Inactive rows resolve to none; drafts use
	// defaults only for active rows whose levels were not submitted.
	Access map[string]string
	// InactiveAccess identifies rows omitted from the setup controls.
	InactiveAccess  map[string]bool
	PublicConfig    map[string]any
	PublisherFields []FormField
	ConfigFields    []FormField
	AuthFields      []FormField
	// ConnectionFields combines active fields in dependency/presentation order.
	ConnectionFields []FormField
	Methods          []MethodAvailability
	Scopes           []string
	ProxyIndices     []int
	// Proxy holds the active rules, with templated hosts rendered for this connection.
	// OAuth fact path segments match nothing until RenderPaths fills them from the grant.
	// It is set only by Resolve, not ResolveDraft.
	Proxy ProxyRules
}

func (m *Manifest) MethodKeys() []string {
	keys := make([]string, 0, len(m.Auth))
	for k := range m.Auth {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool {
		a, b := m.Auth[keys[i]], m.Auth[keys[j]]
		if a.Order != b.Order {
			return a.Order < b.Order
		}
		return keys[i] < keys[j]
	})
	return keys
}
func (m *Manifest) fieldOrder(source string) ([]string, error) {
	fields := m.Config
	if source == "publisher" {
		fields = m.Publisher
	}
	qualified := map[string]Field{}
	for name, field := range fields {
		qualified[source+"."+name] = field
	}
	order, err := orderFields(qualified)
	if err != nil {
		return nil, fmt.Errorf("%s %w", source, err)
	}
	for i, ref := range order {
		order[i] = strings.TrimPrefix(ref, source+".")
	}
	return order, nil
}

// connectionInputOrder resolves config fields and access rows together, so
// conditions can depend on either without observing unresolved or stale values.
func (m *Manifest) connectionInputOrder() ([]string, error) {
	fields := map[string]Field{}
	for name, field := range m.Config {
		fields["config."+name] = field
	}
	for i, row := range m.Access {
		fields["access."+row.Name] = Field{If: row.If, Order: -MaxInteger + int64(i)}
	}
	return orderFields(fields)
}

func orderFields(fields map[string]Field) ([]string, error) {
	done := map[string]bool{}
	out := []string{}
	for len(out) < len(fields) {
		ready := []string{}
		for k, f := range fields {
			if done[k] {
				continue
			}
			refs, e := fieldReferences(f)
			if e != nil {
				return nil, e
			}
			ok := true
			for _, r := range refs {
				if _, dependency := fields[r]; dependency && !done[r] {
					ok = false
				}
			}
			if ok {
				ready = append(ready, k)
			}
		}
		if len(ready) == 0 {
			return nil, fmt.Errorf("field dependency cycle")
		}
		sort.Slice(ready, func(i, j int) bool {
			a, b := fields[ready[i]], fields[ready[j]]
			if a.Order != b.Order {
				return a.Order < b.Order
			}
			return ready[i] < ready[j]
		})
		k := ready[0]
		out = append(out, k)
		done[k] = true
	}
	return out, nil
}
func checkInputs(fields map[string]Field, input map[string]any) error {
	for k, v := range input {
		if f, ok := fields[k]; !ok || f.Type == "markdown" {
			return fmt.Errorf("undeclared input %s", k)
		}
		if v == nil {
			return fmt.Errorf("input %s cannot be null", k)
		}
	}
	return nil
}
func (m *Manifest) resolveFields(source string, fields map[string]Field, input map[string]any, c *Context, strict bool) ([]FormField, error) {
	if e := checkInputs(fields, input); e != nil {
		return nil, e
	}
	var order []string
	var e error
	if source == "publisher" || source == "config" {
		order, e = m.fieldOrder(source)
		if e != nil {
			return nil, e
		}
	} else {
		for k := range fields {
			order = append(order, k)
		}
		sort.Slice(order, func(i, j int) bool {
			a, b := fields[order[i]], fields[order[j]]
			if a.Order != b.Order {
				return a.Order < b.Order
			}
			return order[i] < order[j]
		})
	}
	result := []FormField{}
	var first error
	for _, k := range order {
		field, err := resolveField(source, k, fields[k], input, c)
		if field != nil {
			result = append(result, *field)
		}
		if first == nil {
			first = err
		}
	}
	if strict {
		return result, first
	}
	return result, nil
}

func resolveField(source, name string, field Field, input map[string]any, c *Context) (*FormField, error) {
	ref := source + "." + name
	active, err := EvaluatePredicate(field.If, *c)
	if err != nil {
		c.Errors[ref] = err
		return nil, err
	}
	if !active {
		return nil, nil
	}
	declaredOptions := field.Options
	if field.Options != nil {
		field.Options = []Option{}
		for _, option := range declaredOptions {
			active, err := EvaluatePredicate(option.If, *c)
			if err != nil {
				c.Errors[ref] = err
				return nil, err
			}
			if active {
				option.If = ""
				field.Options = append(field.Options, option)
			}
		}
		if len(field.Options) == 0 {
			err := fmt.Errorf("%s has no available options", ref)
			c.Errors[ref] = err
			return nil, err
		}
	}
	view := &FormField{Source: source, Name: name, Field: field}
	if len(field.PlaceholderRules) > 0 {
		rules := Manifest{ConnectionLabel: field.PlaceholderRules}
		if rule, err := rules.SelectConnectionLabel(*c); err == nil && rule != nil {
			if hint, err := RenderString(*rule.Value, *c); err == nil {
				view.Field.Placeholder = hint
			}
		}
		view.Field.PlaceholderRules = nil
	}
	if field.Type == "markdown" {
		return view, nil
	}
	value, present := input[name]
	if present && len(declaredOptions) != len(field.Options) {
		declared, active := false, false
		for _, option := range declaredOptions {
			declared = declared || value == option.Value
		}
		for _, option := range field.Options {
			active = active || value == option.Value
		}
		if declared && !active {
			value, present = field.Default, field.Default != nil
		}
	}
	if !present && field.Default != nil {
		value, present = field.Default, true
	}
	if err := ValidateValue(field, value); err != nil {
		err = fmt.Errorf("%s: %w", ref, err)
		c.Errors[ref] = err
		return view, err
	}
	if present {
		switch source {
		case "publisher":
			c.Publisher[name] = value
		case "config":
			c.Config[name] = value
		default:
			c.Auth[c.SelectedAuth][name] = value
		}
	}
	return view, nil
}

// Resolve validates a saved candidate, which must hold a level for every active
// access row. Inactive access resolves to none. Retained inactive config values
// are accepted but remain absent from reference contexts. OAuth tokens are
// lifecycle-owned; call RequireCredentials before
// native header preparation.
func (m *Manifest) Resolve(in Inputs) (*Resolved, error) {
	return m.resolve(in, false, false)
}

// ResolveDraft returns active form metadata even when required inputs are not
// supplied, and gives missing access rows their defaults. Context.Errors records
// failures and no failed prerequisite is false.
func (m *Manifest) ResolveDraft(in Inputs) (*Resolved, error) {
	return m.resolve(in, true, false)
}

// ResolveFederated resolves connection-owned inputs without publisher settings.
// Broker authorization remains the caller's responsibility.
func (m *Manifest) ResolveFederated(in Inputs, draft bool) (*Resolved, error) {
	in.Publisher = nil
	return m.resolve(in, draft, true)
}

// ResolveHosted retains local policy predicates while applying credential actions
// only on the hosted instance. Its result cannot authorize credential injection.
func (m *Manifest) ResolveHosted(in Inputs, draft bool) (*Resolved, error) {
	projected := *m
	projected.Proxy = append(ProxyRules(nil), m.Proxy...)
	for i := range projected.Proxy {
		projected.Proxy[i].Action = ProxyAction{}
	}
	in.Publisher = nil
	return projected.resolve(in, draft, true)
}

func (m *Manifest) resolveConnectionInputs(in Inputs, r *Resolved, draft bool) error {
	if err := checkInputs(m.Config, in.Config); err != nil {
		return err
	}
	for name, level := range in.Access {
		row, ok := m.AccessRow(name)
		if !ok {
			return fmt.Errorf("undeclared access row %s", name)
		}
		if row.Rank(level) < 0 {
			return fmt.Errorf("access.%s has no level %q", name, level)
		}
	}
	order, err := m.connectionInputOrder()
	if err != nil {
		return err
	}
	c := &r.Context
	r.Access, r.InactiveAccess = map[string]string{}, map[string]bool{}
	r.ConfigFields = []FormField{}
	var first error
	for _, ref := range order {
		source, name, _ := strings.Cut(ref, ".")
		if source == "config" {
			field, err := resolveField(source, name, m.Config[name], in.Config, c)
			if field != nil {
				r.ConfigFields = append(r.ConfigFields, *field)
			}
			if first == nil {
				first = err
			}
			continue
		}
		row, _ := m.AccessRow(name)
		active, err := EvaluatePredicate(row.If, *c)
		if err != nil {
			c.Errors[ref] = err
			if first == nil {
				first = err
			}
		}
		level, ok := in.Access[name]
		if !active || err != nil {
			level, ok = "none", true
			r.InactiveAccess[name] = true
		}
		if !ok && draft {
			level, ok = row.Default, true
		}
		if !ok {
			return fmt.Errorf("access.%s requires a level", name)
		}
		resolved, ok := row.level(level)
		if !ok {
			return fmt.Errorf("access.%s has no level %q", name, level)
		}
		r.Access[name] = level
		c.Access[name] = resolved
	}
	if !draft {
		return first
	}
	return nil
}

// level returns a declared level with the levels it includes.
func (r AccessRow) level(level string) (AccessLevel, bool) {
	rank := r.Rank(level)
	if rank < 0 {
		return AccessLevel{}, false
	}
	includes := make([]string, rank+1)
	for i := range includes {
		includes[i] = r.Levels[i].Value
	}
	return AccessLevel{Level: level, Includes: includes}, true
}

// AccessLevels expands declared row levels for connector code, which checks
// requirements with houston.allows. Undeclared rows and levels are omitted.
func (m *Manifest) AccessLevels(levels map[string]string) map[string]AccessLevel {
	out := map[string]AccessLevel{}
	for _, row := range m.Access {
		if resolved, ok := row.level(levels[row.Name]); ok {
			out[row.Name] = resolved
		}
	}
	return out
}

func (m *Manifest) resolve(in Inputs, draft, federated bool) (*Resolved, error) {
	publisher, auth, selected := in.Publisher, in.Auth, in.Method
	r := &Resolved{Context: Context{Publisher: map[string]any{}, Access: map[string]AccessLevel{}, Config: map[string]any{}, Auth: map[string]map[string]any{}, SelectedAuth: selected, Errors: map[string]error{}}, PublicConfig: map[string]any{}}
	c := &r.Context
	var e error
	if !federated {
		r.PublisherFields, e = m.resolveFields("publisher", m.Publisher, publisher, c, false)
		if e != nil {
			return r, e
		}
	}
	if e = m.resolveConnectionInputs(in, r, draft); e != nil {
		return r, e
	}
	eligible := 0
	selectedOK := selected == ""
	for _, key := range m.MethodKeys() {
		a := m.Auth[key]
		yes, e := EvaluatePredicate(a.If, *c)
		status := MethodAvailability{Key: key, Label: a.Label, Description: a.Description, Type: a.Type, Brand: a.Brand, Eligible: yes, Available: yes, PublisherClient: a.RequiresAuthorization() && a.PublisherClient(), Availability: a.Availability}
		if e != nil {
			status.Error = e.Error()
			status.Available = false
			r.Methods = append(r.Methods, status)
			if !draft {
				return r, e
			}
			continue
		}
		if yes {
			if a.RequiresAuthorization() && (!federated || !a.PublisherClient()) {
				for _, s := range a.AuthorizationSettings() {
					if s == "" {
						continue
					}
					value, e := RenderString(s, *c)
					if e != nil || value == "" {
						status.Available = false
						status.Error = "Authorization settings are incomplete"
					}
				}
			}
			if a.Type == "composio" && !status.Available {
				status.Eligible = false
			}
			if status.Eligible {
				eligible++
			}
			if selected == key {
				selectedOK = status.Available
			}
		}
		r.Methods = append(r.Methods, status)
	}
	if selected == "" && eligible > 0 {
		selectedOK = false
	}
	if !selectedOK && !draft {
		return r, fmt.Errorf("selected authentication method unavailable; explicit configuration required")
	}
	if selected != "" {
		a, ok := m.Auth[selected]
		if !ok {
			return r, fmt.Errorf("unknown selected auth method")
		}
		c.Auth[selected] = map[string]any{}
		if a.Type == "manual" {
			r.AuthFields, e = m.resolveFields("auth."+selected, a.Config, auth, c, !draft)
			if e != nil {
				return r, e
			}
		} else {
			if len(auth) > 0 {
				return r, fmt.Errorf("OAuth inputs are lifecycle-owned")
			}
			seen := map[string]bool{}
			for _, g := range a.Scopes {
				yes, e := EvaluatePredicate(g.If, *c)
				if e != nil {
					if !draft {
						return r, e
					}
					continue
				}
				if yes {
					for _, s := range g.Values {
						if !seen[s] {
							r.Scopes = append(r.Scopes, s)
							seen[s] = true
						}
					}
				}
			}
			if len(a.Scopes) > 0 && len(r.Scopes) == 0 {
				if !draft {
					return r, fmt.Errorf("the chosen access requests no OAuth scopes; raise at least one access row")
				}
			}
		}
	} else if len(auth) > 0 {
		return r, fmt.Errorf("auth inputs require selected method")
	}
	for k, v := range c.Config {
		if m.Config[k].Type != "secret" {
			r.PublicConfig[k] = v
		}
	}
	r.ConnectionFields = m.connectionOrder(r.ConfigFields, r.AuthFields)

	var active ProxyRules
	native := false
	for i, p := range m.Proxy {
		yes, err := EvaluatePredicate(p.If, *c)
		if err != nil {
			if !draft {
				return r, err
			}
			continue
		}
		if p.Match.Protocol != "http" {
			p.Access = m.nativeAccess(p)
			yes = yes && r.Access[p.Access] != "none"
		}
		if yes {
			native = native || p.Match.Protocol != "http" && p.Match.Protocol != "filesystem"
			r.ProxyIndices = append(r.ProxyIndices, i)
			active = append(active, p)
		}
	}
	if len(active) == 0 {
		if draft {
			return r, nil
		}
		return r, fmt.Errorf("no proxy rule is active; check the connection settings and access levels")
	}
	storageRules := 0
	for _, rule := range active {
		if StorageProtocol(rule.Match.Protocol) {
			storageRules++
		}
	}
	if !draft && storageRules > 1 {
		return r, fmt.Errorf("a storage connection serves one storage rule at a time")
	}
	if native && selected != "" && m.Auth[selected].RequiresAuthorization() {
		return r, fmt.Errorf("OAuth cannot be combined with a native protocol")
	}
	if !draft {
		var err error
		if active, err = active.render(*c); err != nil {
			return r, err
		}
		r.Proxy = active
		preparation := *c
		// OAuth setup precedes acquisition; use a private stand-in only here.
		if selected != "" && m.Auth[selected].Type == "oauth2" {
			pending := map[string]any{"access_token": "pending-oauth-acquisition"}
			for _, fact := range m.Auth[selected].FactNames() {
				pending[fact] = "pending-oauth-acquisition"
			}
			preparation.Auth = map[string]map[string]any{selected: pending}
		}
		if _, err := active.RenderPaths(preparation); err != nil {
			return r, err
		}
		for _, protocol := range active.Protocols() {
			rule, ok := active.Native(protocol)
			if !ok {
				continue
			}
			if _, err := rule.ResolveStorageAccess(*c); err != nil {
				return r, err
			}
			var err error
			switch protocol {
			case "sftp":
				_, err = rule.ResolveSFTP(*c)
			case "ftp", "smb":
				_, err = rule.ResolveStorage(*c)
			case "nfs":
				_, err = rule.ResolveNFS(*c)
			case "filesystem":
				_, err = rule.ResolveFilesystem(*c)
			default:
				_, err = rule.ResolveDatabase(*c)
			}
			if err != nil {
				return r, err
			}
		}
		for _, p := range active {
			if p.Match.Protocol != "http" {
				continue
			}
			recipe := p.Action.httpRecipe("")
			if _, err := recipe.Prepare(preparation, nil); err != nil {
				return r, err
			}
			if _, err := recipe.PrepareURL(preparation); err != nil {
				return r, err
			}
			for _, value := range append(append(headerValues(p.Action.Headers.Set), mapValues(p.Action.Query)...), p.Action.Body.templates()...) {
				refs, _ := TemplateReferences(value)
				for _, ref := range refs {
					if strings.HasPrefix(ref, "publisher.") {
						if _, _, err := c.Lookup(ref); err != nil {
							return r, err
						}
					}
				}
			}
			for _, value := range p.Action.Body.templates() {
				if _, err := RenderString(value, preparation); err != nil {
					return r, err
				}
			}
			if p.Action.BasicAuth.Enabled() {
				for _, value := range []string{p.Action.BasicAuth.Username, p.Action.BasicAuth.Password} {
					if _, err := RenderString(value, *c); err != nil {
						return r, err
					}
				}
			}
		}
	}
	return r, nil
}
func (m *Manifest) connectionOrder(root, auth []FormField) []FormField {
	all := append(append([]FormField{}, root...), auth...)
	out := []FormField{}
	done := map[string]bool{}
	priority := map[string]bool{}
	accessDependent := map[string]bool{}
	var afterAccess func(string) bool
	afterAccess = func(ref string) bool {
		if strings.HasPrefix(ref, "access.") {
			return true
		}
		if !strings.HasPrefix(ref, "config.") {
			return false
		}
		if after, found := accessDependent[ref]; found {
			return after
		}
		accessDependent[ref] = false
		refs, _ := fieldReferences(m.Config[strings.TrimPrefix(ref, "config.")])
		for _, dependency := range refs {
			if afterAccess(dependency) {
				accessDependent[ref] = true
				break
			}
		}
		return accessDependent[ref]
	}
	var mark func(string)
	mark = func(ref string) {
		if !strings.HasPrefix(ref, "config.") || priority[ref] {
			return
		}
		priority[ref] = true
		f := m.Config[strings.TrimPrefix(ref, "config.")]
		refs, _ := fieldReferences(f)
		for _, r := range refs {
			mark(r)
		}
	}
	for _, a := range m.Auth {
		refs, _ := PredicateReferences(a.If)
		for _, r := range refs {
			mark(r)
		}
		for _, g := range a.Scopes {
			refs, _ := PredicateReferences(g.If)
			for _, r := range refs {
				mark(r)
			}
		}
		for _, f := range a.Config {
			refs, _ := fieldReferences(f)
			for _, r := range refs {
				mark(r)
			}
		}
	}
	for _, row := range m.Access {
		refs, _ := PredicateReferences(row.If)
		for _, ref := range refs {
			mark(ref)
		}
	}
	for len(all) > 0 {
		sort.Slice(all, func(i, j int) bool {
			a, b := all[i], all[j]
			pa, pb := priority[a.Source+"."+a.Name], priority[b.Source+"."+b.Name]
			if pa != pb {
				return pa
			}
			if a.Field.Order != b.Field.Order {
				return a.Field.Order < b.Field.Order
			}
			if a.Source != b.Source {
				return a.Source == "config"
			}
			return a.Name < b.Name
		})
		pick := -1
		for i, f := range all {
			ready := true
			declaration, err := m.reference(f.Source + "." + f.Name)
			if err != nil {
				declaration = f.Field
			}
			refs, _ := fieldReferences(declaration)
			for _, ref := range refs {
				if strings.HasPrefix(ref, "config.") && !done[ref] {
					for _, pending := range all {
						if pending.Source+"."+pending.Name == ref {
							ready = false
						}
					}
				}
			}
			if ready {
				pick = i
				break
			}
		}
		if pick < 0 {
			break
		}
		f := all[pick]
		declaration, err := m.reference(f.Source + "." + f.Name)
		if err != nil {
			declaration = f.Field
		}
		refs, _ := fieldReferences(declaration)
		for _, ref := range refs {
			if afterAccess(ref) {
				f.AfterAccess = true
				break
			}
		}
		out = append(out, f)
		done[f.Source+"."+f.Name] = true
		all = append(all[:pick], all[pick+1:]...)
	}
	return out
}

// ValidateSubmission rejects keys that were explicitly submitted while inactive;
// saved inactive values can still be retained separately for later reactivation.
func (r *Resolved) ValidateSubmission(source string, submitted map[string]any) error {
	active := map[string]bool{}
	for _, list := range [][]FormField{r.PublisherFields, r.ConfigFields, r.AuthFields} {
		for _, f := range list {
			if f.Source == source && f.Field.Type != "markdown" {
				active[f.Name] = true
			}
		}
	}
	for k, v := range submitted {
		if !active[k] {
			return fmt.Errorf("inactive or undeclared submitted field %s.%s", source, k)
		}
		if v == nil {
			return fmt.Errorf("null submission forbidden")
		}
	}
	return nil
}

// RequireCredentials is called only after native OAuth refresh has succeeded.
// A missing token can never turn an authenticated request into a guarded omission.
func (m *Manifest) RequireCredentials(c Context) error {
	if c.SelectedAuth != "" {
		a, ok := m.Auth[c.SelectedAuth]
		if !ok {
			return fmt.Errorf("unknown selected method")
		}
		if a.Type == "oauth2" {
			v, ok, e := c.Lookup("auth." + c.SelectedAuth + ".access_token")
			if e != nil {
				return e
			}
			s, isString := v.(string)
			if !ok || !isString || s == "" {
				return fmt.Errorf("OAuth credential unavailable; reconnect required")
			}
		}
	}
	for ref, e := range c.Errors {
		if !strings.HasPrefix(ref, "publisher.") {
			return e
		}
	}
	return nil
}
