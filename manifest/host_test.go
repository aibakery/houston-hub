package manifest

import (
	"encoding/json"
	"errors"
	"os"
	"slices"
	"strconv"
	"strings"
	"testing"
)

func TestCheckHost(t *testing.T) {
	for _, c := range []struct {
		value     string
		allowPort bool
		want      error
	}{
		{"db.example.com", false, nil},
		{"db.example.com.", false, nil},
		{"xn--bcher-kva.example", false, nil},
		{"localhost", false, nil},
		{"10.0.0.12", false, nil},
		{"::1", false, nil},
		{"fd7a:115c:a1e0::1", true, ErrHostIPv6Brackets},
		{"fd7a::1:8443", true, ErrHostIPv6Brackets},
		{"[fd7a:115c:a1e0::1]", true, nil},
		{"[::1]", false, ErrHostInvalidName},
		{"10.0.0.256", false, ErrHostInvalidName},
		{"10.0.12", false, ErrHostInvalidName},
		{"999.1.1.1:8443", true, ErrHostInvalidName},
		{"db.example.com.123", false, ErrHostInvalidName},
		{"db1.example.com", false, nil},
		{"dav.example.com:8443", true, nil},
		{"10.0.0.12:8080", true, nil},
		{"[::1]:5432", true, nil},
		{"[fd7a:115c:a1e0::1]:443", true, nil},
		{"db.example.com:5432", false, ErrHostPort},
		{"[::1]:5432", false, ErrHostPort},
		{"dav.example.com:0", true, ErrHostInvalidPort},
		{"dav.example.com:65536", true, ErrHostInvalidPort},
		{"dav.example.com:+80", true, ErrHostInvalidPort},
		{"dav.example.com:", true, ErrHostInvalidPort},
		{"dav.example.com:https", true, ErrHostInvalidPort},
		{"https://db.example.com", true, ErrHostScheme},
		{"postgresql://reader@db.example.com/app", false, ErrHostScheme},
		{"reader@db.example.com", false, ErrHostUserInfo},
		{"db.example.com/app", false, ErrHostPath},
		{"db.example.com?sslmode=require", false, ErrHostPath},
		{"db.example.com#main", false, ErrHostPath},
		{"", true, ErrHostEmpty},
		{" db.example.com", false, ErrHostInvalidName},
		{"db example.com", false, ErrHostInvalidName},
		{"db_1.example.com", false, ErrHostInvalidName},
		{"-db.example.com", false, ErrHostInvalidName},
		{"db..example.com", false, ErrHostInvalidName},
		{"bücher.example", false, ErrHostInvalidName},
		{strings.Repeat("a", 64) + ".example.com", false, ErrHostInvalidName},
		{strings.Repeat("abcdefghi.", 26) + "com", false, ErrHostInvalidName},
		{"[db.example.com]:5432", true, ErrHostInvalidName},
		{"[::1:5432", true, ErrHostInvalidName},
	} {
		if err := CheckHost(c.value, c.allowPort); !errors.Is(err, c.want) || (err == nil) != (c.want == nil) {
			t.Errorf("CheckHost(%q, %v) = %v, want %v", c.value, c.allowPort, err, c.want)
		}
	}
}

func TestHostFormatFieldShape(t *testing.T) {
	for _, source := range []string{"config", "publisher", "auth"} {
		for field, valid := range map[string]bool{
			`{"type":"string","label":"Host","format":"host"}`:                                                   true,
			`{"type":"string","label":"Host","format":"host","display":"plain","default":"api.example.com"}`:     true,
			`{"type":"string","label":"Host","format":"host","multiline":true}`:                                  false,
			`{"type":"string","label":"Host","format":"host","display":"masked"}`:                                false,
			`{"type":"string","label":"Host","format":"host","options":[{"value":"a.example.com","label":"A"}]}`: false,
			`{"type":"secret","label":"Host","format":"host"}`:                                                   false,
			`{"type":"string","label":"Host","format":"host","default":"https://api.example.com/v1"}`:            false,
			`{"type":"string","label":"Policy","format":"json"}`:                                                 false,
			`{"type":"string","label":"Policy","format":"json","multiline":true}`:                                true,
		} {
			_, err := Parse([]byte(multilineManifest(source, field)))
			if (err == nil) != valid {
				t.Errorf("%s %s: err=%v, want valid=%v", source, field, err, valid)
			}
		}
	}
}

func TestSavedHostValuesStayPlainStrings(t *testing.T) {
	field := Field{Type: "string", Label: "Host", Required: true, Format: FormatHost}
	for _, saved := range []string{"https://db.example.com/x", "reader@db.example.com", "db.example.com:5432"} {
		if err := ValidateValue(field, saved); err != nil {
			t.Errorf("saved value %q refused: %v", saved, err)
		}
	}
	if ValidateValue(field, "") == nil {
		t.Error("required host accepted an empty value")
	}
}

const privateHTTPManifest = `{"schema_version":2,"name":"Self-hosted","files":["main.luau"],"private_networks":@flag@,
	"config":{"host":{"type":"string","label":"Host","required":true,"format":"host"@default@}},
	"auth":{"token":{"type":"manual","label":"Token","config":{"token":{"type":"secret","label":"Token","required":true}}}},
	"proxy":[{"match":{"protocol":"http","host":["@host@"]},"action":{"headers":{"set":{"Authorization":"Bearer {{auth.token.token}}"}}}}]}`

func privateHTTP(host, def string, flag bool) []byte {
	return []byte(strings.NewReplacer("@host@", host, "@default@", def, "@flag@", strconv.FormatBool(flag)).Replace(privateHTTPManifest))
}

func privateDatabase(t *testing.T) *Manifest {
	t.Helper()
	m := example(t, 2)
	host := m.Config["host"]
	host.Format = FormatHost
	m.Config["host"] = host
	m.PrivateNetworks = true
	return m
}

func TestPrivateNetworksAcceptedForHostRules(t *testing.T) {
	m, err := Parse(privateHTTP("{{ config.host }}", `,"default":"dav.example.com:8443"`, true))
	if err != nil {
		t.Fatal(err)
	}
	if !m.HostAcceptsPort("config.host") {
		t.Error("HTTP host field must accept a port")
	}

	db := privateDatabase(t)
	if err := db.Validate(); err != nil {
		t.Fatal(err)
	}
	if db.HostAcceptsPort("config.host") {
		t.Error("database host field must take its port from the port setting")
	}
	host := db.Config["host"]
	host.Default = "db.example.com:5433"
	db.Config["host"] = host
	if err := db.Validate(); !errors.Is(err, ErrHostPort) {
		t.Errorf("database host default with a port: %v", err)
	}
}

func TestPrivateNetworksRefusals(t *testing.T) {
	for name, c := range map[string]struct {
		build func(t *testing.T) *Manifest
		cause string
	}{
		"no host field": {func(t *testing.T) *Manifest {
			m := example(t, 2)
			m.PrivateNetworks = true
			return m
		}, "format host"},
		"database rule with a literal host": {func(t *testing.T) *Manifest {
			m := privateDatabase(t)
			m.Proxy[0].Action.Connection.Host = "db.example.com"
			return m
		}, "{{config.<field>}}"},
		"HTTP rule with a literal host": {func(t *testing.T) *Manifest {
			m, err := Parse(privateHTTP("api.example.com", "", false))
			if err != nil {
				t.Fatal(err)
			}
			return m
		}, "{{config.<field>}}"},
		"IMAP rule": {func(t *testing.T) *Manifest {
			m := privateDatabase(t)
			m.Proxy[0].Match.Protocol = "imap"
			m.Proxy[0].Action.Connection.Database = ""
			delete(m.Config, "database")
			return m
		}, "proxy[0] uses protocol imap"},
		"OAuth method": {func(t *testing.T) *Manifest {
			m := privateDatabase(t)
			m.Config["client_id"] = Field{Type: "string", Label: "Client ID", Required: true}
			m.Auth = map[string]AuthMethod{"oauth": {Type: "oauth2", Label: "Sign in", AuthorizeURL: "https://id.example.com/authorize", TokenURL: "https://id.example.com/token", ClientID: "{{config.client_id}}", ClientAuth: "none"}}
			return m
		}, "auth.oauth"},
		"optional host field": {func(t *testing.T) *Manifest {
			m := privateDatabase(t)
			host := m.Config["host"]
			host.Required = false
			m.Config["host"] = host
			return m
		}, "required host-format field"},
		"Composio method": {func(t *testing.T) *Manifest {
			m := privateDatabase(t)
			m.Publisher = map[string]Field{"auth_config": {Type: "string", Label: "Auth config"}, "api_key": {Type: "secret", Label: "API key"}}
			m.Auth = map[string]AuthMethod{"broker": {Type: "composio", Label: "Connect", App: "example", AuthConfigID: "{{publisher.auth_config}}", APIKey: "{{publisher.api_key}}"}}
			return m
		}, "auth.broker"},
	} {
		t.Run(name, func(t *testing.T) {
			m := c.build(t)
			m.PrivateNetworks = false
			if err := m.Validate(); err != nil {
				t.Fatalf("fixture invalid without the flag: %v", err)
			}
			m.PrivateNetworks = true
			if err := m.Validate(); err == nil || !strings.Contains(err.Error(), "private_networks") || !strings.Contains(err.Error(), c.cause) {
				t.Fatalf("err=%v, want a private_networks refusal naming %q", err, c.cause)
			}
		})
	}
}

func TestHostAcceptsPortOnlyForHTTPHosts(t *testing.T) {
	m, err := Parse(privateHTTP("{{ config.host }}", "", false))
	if err != nil {
		t.Fatal(err)
	}
	if !m.HostAcceptsPort("config.host") {
		t.Error("a host used only as an HTTP match.host must accept a port")
	}
	db := privateDatabase(t)
	db.Proxy = append(db.Proxy, Proxy{Match: ProxyMatch{Protocol: "http", Host: []string{"{{config.host}}"}}})
	if db.HostAcceptsPort("config.host") {
		t.Error("a host a database rule also connects to must take its port from that rule")
	}
}

func TestPrivateNetworksAcceptStorageServers(t *testing.T) {
	data, err := os.ReadFile("../connectors/storage/houston.json")
	if err != nil {
		t.Fatal(err)
	}
	var raw map[string]any
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatal(err)
	}
	raw["private_networks"] = true
	raw["config"].(map[string]any)["host"].(map[string]any)["format"] = FormatHost
	if data, err = json.Marshal(raw); err != nil {
		t.Fatal(err)
	}
	m, err := Parse(data)
	if err != nil {
		t.Fatalf("Storage with a host-format host refused the flag: %v", err)
	}
	if m.HostAcceptsPort("config.host") {
		t.Error("a storage host must take its port from the port setting")
	}
}

func TestDestinationsNameEachActionHostAndPort(t *testing.T) {
	host, port := "{{config.host}}", "{{config.port}}"
	want := []Destination{{host, port}}
	for name, action := range map[string]ProxyAction{
		"database": {Connection: &DatabaseConnection{Host: host, Port: port}},
		"sftp":     {SFTP: &SFTPConnection{Host: host, Port: port}},
		"ftp":      {FTP: &FTPConnection{Host: host, Port: port}},
		"smb":      {SMB: &SMBConnection{Host: host, Port: port}},
		"nfs":      {NFS: &NFSConnection{Host: host, Port: port}},
	} {
		if got := (Proxy{Action: action}).Destinations(); !slices.Equal(got, want) {
			t.Errorf("%s: %v, want %v", name, got, want)
		}
	}
	imap := Proxy{Action: ProxyAction{Connection: &DatabaseConnection{Host: host, Port: port}, SMTP: &SMTPSubmission{Connection: DatabaseConnection{Host: "{{config.smtp_host}}", Port: 465}}}}
	if got := imap.Destinations(); len(got) != 2 || got[1] != (Destination{"{{config.smtp_host}}", 465}) {
		t.Errorf("IMAP with SMTP submission: %v", got)
	}
	web := Proxy{Match: ProxyMatch{Protocol: "http", Host: []string{host}}}
	if got := web.Destinations(); !slices.Equal(got, []Destination{{Host: host}}) {
		t.Errorf("HTTP match host: %v", got)
	}
}
