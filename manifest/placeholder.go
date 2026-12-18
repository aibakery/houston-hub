package manifest

import (
	"fmt"
	"strings"
)

func fieldReferences(field Field) ([]string, error) {
	refs, err := PredicateReferences(field.If)
	if err != nil {
		return nil, err
	}
	for _, option := range field.Options {
		dependencies, err := PredicateReferences(option.If)
		if err != nil {
			return nil, err
		}
		refs = append(refs, dependencies...)
	}
	for _, rule := range field.PlaceholderRules {
		dependencies, err := PredicateReferences(rule.If)
		if err != nil {
			return nil, err
		}
		refs = append(refs, dependencies...)
		if rule.Value != nil {
			dependencies, err = TemplateReferences(*rule.Value)
			if err != nil {
				return nil, err
			}
			refs = append(refs, dependencies...)
		}
	}
	return refs, nil
}

// Placeholder rules share conditional presentation values with connection labels,
// but never perform requests. Hints do not supply or change configuration values.
func (m *Manifest) validatePlaceholderRules(field Field, phase string, used map[string]bool) error {
	for _, rule := range field.PlaceholderRules {
		if rule.Value == nil || rule.Request != nil || rule.Select != "" {
			return fmt.Errorf("placeholder rules require a value and cannot perform requests")
		}
		if err := m.validatePredicate(rule.If, phase, used); err != nil {
			return err
		}
		if err := m.template(*rule.Value, "public", used); err != nil {
			return err
		}
		if phase == "publisher" {
			refs, _ := TemplateReferences(*rule.Value)
			for _, ref := range refs {
				if !strings.HasPrefix(ref, "publisher.") {
					return fmt.Errorf("publisher placeholder rules require publisher references")
				}
			}
		}
	}
	return nil
}
