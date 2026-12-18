package manifest

import "testing"

func TestPlaceholderRulesRemainPresentationOnly(t *testing.T) {
	m, err := Parse(presentationManifest(`"mode":{"type":"string","label":"Mode","default":"secure","order":10},"port":{"type":"integer","label":"Port","order":0,"placeholder":"21","placeholder_rules":[{"if":"{{ is config.mode \"secure\" }}","value":"990"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	for _, mode := range []string{"secure", "other"} {
		input := Inputs{Config: map[string]any{"mode": mode}}
		for _, supplied := range []bool{false, true} {
			if supplied {
				input.Config["port"] = 2121
			}
			resolved, err := m.Resolve(input)
			if err != nil {
				t.Fatal(err)
			}
			if resolved.ConnectionFields[0].Name != "mode" {
				t.Fatal("placeholder controller follows its dependent input")
			}
			hint := "21"
			if mode == "secure" {
				hint = "990"
			}
			for _, field := range resolved.ConfigFields {
				if field.Name == "port" && (field.Field.Placeholder != hint || field.Field.PlaceholderRules != nil) {
					t.Fatalf("incorrect rendered hint: %#v", field)
				}
			}
			value, present := resolved.PublicConfig["port"]
			if present != supplied || supplied && value != 2121 {
				t.Fatalf("hint changed configuration: %#v", resolved.PublicConfig)
			}
		}
	}
	for _, fields := range []string{
		`"secret":{"type":"secret","label":"Secret"},"port":{"type":"integer","label":"Port","placeholder_rules":[{"value":"{{config.secret}}"}]}`,
		`"secret":{"type":"secret","label":"Secret"},"port":{"type":"integer","label":"Port","placeholder_rules":[{"if":"{{ isDefined config.secret }}","value":"22"}]}`,
		`"a":{"type":"integer","label":"A","placeholder_rules":[{"value":"{{config.b}}"}]},"b":{"type":"integer","label":"B","placeholder_rules":[{"value":"{{config.a}}"}]}`,
		`"port":{"type":"integer","label":"Port","placeholder_rules":[{"request":{"url":"https://example.com"},"select":"/port"}]}`,
	} {
		if _, err := Parse(presentationManifest(fields)); err == nil {
			t.Fatal("unsafe or cyclic presentation rule accepted")
		}
	}
}

func TestConditionalOptionsPreserveEligibleChoices(t *testing.T) {
	m, err := Parse(presentationManifest(`"mode":{"type":"string","label":"Mode","default":"editable","order":10},"choice":{"type":"string","label":"Access","order":0,"default":"read","required":true,"options":[{"value":"read","label":"Read"},{"value":"write","label":"Write","if":"{{ is config.mode \"editable\" }}"},{"value":"custom","label":"Custom"}]},"paths":{"type":"string","label":"Paths","if":"{{ is config.choice \"custom\" }}","required":true}`))
	if err != nil {
		t.Fatal(err)
	}
	for _, mode := range []string{"editable", "readonly"} {
		for _, choice := range []string{"read", "write", "custom"} {
			input := Inputs{Config: map[string]any{"mode": mode, "choice": choice, "paths": "/Reports"}}
			r, err := m.Resolve(input)
			if err != nil {
				t.Fatal(err)
			}
			if r.ConnectionFields[0].Name != "mode" {
				t.Fatal("option controller follows its dependent input")
			}
			want := choice
			if mode == "readonly" && choice == "write" {
				want = "read"
			}
			if r.PublicConfig["choice"] != want {
				t.Fatalf("selected access: %#v", r.PublicConfig)
			}
			if (r.PublicConfig["paths"] == "/Reports") != (choice == "custom") {
				t.Fatalf("custom scope changed: %#v", r.PublicConfig)
			}
			for _, f := range r.ConfigFields {
				if f.Name == "choice" {
					for _, o := range f.Field.Options {
						if o.If != "" || mode == "readonly" && o.Value == "write" {
							t.Fatalf("inactive option exposed: %#v", o)
						}
					}
				}
			}
		}
	}
	if _, err := m.Resolve(Inputs{Config: map[string]any{"choice": "unknown"}}); err == nil {
		t.Fatal("unknown option accepted")
	}
	choice := m.Config["choice"]
	choice.Default = "write"
	m.Config["choice"] = choice
	if _, err := m.Resolve(Inputs{Config: map[string]any{"mode": "readonly", "choice": "write"}}); err == nil {
		t.Fatal("inactive fallback default accepted")
	}
	mode := m.Config["mode"]
	mode.Default = nil
	mode.Required = true
	m.Config["mode"] = mode
	for _, input := range []Inputs{{Config: map[string]any{"choice": "write"}}, {Config: map[string]any{"mode": 12, "choice": "write"}}} {
		if _, err := m.Resolve(input); err == nil {
			t.Fatal("invalid option prerequisite accepted")
		}
	}
	m.Config["choice"] = Field{Type: "string", Label: "Access", Required: true, Options: []Option{{Value: "write", Label: "Write", If: `{{ is config.mode "editable" }}`}}}
	if _, err := m.Resolve(Inputs{Config: map[string]any{"mode": "readonly", "choice": "write"}}); err == nil {
		t.Fatal("empty choice set accepted")
	}
	for _, fields := range []string{
		`"secret":{"type":"secret","label":"Secret"},"choice":{"type":"string","label":"Choice","options":[{"value":"a","label":"A","if":"{{ isDefined config.secret }}"}]}`,
		`"a":{"type":"string","label":"A","options":[{"value":"a","label":"A","if":"{{ is config.b \"b\" }}"}]},"b":{"type":"string","label":"B","options":[{"value":"b","label":"B","if":"{{ is config.a \"a\" }}"}]}`,
	} {
		if _, err := Parse(presentationManifest(fields)); err == nil {
			t.Fatal("unsafe or cyclic options accepted")
		}
	}
}
