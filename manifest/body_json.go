package manifest

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"strings"
	"unicode/utf8"
)

type JSONBody struct {
	Set []JSONSet `json:"set"`
}
type JSONSet struct {
	Path   string `json:"path"`
	Value  string `json:"value"`
	Public bool   `json:"public,omitempty"`
}

func jsonBodyPath(path string) ([]string, error) {
	if !strings.HasPrefix(path, "/") {
		return nil, fmt.Errorf("JSON credential path must be an object JSON Pointer")
	}
	parts := strings.Split(path[1:], "/")
	if len(parts) > 64 {
		return nil, fmt.Errorf("JSON credential path too deep")
	}
	for i, p := range parts {
		for j := 0; j < len(p); j++ {
			if p[j] == '~' {
				j++
				if j == len(p) || (p[j] != '0' && p[j] != '1') {
					return nil, fmt.Errorf("invalid JSON credential pointer")
				}
			}
		}
		parts[i] = strings.NewReplacer("~1", "/", "~0", "~").Replace(p)
	}
	return parts, nil
}
func (m *Manifest) validateJSONBody(b *JSONBody, used map[string]bool) error {
	if len(b.Set) == 0 || len(b.Set) > 32 {
		return fmt.Errorf("JSON body requires 1 to 32 sets")
	}
	seen := map[string]bool{}
	for _, s := range b.Set {
		if _, err := jsonBodyPath(s.Path); err != nil {
			return err
		}
		if seen[s.Path] {
			return fmt.Errorf("duplicate JSON credential path")
		}
		seen[s.Path] = true
		mode := "body"
		if s.Public {
			mode = "public"
		}
		if err := m.template(s.Value, mode, used); err != nil {
			return err
		}
	}
	return nil
}

// Read JSON once with a bounded depth and reject duplicate keys before mutation.
// Numbers stay lexical json.Number values, avoiding float rounding in payloads.
func readBodyJSON(d *json.Decoder, depth int) (any, error) {
	if depth > 64 {
		return nil, fmt.Errorf("JSON too deep")
	}
	t, err := d.Token()
	if err != nil {
		return nil, err
	}
	switch t {
	case json.Delim('{'):
		out := map[string]any{}
		for d.More() {
			key, err := d.Token()
			if err != nil {
				return nil, err
			}
			k, ok := key.(string)
			if !ok {
				return nil, fmt.Errorf("invalid JSON key")
			}
			if _, ok := out[k]; ok {
				return nil, fmt.Errorf("duplicate JSON key")
			}
			v, err := readBodyJSON(d, depth+1)
			if err != nil {
				return nil, err
			}
			out[k] = v
		}
		_, err := d.Token()
		return out, err
	case json.Delim('['):
		out := []any{}
		for d.More() {
			v, err := readBodyJSON(d, depth+1)
			if err != nil {
				return nil, err
			}
			out = append(out, v)
		}
		_, err := d.Token()
		return out, err
	default:
		return t, nil
	}
}
func (b *JSONBody) prepare(c Context, body []byte) ([]byte, []string, error) {
	bad := func() ([]byte, []string, error) { return nil, nil, fmt.Errorf("invalid credential JSON body") }
	if len(body) > maxXMLBody || !utf8.Valid(body) {
		return bad()
	}
	d := json.NewDecoder(bytes.NewReader(body))
	d.UseNumber()
	root, err := readBodyJSON(d, 0)
	if err != nil {
		return bad()
	}
	if _, err = d.Token(); err != io.EOF {
		return bad()
	}
	var secrets []string
	for _, s := range b.Set {
		path, err := jsonBodyPath(s.Path)
		if err != nil {
			return bad()
		}
		node := root
		for _, p := range path[:len(path)-1] {
			obj, ok := node.(map[string]any)
			if !ok {
				return bad()
			}
			node = obj[p]
		}
		obj, ok := node.(map[string]any)
		if !ok {
			return bad()
		}
		key := path[len(path)-1]
		if _, ok := obj[key].(string); !ok {
			return bad()
		}
		value, err := RenderString(s.Value, c)
		if err != nil {
			return nil, nil, fmt.Errorf("unresolved JSON credential")
		}
		obj[key] = value
		if !s.Public {
			secrets = append(secrets, value)
		}
	}
	out, err := json.Marshal(root)
	if err != nil || len(out) > maxXMLBody {
		return bad()
	}
	return out, secrets, nil
}
