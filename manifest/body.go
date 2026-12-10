package manifest

import (
	"bytes"
	"crypto/md5" // Required by legacy carrier authentication, not for Houston cryptography.
	"encoding/hex"
	"encoding/xml"
	"fmt"
	"io"
	"regexp"
	"slices"
	"strings"
	"unicode/utf8"
)

// BodyAction is a private transport recipe. Connector code supplies only public data.
type BodyAction struct {
	XML  *XMLBody  `json:"xml,omitempty"`
	JSON *JSONBody `json:"json,omitempty"`
}
type XMLBody struct {
	Set        []XMLSet       `json:"set,omitempty"`
	Signatures []XMLSignature `json:"signatures,omitempty"`
}
type XMLName struct {
	Namespace string `json:"namespace"`
	Name      string `json:"name"`
}
type XMLPath []XMLName
type XMLSet struct {
	Path   XMLPath `json:"path"`
	Value  string  `json:"value"`
	Public bool    `json:"public,omitempty"`
}
type XMLSignature struct {
	Path      XMLPath   `json:"path"`
	Algorithm string    `json:"algorithm"`
	Fields    []XMLPath `json:"fields"`
	Secret    string    `json:"secret"`
}

const maxXMLBody = 8 << 20

var xmlLocalName = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_.-]*$`)

func xmlPathKey(path XMLPath) string {
	var b strings.Builder
	for _, n := range path {
		fmt.Fprintf(&b, "%d:%s%d:%s", len(n.Namespace), n.Namespace, len(n.Name), n.Name)
	}
	return b.String()
}
func validXMLPath(path XMLPath) bool {
	if len(path) == 0 || len(path) > 64 {
		return false
	}
	for _, n := range path {
		if !xmlLocalName.MatchString(n.Name) || strings.Contains(n.Namespace, "{{") {
			return false
		}
	}
	return true
}
func (a *BodyAction) templates() []string {
	if a == nil {
		return nil
	}
	var out []string
	if a.JSON != nil {
		for _, v := range a.JSON.Set {
			out = append(out, v.Value)
		}
	}
	if a.XML == nil {
		return out
	}
	for _, v := range a.XML.Set {
		out = append(out, v.Value)
	}
	for _, v := range a.XML.Signatures {
		out = append(out, v.Secret)
	}
	return out
}
func (m *Manifest) validateBody(a *BodyAction, used map[string]bool) error {
	if a == nil {
		return nil
	}
	x := a.XML
	if (x == nil) == (a.JSON == nil) {
		return fmt.Errorf("body requires exactly one of xml or json")
	}
	if a.JSON != nil {
		return m.validateJSONBody(a.JSON, used)
	}
	if len(x.Set)+len(x.Signatures) == 0 || len(x.Set) > 32 || len(x.Signatures) > 1 || x.Set != nil && len(x.Set) == 0 || x.Signatures != nil && len(x.Signatures) == 0 {
		return fmt.Errorf("XML body requires at most 32 sets and one signature")
	}
	targets := map[string]bool{}
	paths := make([]XMLPath, 0, len(x.Set)+len(x.Signatures))
	for _, s := range x.Set {
		paths = append(paths, s.Path)
	}
	for _, s := range x.Signatures {
		paths = append(paths, s.Path)
	}
	for _, p := range paths {
		k := xmlPathKey(p)
		if !validXMLPath(p) || targets[k] {
			return fmt.Errorf("invalid or duplicate XML target path")
		}
		targets[k] = true
	}
	for _, s := range x.Set {
		mode := "body"
		if s.Public {
			mode = "public"
		}
		if err := m.template(s.Value, mode, used); err != nil {
			return err
		}
	}
	for _, s := range x.Signatures {
		if s.Algorithm != "md5_upper" || len(s.Fields) == 0 || len(s.Fields) > 128 {
			return fmt.Errorf("invalid XML signature algorithm or fields")
		}
		if s.Secret == "" {
			return fmt.Errorf("XML signature requires secret")
		}
		if err := m.template(s.Secret, "password", used); err != nil {
			return err
		}
		seen := map[string]bool{}
		for _, p := range s.Fields {
			k := xmlPathKey(p)
			if !validXMLPath(p) || seen[k] || k == xmlPathKey(s.Path) {
				return fmt.Errorf("invalid or duplicate XML signature source")
			}
			seen[k] = true
		}
	}
	return nil
}

type xmlLeaf struct {
	start, content, end int
	name                string
	text                strings.Builder
	children            bool
	childCount          int
}

// xmlLeaves validates namespaces itself: encoding/xml accepts undeclared prefixes.
// Offsets preserve original namespace prefixes and unrelated XML bytes.
func xmlLeaves(body []byte, wanted []XMLPath) (map[string][]*xmlLeaf, error) {
	bad := func() (map[string][]*xmlLeaf, error) { return nil, fmt.Errorf("invalid credential XML body") }
	if len(body) == 0 || len(body) > maxXMLBody {
		return bad()
	}
	d := xml.NewDecoder(bytes.NewReader(body))
	type pathNode struct {
		children map[XMLName]*pathNode
		key      string
	}
	root := &pathNode{children: map[XMLName]*pathNode{}}
	// Only configured paths are retained. Storing every full document path can
	// multiply a large namespace URI by every descendant and exhaust memory.
	for _, ns := range []string{"http://schemas.xmlsoap.org/soap/envelope/", "http://www.w3.org/2003/05/soap-envelope"} {
		wanted = append(wanted, XMLPath{{Namespace: ns, Name: "Envelope"}}, XMLPath{{Namespace: ns, Name: "Envelope"}, {Namespace: ns, Name: "Body"}})
	}
	for _, path := range wanted {
		node := root
		for _, name := range path {
			if node.children[name] == nil {
				node.children[name] = &pathNode{children: map[XMLName]*pathNode{}}
			}
			node = node.children[name]
		}
		node.key = xmlPathKey(path)
	}
	type frame struct {
		name       xml.Name
		leaf       *xmlLeaf
		namespaces map[string]string
		path       *pathNode
	}
	var stack []frame
	leaves := map[string][]*xmlLeaf{}
	roots, tokens := 0, 0
	for {
		start := int(d.InputOffset())
		t, err := d.RawToken()
		end := int(d.InputOffset())
		if err == io.EOF {
			break
		}
		if err != nil {
			return bad()
		}
		tokens++
		if tokens > 100000 {
			return bad()
		}
		switch t := t.(type) {
		case xml.StartElement:
			if len(stack) >= 64 {
				return bad()
			}
			ns := map[string]string{"xml": "http://www.w3.org/XML/1998/namespace"}
			if len(stack) > 0 {
				for k, v := range stack[len(stack)-1].namespaces {
					ns[k] = v
				}
				stack[len(stack)-1].leaf.children = true
				stack[len(stack)-1].leaf.childCount++
			} else {
				roots++
				if roots > 1 {
					return bad()
				}
			}
			seen := map[xml.Name]bool{}
			for _, a := range t.Attr {
				if seen[a.Name] {
					return bad()
				}
				seen[a.Name] = true
				if a.Name.Space == "xmlns" || a.Name.Space == "" && a.Name.Local == "xmlns" {
					prefix := a.Name.Local
					if a.Name.Space == "" {
						prefix = ""
					}
					if prefix == "xmlns" || prefix == "xml" && a.Value != "http://www.w3.org/XML/1998/namespace" || prefix != "xml" && a.Value == "http://www.w3.org/XML/1998/namespace" || a.Value == "http://www.w3.org/2000/xmlns/" || prefix != "" && a.Value == "" {
						return bad()
					}
					ns[prefix] = a.Value
				}
			}
			resolve := func(n xml.Name, attr bool) (xml.Name, bool) {
				if strings.Contains(n.Local, ":") || strings.Contains(n.Space, ":") {
					return n, false
				}
				if n.Space == "" && attr {
					return n, true
				}
				uri, ok := ns[n.Space]
				if n.Space != "" && !ok {
					return n, false
				}
				return xml.Name{Space: uri, Local: n.Local}, n.Space != "xmlns"
			}
			n, ok := resolve(t.Name, false)
			if !ok || len(ns) > 64 {
				return bad()
			}
			seen = map[xml.Name]bool{}
			for _, a := range t.Attr {
				if a.Name.Space == "xmlns" || a.Name.Space == "" && a.Name.Local == "xmlns" {
					continue
				}
				an, ok := resolve(a.Name, true)
				if !ok || seen[an] {
					return bad()
				}
				seen[an] = true
			}
			name := t.Name.Local
			if t.Name.Space != "" {
				name = t.Name.Space + ":" + name
			}
			leaf := &xmlLeaf{start: start, content: end, name: name}
			parent := root
			if len(stack) > 0 {
				parent = stack[len(stack)-1].path
			}
			var path *pathNode
			if parent != nil {
				path = parent.children[XMLName{Namespace: n.Space, Name: n.Local}]
			}
			if path != nil && path.key != "" && len(leaves[path.key]) < 2 {
				leaves[path.key] = append(leaves[path.key], leaf)
			}
			stack = append(stack, frame{name: t.Name, leaf: leaf, namespaces: ns, path: path})
		case xml.EndElement:
			if len(stack) == 0 || stack[len(stack)-1].name != t.Name {
				return bad()
			}
			leaf := stack[len(stack)-1].leaf
			leaf.end = end
			stack = stack[:len(stack)-1]
		case xml.CharData:
			if len(stack) == 0 {
				if strings.TrimSpace(string(t)) != "" {
					return bad()
				}
			} else {
				stack[len(stack)-1].leaf.text.Write(t)
			}
		case xml.Comment:
		case xml.ProcInst:
			if t.Target != "xml" || start != 0 {
				return bad()
			}
		default:
			return bad()
		}
	}
	if roots != 1 || len(stack) != 0 {
		return bad()
	}
	for _, ns := range []string{"http://schemas.xmlsoap.org/soap/envelope/", "http://www.w3.org/2003/05/soap-envelope"} {
		root := XMLPath{{Namespace: ns, Name: "Envelope"}}
		if len(leaves[xmlPathKey(root)]) != 0 {
			bodies := leaves[xmlPathKey(append(root, XMLName{Namespace: ns, Name: "Body"}))]
			if len(bodies) != 1 || bodies[0].childCount != 1 || strings.TrimSpace(bodies[0].text.String()) != "" {
				return bad()
			}
		}
	}
	return leaves, nil
}

// PrepareBody is called only inside the credential-bearing proxy. The returned
// values must be included in response redaction; no resolved recipe is public.
func (r HTTPRecipe) PrepareBody(c Context, body []byte) ([]byte, []string, error) {
	if r.Body == nil {
		return body, nil, nil
	}
	if r.Body.JSON != nil {
		return r.Body.JSON.prepare(c, body)
	}
	var wanted []XMLPath
	for _, s := range r.Body.XML.Set {
		wanted = append(wanted, s.Path)
	}
	for _, s := range r.Body.XML.Signatures {
		wanted = append(wanted, s.Path)
		wanted = append(wanted, s.Fields...)
	}
	leaves, err := xmlLeaves(body, wanted)
	if err != nil {
		return nil, nil, err
	}
	get := func(p XMLPath) (*xmlLeaf, error) {
		v := leaves[xmlPathKey(p)]
		if len(v) != 1 || v[0].children {
			return nil, fmt.Errorf("credential XML path must select one text element")
		}
		return v[0], nil
	}
	replacements := map[*xmlLeaf]string{}
	var secrets []string
	for _, s := range r.Body.XML.Set {
		leaf, err := get(s.Path)
		if err != nil {
			return nil, nil, err
		}
		v, err := RenderString(s.Value, c)
		if err != nil {
			return nil, nil, fmt.Errorf("unresolved XML credential")
		}
		if !validXMLText(v) {
			return nil, nil, fmt.Errorf("invalid XML credential text")
		}
		leaf.text.Reset()
		leaf.text.WriteString(v)
		replacements[leaf] = v
		if !s.Public {
			secrets = append(secrets, v)
		}
	}
	for _, s := range r.Body.XML.Signatures {
		leaf, err := get(s.Path)
		if err != nil {
			return nil, nil, err
		}
		h := md5.New()
		for _, p := range s.Fields {
			v, err := get(p)
			if err != nil {
				return nil, nil, err
			}
			_, _ = io.WriteString(h, v.text.String())
		}
		secret, err := RenderString(s.Secret, c)
		if err != nil {
			return nil, nil, fmt.Errorf("unresolved XML signing credential")
		}
		_, _ = io.WriteString(h, secret)
		signature := strings.ToUpper(hex.EncodeToString(h.Sum(nil)))
		replacements[leaf] = signature
		// Providers may normalize hexadecimal case when echoing authentication.
		secrets = append(secrets, secret, signature, strings.ToLower(signature))
	}
	ordered := make([]*xmlLeaf, 0, len(replacements))
	for l := range replacements {
		ordered = append(ordered, l)
	}
	slices.SortFunc(ordered, func(a, b *xmlLeaf) int { return a.start - b.start })
	var out bytes.Buffer
	offset := 0
	for _, l := range ordered {
		out.Write(body[offset:l.start])
		opening := body[l.start:l.content]
		if bytes.HasSuffix(opening, []byte("/>")) {
			out.Write(opening[:len(opening)-2])
			out.WriteByte('>')
		} else {
			out.Write(opening)
		}
		if err := xml.EscapeText(&out, []byte(replacements[l])); err != nil {
			return nil, nil, fmt.Errorf("invalid XML credential")
		}
		out.WriteString("</" + l.name + ">")
		offset = l.end
	}
	out.Write(body[offset:])
	if out.Len() > maxXMLBody {
		return nil, nil, fmt.Errorf("credential XML body exceeds limit")
	}
	return out.Bytes(), secrets, nil
}

func validXMLText(s string) bool {
	if !utf8.ValidString(s) {
		return false
	}
	for _, r := range s {
		if !(r == 9 || r == 10 || r == 13 || r >= 0x20 && r <= 0xD7FF || r >= 0xE000 && r <= 0xFFFD || r >= 0x10000 && r <= 0x10FFFF) {
			return false
		}
	}
	return true
}
