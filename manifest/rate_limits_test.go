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
		{"zero period", func(v map[string]any) { v["period_seconds"] = 0 }, false},
		{"unbounded period", func(v map[string]any) { v["period_seconds"] = MaxRateLimitPeriodSeconds + 1 }, false},
		{"empty label", func(v map[string]any) { v["label"] = " " }, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			limit := map[string]any{"label": "Sent messages", "min": 0, "max": 10, "default": 5, "period_seconds": 60}
			tc.mutate(limit)
			base["rate_limits"] = map[string]any{"sent_messages": limit}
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
