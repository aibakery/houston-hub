package manifest

import (
	"fmt"
	"strings"
)

// RateLimit declares connection and per-user budgets. Connector code
// consumes both atomically before performing the corresponding operation.
type RateLimit struct {
	Label         string           `json:"label"`
	Description   string           `json:"description,omitempty"`
	If            string           `json:"if,omitempty"`
	Optional      bool             `json:"optional,omitempty"`
	PeriodSeconds int64            `json:"period_seconds"`
	Connection    *RateLimitBounds `json:"connection,omitempty"`
	User          *RateLimitBounds `json:"user,omitempty"`
}

type RateLimitBounds struct {
	Min     int64 `json:"min"`
	Max     int64 `json:"max"`
	Default int64 `json:"default"`
}

const MaxRateLimitPeriodSeconds int64 = 365 * 24 * 60 * 60

func (m *Manifest) validateRateLimits(presentationUsed map[string]bool) error {
	if len(m.RateLimits) > 64 {
		return fmt.Errorf("rate_limits: at most 64 limits are allowed")
	}
	for name, limit := range m.RateLimits {
		if !nameRE.MatchString(name) {
			return fmt.Errorf("rate_limits.%s: invalid name", name)
		}
		if strings.TrimSpace(limit.Label) == "" {
			return fmt.Errorf("rate_limits.%s: label is required", name)
		}
		if limit.Connection == nil && limit.User == nil {
			return fmt.Errorf("rate_limits.%s: connection or user budget required", name)
		}
		for scope, bounds := range map[string]*RateLimitBounds{"connection": limit.Connection, "user": limit.User} {
			if bounds != nil && (bounds.Min < 0 || bounds.Max > MaxInteger || bounds.Max < bounds.Min || bounds.Default < bounds.Min || bounds.Default > bounds.Max) {
				return fmt.Errorf("rate_limits.%s.%s: require 0 <= min <= default <= max <= %d", name, scope, MaxInteger)
			}
		}
		if limit.PeriodSeconds < 1 || limit.PeriodSeconds > MaxRateLimitPeriodSeconds {
			return fmt.Errorf("rate_limits.%s: period_seconds must be between 1 and %d", name, MaxRateLimitPeriodSeconds)
		}
		if err := m.validatePredicate(limit.If, "rate_limit", presentationUsed); err != nil {
			return fmt.Errorf("rate_limits.%s.if: %w", name, err)
		}
	}
	return nil
}
