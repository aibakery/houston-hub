package typecheck

import (
	"context"
	"github.com/aibakery/houston-hub/manifest"
	"testing"
)

func TestPresentationHasNoRuntimeConfigValue(t *testing.T) {
	m := manifest.Manifest{Files: []string{"main.luau"}, Config: map[string]manifest.Field{"note": {Type: "markdown", Content: "Static instructions"}, "mode": {Type: "string", Required: true}}}
	for _, tc := range []struct {
		source string
		bad    bool
	}{{`return {mode=function():string return config.mode end}`, false}, {`return {note=function() return config.note end}`, true}} {
		err := Check(context.Background(), "", m, map[string]string{"main.luau": tc.source})
		if (err != nil) != tc.bad {
			t.Fatalf("bad=%v: %v", tc.bad, err)
		}
	}
}
