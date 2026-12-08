package manifest

import (
	"encoding/json"
	"errors"
	"reflect"
	"testing"
)

func presentationManifest(fields string) []byte {
	return []byte(`{"schema_version":2,"name":"Form","files":["main.luau"],"config":{` + fields + `},"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{}}]}`)
}

func TestAdvancedFieldsKeepValuesAndValidation(t *testing.T) {
	m, err := Parse([]byte(`{"schema_version":2,"name":"Advanced","files":["main.luau"],
		"publisher":{"region":{"type":"string","label":"Region","advanced":true,"default":"eu"}},
		"config":{"port":{"type":"integer","label":"Port","advanced":true,"default":993,"minimum":1},"help":{"type":"markdown","content":"Extra settings","advanced":true}},
		"auth":{"key":{"type":"manual","label":"Key","config":{"token":{"type":"secret","label":"Token","advanced":true,"required":true}}}},
		"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{"headers":{"set":{"Region":"{{publisher.region}}","Authorization":"{{auth.key.token}}"}}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	in := Inputs{Method: "key", Auth: map[string]any{"token": "private"}}
	r, err := m.Resolve(in)
	if err != nil {
		t.Fatal(err)
	}
	if r.PublicConfig["port"] != json.Number("993") || r.Context.Publisher["region"] != "eu" || r.Context.Auth["key"]["token"] != "private" {
		t.Fatalf("advanced defaults/credentials lost: %#v", r.Context)
	}
	for _, fields := range [][]FormField{r.PublisherFields, r.ConfigFields, r.AuthFields} {
		for _, f := range fields {
			if !f.Field.Advanced {
				t.Fatalf("advanced placement lost for %s.%s", f.Source, f.Name)
			}
		}
	}
	in.Config = map[string]any{"port": 1993}
	r, err = m.Resolve(in)
	if err != nil || r.PublicConfig["port"] != 1993 {
		t.Fatalf("advanced override lost: %v, %v", r, err)
	}
	in.Config["port"] = 0
	if _, err := m.Resolve(in); err == nil {
		t.Fatal("advanced field skipped validation")
	}
}

func TestAccessDependentFieldPlacement(t *testing.T) {
	m, err := Parse([]byte(`{"schema_version":2,"name":"Placement","files":["main.luau"],
		"access":[{"name":"data","label":"Access","default":"read","levels":[{"value":"read","label":"Read"},{"value":"write","label":"Write"}]}],
		"config":{"host":{"type":"string","label":"Host"},"writer":{"type":"boolean","label":"Writer","if":"{{ allows access.data \"write\" }}","default":true},"destination":{"type":"string","label":"Destination","if":"{{ is config.writer true }}"}},
		"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	for _, level := range []string{"read", "write"} {
		r, err := m.ResolveDraft(Inputs{Access: map[string]string{"data": level}})
		if err != nil {
			t.Fatal(err)
		}
		seen := map[string]bool{}
		for _, f := range r.ConnectionFields {
			seen[f.Name] = true
			if f.AfterAccess != (f.Name != "host") {
				t.Fatalf("field does not follow its controlling access: %#v", f)
			}
		}
		if !seen["host"] || seen["destination"] != (level == "write") || seen["writer"] != (level == "write") {
			t.Fatalf("access visibility: %v", seen)
		}
	}
}

func TestMarkdownPresentationResolution(t *testing.T) {
	m, err := Parse(presentationManifest(`"mode":{"type":"string","label":"Mode","required":true,"default":"read","display":"segmented","options":[{"value":"read","label":"Read"},{"value":"custom","label":"Custom"}],"order":10},"note":{"type":"markdown","content":"Use **paths**.","if":"{{ is config.mode \"custom\" }}","order":0}`))
	if err != nil {
		t.Fatal(err)
	}
	for _, mode := range []string{"read", "custom"} {
		r, err := m.Resolve(Inputs{Config: map[string]any{"mode": mode}})
		if err != nil {
			t.Fatal(err)
		}
		want := 1
		if mode == "custom" {
			want = 2
		}
		if len(r.ConnectionFields) != want || r.ConnectionFields[0].Name != "mode" {
			t.Fatalf("dependency order/visibility: %#v", r.ConnectionFields)
		}
		if !reflect.DeepEqual(r.PublicConfig, map[string]any{"mode": mode}) || !reflect.DeepEqual(r.Context.Config, r.PublicConfig) {
			t.Fatalf("presentation entered runtime: %#v", r)
		}
		if err := r.ValidateSubmission("config", map[string]any{"note": "forged"}); err == nil {
			t.Fatal("presentation submission accepted")
		}
	}
	for _, draft := range []bool{false, true} {
		input := Inputs{Config: map[string]any{"mode": "custom", "note": "forged"}}
		var err error
		if draft {
			_, err = m.ResolveDraft(input)
		} else {
			_, err = m.Resolve(input)
		}
		if err == nil {
			t.Fatal("presentation accepted an input")
		}
	}
}

func TestPresentationDeclarationBoundaries(t *testing.T) {
	for _, field := range []string{
		`{"type":"markdown","content":""}`, `{"type":"markdown","content":"note","default":"injected"}`,
		`{"type":"markdown","content":"note","required":false}`, `{"type":"markdown","content":"note","label":"label"}`,
		`{"type":"markdown","content":"note","content_html":"<script>evil()</script>"}`,
		`{"type":"string","label":"Mode","display":"segmented","options":[{"value":"a","label":"A"},{"value":"b","label":"B"}]}`,
		`{"type":"string","label":"Mode","required":true,"display":"segmented","options":[{"value":"a","label":"A"}]}`,
		`{"type":"string","label":"Mode","content":"note"}`,
	} {
		if _, err := Parse(presentationManifest(`"field":` + field)); err == nil {
			t.Fatalf("accepted invalid presentation %s", field)
		}
	}
	for _, fields := range []string{
		`"secret":{"type":"secret","label":"Key"},"note":{"type":"markdown","content":"note","if":"{{ isDefined config.secret }}"}`,
		`"note":{"type":"markdown","content":"note"},"value":{"type":"string","label":"Value","if":"{{ isDefined config.note }}"}`,
	} {
		if _, err := Parse(presentationManifest(fields)); err == nil {
			t.Fatal("presentation leaked a private or nonexistent value")
		}
	}
}

func TestMarkdownAcrossFieldOwners(t *testing.T) {
	m, err := Parse([]byte(`{"schema_version":2,"name":"Owners","files":["main.luau"],"publisher":{"instructions":{"type":"markdown","content":"Publisher help"}},"config":{"instructions":{"type":"markdown","content":"Connection help"}},"auth":{"key":{"type":"manual","label":"Key","config":{"instructions":{"type":"markdown","content":"Credential help"},"token":{"type":"secret","label":"Token","required":true}}}},"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{"headers":{"set":{"Authorization":"Bearer {{auth.key.token}}"}}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	r, err := m.Resolve(Inputs{Method: "key", Auth: map[string]any{"token": "private"}})
	if err != nil {
		t.Fatal(err)
	}
	if len(r.PublisherFields) != 1 || len(r.ConfigFields) != 1 || len(r.AuthFields) != 2 || len(r.PublicConfig) != 0 || len(r.Context.Publisher) != 0 || len(r.Context.Config) != 0 || len(r.Context.Auth["key"]) != 1 {
		t.Fatalf("presentation changed owner values: %#v", r)
	}
	for _, source := range []string{"publisher", "config", "auth.key"} {
		if err := r.ValidateSubmission(source, map[string]any{"instructions": "injected"}); err == nil {
			t.Fatalf("accepted %s presentation input", source)
		}
	}
	m.Proxy[0].Action.Headers.Set["X-Note"] = HeaderValue{Value: "{{config.instructions}}"}
	if err := m.Validate(); err == nil {
		t.Fatal("presentation accepted in a value template")
	}
}

func TestOrPredicateTruthAndFailedDependency(t *testing.T) {
	condition := `{{ or (is config.a true) (and (is config.b true) (is config.c true)) }}`
	for _, a := range []bool{false, true} {
		for _, b := range []bool{false, true} {
			for _, c := range []bool{false, true} {
				got, err := EvaluatePredicate(condition, Context{Config: map[string]any{"a": a, "b": b, "c": c}})
				if err != nil || got != (a || b && c) {
					t.Fatalf("%v %v %v => %v %v", a, b, c, got, err)
				}
			}
		}
	}
	broken := errors.New("invalid dependency")
	got, err := EvaluatePredicate(condition, Context{Config: map[string]any{"a": true}, Errors: map[string]error{"config.c": broken}})
	if got || !errors.Is(err, broken) {
		t.Fatalf("short-circuit bypassed failed dependency: %v %v", got, err)
	}
	refs, err := PredicateReferences(condition)
	if err != nil || !reflect.DeepEqual(refs, []string{"config.a", "config.b", "config.c"}) {
		t.Fatalf("lost dependencies: %v %v", refs, err)
	}
	for _, invalid := range []string{`{{ or (is config.a true) }}`, `{{ or is config.a true }}`, `{{ or (is config.a true) (is config.b true) }`} {
		if _, err := EvaluatePredicate(invalid, Context{}); err == nil {
			t.Fatalf("accepted malformed predicate %s", invalid)
		}
	}
}
