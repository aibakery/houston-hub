// Conformance tests exercise the same subprocess and projection used for publication.
package conformance

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/aibakery/houston-hub/manifest"
)

func fixtureHost(t *testing.T) string {
	t.Helper()
	binary := os.Getenv("HOUSTON_RUNTIME")
	if binary == "" {
		binary = "houston-runtime"
	}
	found, err := exec.LookPath(binary)
	if err != nil {
		t.Fatal("real fixture host required: ", err)
	}
	absolute, err := filepath.Abs(found)
	if err != nil {
		t.Fatal(err)
	}
	return absolute
}
func TestPublicationProjectsConfigAndRequiresEveryVariant(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"config":{"enabled":{"default":false,"label":"Enabled","type":"boolean"},"private":{"label":"Private","required":true,"type":"secret"}},"description":"Publication projection","files":["main.lua"],"name":"Fixture","proxy":[{"action":{"headers":{"set":{"Authorization":"{{config.private}}"}}},"if":"{{ is config.enabled false }}","match":{"host":["one.example.com"],"protocol":"http"}},{"action":{"headers":{"set":{"Authorization":"{{config.private}}"}}},"if":"{{ is config.enabled true }}","match":{"host":["two.example.com"],"protocol":"http"}}],"schema_version":2}`))
	if err != nil {
		t.Fatal(err)
	}
	modules := map[string]string{"main.lua": `return {help=function() return "read() returns the configured enabled value" end,read=function() return config.enabled end}`}
	fixtures := map[string]string{"disabled.lua": `return {scenario={config={private="synthetic"}},run=function(c) assert(c.read()==false) end}`}
	binary := fixtureHost(t)
	if err := Check(context.Background(), binary, *m, modules, fixtures); err == nil || !strings.Contains(err.Error(), "proxy rule 1") {
		t.Fatalf("missing variant accepted: %v", err)
	}
	fixtures["enabled.lua"] = `return {scenario={config={private="synthetic"}},config={enabled=true},run=function(c) assert(c.read()==true) end}`
	if err := Check(context.Background(), binary, *m, modules, fixtures); err != nil {
		t.Fatal(err)
	}
	modules["main.lua"] = `http.request({method="GET",url="https://one.example.com"}); return {help=function() return "read() returns the configured enabled value" end,read=function() return config.enabled end}`
	if err := Check(context.Background(), binary, *m, modules, fixtures); err == nil {
		t.Fatal("network initialization accepted through fixture mocks")
	}
}
func TestPublicationRequiresBehaviorFixtures(t *testing.T) {
	if Check(context.Background(), "", manifest.Manifest{}, nil, nil) == nil {
		t.Fatal("publication accepted no behavioral evidence")
	}
}

func TestPublicationFixturesUseNativeIOOperations(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"files":["main.lua"],"name":"I/O fixture","proxy":[{"action":{},"match":{"host":["example.com"],"protocol":"http"}}],"schema_version":2}`))
	if err != nil {
		t.Fatal(err)
	}
	modules := map[string]string{"main.lua": `return {
        help=function() return "copy() downloads binary fixture bytes to a session file" end,
        copy=function()
            local request=http.request({method="GET",url="https://example.com/data",headers={accept={"application/octet-stream"}}})
            local response=await(request)
            assert(response.statusCode==200 and await(request).body==response.body)
            local output=fs.open("binary.dat","w")
            assert(await(output)==output)
            output:write(response.body)
            local closing=output:close()
            assert(output:close()==closing)
            await(closing)
            local input=fs.open("binary.dat","r")
            local content=await(input:readAll())
            await(input:close())
            return #content, string.byte(content,1), string.byte(content,2)
        end,
    }`}
	fixtures := map[string]string{"io.lua": `return {
        scenario={},
        configure=function()
            fs=fixture.files()
            http={request=function(options)
                assert(options.headers.accept[1]=="application/octet-stream")
                return fixture.operation({statusCode=200,headers={},body=fixture.reader(string.char(0,255))})
            end}
        end,
        run=function(c)
            local length,first,second=c.copy()
            assert(length==2 and first==0 and second==255)
            local ok,err=pcall(function() await({}) end)
            assert(not ok and err.code=="invalid_argument")
        end,
    }`}
	if err := Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err != nil {
		t.Fatal(err)
	}
}

func TestPublicationStreamContractsPreserveNativeValues(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"files":["main.lua"],"name":"Stream fixture","proxy":[{"action":{},"match":{"host":["example.com"],"protocol":"http"}}],"schema_version":2}`))
	if err != nil {
		t.Fatal(err)
	}
	modules := map[string]string{"main.lua": `
        local calls=0
        return {
            help={text="Read and consume native streams.",functions={
                source={description="Open fixture bytes.",args={},
                    inputSchema={type="object",additionalProperties=false,examples={{}}},
                    outputSchema={type="object",properties={body={["x-houston-type"]="reader"}},required={"body"}}},
                consume={description="Consume a supplied Reader.",
                    inputSchema={type="object",properties={body={["x-houston-type"]="reader"}},required={"body"},examples={{body="example bytes"}}},
                    outputSchema={type="object",properties={length={type="integer"},last={type="integer"},calls={type="integer"}},required={"length","last","calls"}}},
            }},
            source=function() calls+=1; return {body=stream.concat({"binary"..string.char(0,255)})} end,
            consume=function(options)
                calls+=1
                local content=await(options.body:readAll())
                return {length=#content,last=string.byte(content,-1),calls=calls}
            end,
        }`}
	fixtures := map[string]string{"streams.lua": `return {scenario={},run=function(c)
        local source=c.source()
        local ok=pcall(function() c.consume({body={id="forged",__houston_stream="reader"}}) end)
        assert(not ok)
        local result=c.consume({body=source.body})
        assert(result.length==8 and result.last==255 and result.calls==2)
        local sample=fixture.example("consume")
        assert(sample.length==13 and sample.last==string.byte("s") and sample.calls==3)
        local second=c.source()
        assert(await(second.body:readAll())=="binary"..string.char(0,255))
    end}`}
	if err := Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err != nil {
		t.Fatal(err)
	}
	// The annotation is an executable contract; changing its kind must reject
	// the actual Reader output rather than coercing or consuming its contents.
	modules["main.lua"] = strings.ReplaceAll(modules["main.lua"], `["x-houston-type"]="reader"`, `["x-houston-type"]="writer"`)
	if err := Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err == nil {
		t.Fatal("Writer contract accepted a Reader")
	}
}

func TestPublicationProjectsKnownAuthRestrictions(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"auth":{"oauth":{"authorize_url":"https://example.com/auth","client_auth":"none","client_id":"{{config.client_id}}","label":"OAuth","pkce":"S256","scopes":[{"values":["read","write"]}],"token_url":"https://example.com/token","type":"oauth2"}},"config":{"client_id":{"default":"public-id","label":"Client","type":"string"}},"files":["main.lua"],"name":"OAuth fixture","proxy":[{"action":{},"match":{"host":["example.com"],"protocol":"http"}}],"schema_version":2}`))
	if err != nil {
		t.Fatal(err)
	}
	modules := map[string]string{"main.lua": `assert(auth.method=="oauth"); local c={help=function() return "Configured OAuth fixture help" end,read=function() return auth.scopes end}; if auth.scopes and table.find(auth.scopes,"write") then c.write=function() end end; return c`}
	fixtures := map[string]string{
		"read.lua":    `return {scenario={auth_method="oauth",granted_scopes={"read","private-upstream-value"}},run=function(c) assert(c.write==nil); local scopes=c.read(); assert(#scopes==1 and scopes[1]=="read") end}`,
		"write.lua":   `return {scenario={auth_method="oauth",granted_scopes={"read","write"}},run=function(c) assert(type(c.write)=="function") end}`,
		"unknown.lua": `return {scenario={auth_method="oauth"},run=function(c) assert(c.read()==nil) end}`,
	}
	if err := Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err != nil {
		t.Fatal(err)
	}
}

func TestPublicationProjectsBoundFacts(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"auth":{"oauth":{"authorize_url":"https://example.com/auth","client_auth":"none","client_id":"{{config.client_id}}","label":"OAuth","pkce":"S256","token_response":{"facts":{"team_id":"/team/id"}},"token_url":"https://example.com/token","type":"oauth2"}},"config":{"client_id":{"default":"public-id","label":"Client","type":"string"}},"files":["main.lua"],"name":"Facts fixture","proxy":[{"action":{},"match":{"host":["example.com"],"path":["/teams/{{auth.oauth.team_id}}"],"protocol":"http"}}],"schema_version":2}`))
	if err != nil {
		t.Fatal(err)
	}
	modules := map[string]string{"main.lua": `local team=assert(auth.facts and auth.facts.team_id); assert(not pcall(function() auth.facts.team_id="forged" end)); return {help=function() return "team() returns the bound team" end,team=function() return team end}`}
	fixtures := map[string]string{"facts.lua": `return {scenario={auth_method="oauth",facts={team_id="T1"}},run=function(c) assert(c.team()=="T1") end}`}
	if err := Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err != nil {
		t.Fatal(err)
	}
	method := m.Auth["oauth"]
	method.Account = &manifest.OAuthAccount{URL: "https://example.com/account", Label: "/name", Facts: method.TokenResponse.Facts}
	method.TokenResponse.Facts = nil
	m.Auth["oauth"] = method
	if err := Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err != nil {
		t.Fatalf("account-response facts were not projected to the connector: %v", err)
	}
	fixtures["facts.lua"] = `return {scenario={auth_method="oauth",facts={team_id="T1",other="x"}},run=function() end}`
	if err := Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err == nil || !strings.Contains(err.Error(), "fact other is not declared") {
		t.Fatalf("undeclared fixture fact accepted: %v", err)
	}
}

func TestPublicationRequiresLuaHelp(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"files":["main.lua"],"name":"Fixture","proxy":[{"action":{},"match":{"host":["mail.example.com"],"protocol":"http"}}],"schema_version":2}`))
	if err != nil {
		t.Fatal(err)
	}
	err = Check(context.Background(), fixtureHost(t), *m, map[string]string{"main.lua": `return {read=function() return true end}`}, map[string]string{"test.lua": `return {scenario={},run=function(c) assert(c.read()) end}`})
	if err == nil || !strings.Contains(err.Error(), "requires connector Lua help") {
		t.Fatal(err)
	}
}

func TestPublicationComparesCompleteConfiguredHelp(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"files":["main.lua"],"name":"Namespace fixture","proxy":[{"action":{},"match":{"host":["example.com"],"protocol":"http"}}],"schema_version":2}`))
	if err != nil {
		t.Fatal(err)
	}
	modules := map[string]string{"main.lua": `
        local record = {
            description=tostring("Read the configured value."), args={},
            inputSchema={type="object",additionalProperties=false,examples={{}}},
            outputSchema={type="object",properties={value={type="integer"}},required={"value"}},
        }
        return {
            help={text="Explore available operations.",sections={usage=tostring("Usage notes.")}},
            websites={
                help={text="Manage websites.",functions={list=record}},
                list=function() return {value=7} end,
            },
        }
    `}
	valid := `return {scenario={},run=function(c)
        assert(c.websites.list().value==7)
        assert(fixture.example("websites.list").value==7)
    end}`
	binary := fixtureHost(t)
	if err := Check(context.Background(), binary, *m, modules, map[string]string{"namespaces.lua": valid}); err != nil {
		t.Fatal(err)
	}
	// Fixtures may replace native primitives for provider mocks. Those overrides
	// must not change metadata while keeping identical callable exports and root text.
	for _, field := range []string{"Usage notes.", "Read the configured value."} {
		t.Run(field, func(t *testing.T) {
			fixture := `return {scenario={},configure=function()
                local original=tostring
                tostring=function(value)
                    if value==` + strconv.Quote(field) + ` then return "Changed metadata." end
                    return original(value)
                end
            end,run=function(c) assert(c.websites.list().value==7) end}`
			err := Check(context.Background(), binary, *m, modules, map[string]string{"changed.lua": fixture})
			if err == nil || !strings.Contains(err.Error(), "changed configured help") {
				t.Fatalf("metadata change accepted: %v", err)
			}
		})
	}
}

func TestConfiguredLuaHelpIsOfflineAndMatchesExports(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"schema_version":2,"name":"Help fixture","files":["main.lua"],"access":[{"name":"data","label":"Access","levels":[{"value":"read","label":"Read"},{"value":"write","label":"Write"}],"default":"read"}],"proxy":[{"match":{"protocol":"http","host":["example.com"]},"action":{}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	source := `local c={read=function() return true end}; if access.data=="write" then c.write=function() return true end end; c.help=function() local names={}; for name in c do if name~="help" then names[#names+1]=name.."()" end end; table.sort(names); return table.concat(names," ") end; return c`
	for _, access := range []string{"read", "write"} {
		resolved, err := m.Resolve(manifest.Inputs{Access: map[string]string{"data": access}})
		if err != nil {
			t.Fatal(err)
		}
		var result struct {
			Type    string   `json:"type"`
			Exports []string `json:"exports"`
			Help    string   `json:"help"`
			Returns []any    `json:"returns"`
		}
		input := map[string]any{"files": m.Files, "modules": map[string]string{"main.lua": source}, "access": resolved.Context.Access, "config": resolved.PublicConfig, "protocols": []string{"http"}, "args": []any{}}
		if err = call(context.Background(), fixtureHost(t), "connector-host", input, &result); err != nil {
			t.Fatal(err)
		}
		want := "read()"
		if access == "write" {
			want += " write()"
		}
		if result.Help != want || strings.Contains(strings.Join(result.Exports, " "), "help") {
			t.Fatalf("%s result %+v", access, result)
		}
	}
	fixtures := map[string]string{"test.lua": `return {scenario={},run=function(c) assert(c.read()) end}`}
	modules := map[string]string{"main.lua": `return {read=function() return true end,help=function() http.request({method="GET",url="https://example.com"}); return "read()" end}`}
	if err = Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err == nil {
		t.Fatal("network help accepted")
	}
}

func TestFixturesResolveDatabaseConnectionsAndExpectedSettingsErrors(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"schema_version":2,"name":"Database","files":["main.lua"],"config":{"port":{"type":"integer","label":"Port","default":5432},"password":{"type":"secret","label":"Password","required":true}},"proxy":[{"match":{"protocol":"postgres"},"action":{"connection":{"host":"db.example.com","port":"{{config.port}}","database":"app","user":"reader","password":"{{config.password}}"}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	modules := map[string]string{"main.lua": `return {help=function() return "ping() returns pong" end,ping=function() return "pong" end}`}
	binary := fixtureHost(t)
	valid := `return {scenario={config={password="synthetic"}},run=function(c) assert(c.ping()=="pong") end}`
	for fixture, want := range map[string]string{
		`return {scenario={config={password="synthetic",port=70000},settings_error="invalid resolved port"}}`: "",
		`return {scenario={config={password="synthetic",port=70000},settings_error="another error"}}`:         `want an error containing "another error"`,
		`return {scenario={config={password="synthetic"},settings_error="invalid resolved port"}}`:            "got <nil>",
	} {
		err := Check(context.Background(), binary, *m, modules, map[string]string{"valid.lua": valid, "settings.lua": fixture})
		if want == "" && err != nil || want != "" && (err == nil || !strings.Contains(err.Error(), want)) {
			t.Fatalf("%s: want %q, got %v", fixture, want, err)
		}
	}
}

func TestFixturesServeEveryActiveProtocolTogether(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"schema_version":2,"name":"Mixed","files":["main.lua"],
		"access":[
			{"name":"events","label":"Events","levels":[{"value":"none","label":"None"},{"value":"read","label":"Read"}],"default":"read"},
			{"name":"mail","label":"Mail","levels":[{"value":"none","label":"None"},{"value":"read","label":"Read"}],"default":"read"},
			{"name":"data","label":"Data","levels":[{"value":"none","label":"None"},{"value":"read","label":"Read"}],"default":"read"}],
		"config":{"password":{"type":"secret","label":"Password","required":true}},
		"proxy":[
			{"if":"{{ allows access.events \"read\" }}","match":{"protocol":"http","host":["calendar.example.com"]},"action":{}},
			{"access":"mail","match":{"protocol":"imap"},"action":{"connection":{"host":"imap.example.com","user":"ada@example.com","password":"{{config.password}}"}}},
			{"access":"data","match":{"protocol":"postgres"},"action":{"connection":{"host":"db.example.com","database":"app","user":"ada","password":"{{config.password}}"}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	modules := map[string]string{"main.lua": `return {
        help=function() return "globals() reports which transports are present" end,
        globals=function() return tostring(http~=nil) .. " " .. tostring(imap~=nil) .. " " .. tostring(postgres~=nil) end,
    }`}
	fixture := func(access, want string) string {
		return `return {scenario={config={password="synthetic"},access={` + access + `}},run=function(c)
            local got=c.globals()
            assert(got=="` + want + `", got)
        end}`
	}
	fixtures := map[string]string{
		"all.lua":      fixture(`events="read",mail="read",data="read"`, "true true true"),
		"calendar.lua": fixture(`events="read",mail="none",data="none"`, "true false false"),
		"native.lua":   fixture(`events="none",mail="read",data="read"`, "false true true"),
		"mail.lua":     fixture(`events="none",mail="read",data="none"`, "false true false"),
	}
	if err := Check(context.Background(), fixtureHost(t), *m, modules, fixtures); err != nil {
		t.Fatal(err)
	}
}

func TestPublicationExecutesPrivateFilesystemAdapters(t *testing.T) {
	m, err := manifest.Parse([]byte(`{"schema_version":2,"name":"Filesystem","help":"Mount the volume.","volumes":{".":{"native":"storage","root":"."}},"proxy":[{"match":{"protocol":"filesystem"},"storage_access":{"mode":"read"},"action":{"filesystem":{"module":"adapter.luau","root":"/reports"}}}]}`))
	if err != nil {
		t.Fatal(err)
	}
	fixtures := map[string]string{"settings.json": `{"scenario":{},"protocol":"filesystem","volumes":{".":{"native":"storage","writable":false}}}`, "behavior.luau": `return {scenario={},run=function() assert(fixture.volume('adapter.luau','stat',{'file'}).name=='file') end}`}
	modules := map[string]string{"adapter.luau": `return {stat=function(path) assert(volume.root()=='/reports'); return {name=path,kind='file',size=0} end}`}
	binary := fixtureHost(t)
	if err := Check(context.Background(), binary, *m, modules, fixtures); err != nil {
		t.Fatal(err)
	}
	for _, source := range []string{`return nil`, `return {stat=function() return {name='wrong'} end}`} {
		modules["adapter.luau"] = source
		if err := Check(context.Background(), binary, *m, modules, fixtures); err == nil {
			t.Fatal("adapter behavior was not executed")
		}
	}
	delete(modules, "adapter.luau")
	if err := Check(context.Background(), binary, *m, modules, fixtures); err == nil {
		t.Fatal("missing private module accepted")
	}
}
