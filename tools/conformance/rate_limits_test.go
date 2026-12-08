package conformance

import (
	"context"
	"fmt"
	"testing"

	"github.com/aibakery/houston-hub/manifest"
)

func TestRateLimitFixturesEnforceOptionalScopesAtomically(t *testing.T) {
	binary := fixtureHost(t)
	for _, tc := range []struct {
		name, scopes, constrained string
	}{
		{"connection only", `"connection":{"min":0,"max":10,"default":2}`, "connection"},
		{"user only", `"user":{"min":0,"max":10,"default":2}`, "user"},
		{"connection exhausted", `"connection":{"min":0,"max":10,"default":2},"user":{"min":0,"max":10,"default":5}`, "connection"},
		{"user exhausted", `"connection":{"min":0,"max":10,"default":5},"user":{"min":0,"max":10,"default":2}`, "user"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			m, err := manifest.Parse([]byte(`{"schema_version":2,"name":"Budget fixture","files":["main.lua"],"config":{"show":{"type":"boolean","label":"Show budget","default":false,"reauthorize_on_change":false}},"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{}}],"rate_limits":{"writes":{"label":"Writes","period_seconds":60,"if":"{{ is config.show true }}",` + tc.scopes + `}}}`))
			if err != nil {
				t.Fatal(err)
			}
			modules := map[string]string{"main.lua": `return {help=function() return "use(amount) reserves writes; usage() reads usage" end,use=function(amount) return houston.rateLimit.consume("writes",amount) end,usage=function() return houston.rateLimit.get("writes") end}`}
			fixture := fmt.Sprintf(`return {scenario={},run=function(c)
                local initial=c.usage()
                assert(initial.name=="writes" and initial.period_seconds==60 and initial.enabled==true)
                for _,scope in {"connection","user"} do
                    if initial[scope] then assert(initial[scope].used==0 and initial[scope].reset_at==nil) end
                end
                -- The false visibility condition never disables enforcement.
                local ok,err=pcall(c.use,3)
                assert(not ok and err.code=="rate_limited")
                local rejected=c.usage()
                for _,scope in {"connection","user"} do
                    if initial[scope] then assert(rejected[scope].used==0 and rejected[scope].reset_at==nil) else assert(rejected[scope]==nil) end
                end
                local charged=c.use(2)
                assert(charged[%q].remaining==0)
                for _,scope in {"connection","user"} do
                    if initial[scope] then assert(charged[scope].used==2 and type(charged[scope].reset_at)=="string") end
                end
                ok,err=pcall(c.use,1)
                assert(not ok and err.code=="rate_limited")
                local after=c.usage()
                for _,scope in {"connection","user"} do
                    if initial[scope] then assert(after[scope].used==2 and after[scope].reset_at==charged[scope].reset_at) end
                end
            end}`, tc.constrained)
			if err := Check(context.Background(), binary, *m, modules, map[string]string{"limits.lua": fixture}); err != nil {
				t.Fatal(err)
			}
		})
	}
}
