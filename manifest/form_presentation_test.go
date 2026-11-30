package manifest

import (
	"errors"
	"reflect"
	"testing"
)

func presentationManifest(fields string) []byte {
	return []byte(`{"schema_version":2,"name":"Form","files":["main.luau"],"config":{` + fields + `},"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{}}]}`)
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
