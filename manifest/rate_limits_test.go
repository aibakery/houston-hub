package manifest

import (
	"encoding/json"
	"testing"
)

func TestRateLimitManifestContract(t *testing.T) {
	m := example(t, 1)
	raw, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	var base map[string]any
	if err := json.Unmarshal(raw, &base); err != nil {
		t.Fatal(err)
	}
	for _, scope := range []string{"connection", "user"} {
		for _, tc := range []struct {
			name   string
			mutate func(map[string]any)
			valid  bool
		}{
			{"bounded", func(map[string]any) {}, true},
			{"zero blocks", func(v map[string]any) { v["default"] = 0 }, true},
			{"missing minimum", func(v map[string]any) { delete(v, "min") }, false},
			{"missing default", func(v map[string]any) { delete(v, "default") }, false},
			{"negative minimum", func(v map[string]any) { v["min"] = -1 }, false},
			{"default above maximum", func(v map[string]any) { v["default"] = 11 }, false},
			{"default below minimum", func(v map[string]any) { v["min"] = 6 }, false},
			{"unsafe maximum", func(v map[string]any) { v["max"] = int64(MaxInteger) + 1 }, false},
			{"fractional maximum", func(v map[string]any) { v["max"] = 8.5 }, false},
		} {
			t.Run(scope+"/"+tc.name, func(t *testing.T) {
				bounds := map[string]any{"min": 0, "max": 10, "default": 5}
				tc.mutate(bounds)
				base["rate_limits"] = map[string]any{"sent_messages": map[string]any{"label": "Sent messages", "period_seconds": 60, scope: bounds}}
				raw, err := json.Marshal(base)
				if err != nil {
					t.Fatal(err)
				}
				parsed, err := Parse(raw)
				if (err == nil) != tc.valid {
					t.Fatalf("valid=%v error=%v", tc.valid, err)
				}
				if tc.valid && parsed.RateLimits["sent_messages"].PeriodSeconds != 60 {
					t.Fatal("declaration not preserved")
				}
			})
		}
	}
	for _, tc := range []struct {
		name  string
		limit RateLimit
		valid bool
	}{
		{"both", RateLimit{Label: "Writes", PeriodSeconds: 60, Connection: &RateLimitBounds{Max: 10, Default: 5}, User: &RateLimitBounds{Max: 5, Default: 2}}, true},
		{"no scope", RateLimit{Label: "Writes", PeriodSeconds: 60}, false},
		{"zero period", RateLimit{Label: "Writes", Connection: &RateLimitBounds{Max: 10}}, false},
		{"unbounded period", RateLimit{Label: "Writes", PeriodSeconds: MaxRateLimitPeriodSeconds + 1, User: &RateLimitBounds{Max: 10}}, false},
		{"empty label", RateLimit{Label: " ", PeriodSeconds: 60, User: &RateLimitBounds{Max: 10}}, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			m.RateLimits = map[string]RateLimit{"writes": tc.limit}
			if err := m.Validate(); (err == nil) != tc.valid {
				t.Fatalf("valid=%v error=%v", tc.valid, err)
			}
		})
	}
}

func TestRateLimitOptionalDeclaration(t *testing.T) {
	for _, tc := range []struct {
		value           string
		optional, valid bool
	}{
		{"true", true, true}, {"false", false, true}, {"1", false, false}, {`"true"`, false, false},
	} {
		raw := []byte(`{"schema_version":2,"name":"Budget","files":["main.lua"],"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{}}],"rate_limits":{"reads":{"label":"Reads","optional":` + tc.value + `,"period_seconds":60,"connection":{"min":0,"max":100,"default":10}}}}`)
		parsed, err := Parse(raw)
		if (err == nil) != tc.valid {
			t.Fatalf("optional=%s error=%v", tc.value, err)
		}
		if err == nil && parsed.RateLimits["reads"].Optional != tc.optional {
			t.Fatal("optional declaration changed during parsing")
		}
	}
}

func TestRateLimitVisibilityUsesPublicSettingsWithoutReauthorizationDependency(t *testing.T) {
	m := example(t, 1)
	no := false
	if m.Config == nil {
		m.Config = map[string]Field{}
	}
	m.Config["show_limits"] = Field{Type: "boolean", Label: "Show budgets", Default: true, ReauthorizeOnChange: &no}
	m.Access = append(m.Access, AccessRow{Name: "sending", Label: "Sending", Default: "none", Levels: []Option{{Value: "none", Label: "None"}, {Value: "send", Label: "Send"}}})
	limit := RateLimit{Label: "Sends", PeriodSeconds: 60, Connection: &RateLimitBounds{Max: 10, Default: 5}, If: `{{ and (is config.show_limits true) (allows access.sending "send") }}`}
	m.RateLimits = map[string]RateLimit{"sends": limit}
	if err := m.Validate(); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		show    bool
		level   string
		visible bool
	}{{true, "send", true}, {false, "send", false}, {true, "none", false}} {
		context := Context{Config: map[string]any{"show_limits": tc.show}, Access: m.AccessLevels(map[string]string{"sending": tc.level})}
		visible, err := EvaluatePredicate(limit.If, context)
		if err != nil || visible != tc.visible {
			t.Fatalf("visible=%v want=%v error=%v", visible, tc.visible, err)
		}
	}
	for _, predicate := range []string{`{{ is config.unknown true }}`, `{{ isDefined config.client_secret }}`, `{{ isDefined publisher.region }}`, `{{ isDefined auth.api_key }}`} {
		limit.If = predicate
		m.RateLimits["sends"] = limit
		if err := m.Validate(); err == nil {
			t.Fatalf("accepted nonpublic or undeclared visibility: %s", predicate)
		}
	}
}
