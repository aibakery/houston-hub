package manifest

import (
	"fmt"
	"strings"
)

// RateLimit declares an optional connection-scoped budget. Connector code
// consumes units explicitly before performing the corresponding operation.
type RateLimit struct {
	Label         string `json:"label"`
	Description   string `json:"description,omitempty"`
	Min           int64  `json:"min"`
	Max           int64  `json:"max"`
	Default       int64  `json:"default"`
	PeriodSeconds int64  `json:"period_seconds"`
}

const MaxRateLimitPeriodSeconds int64 = 365 * 24 * 60 * 60

func (m *Manifest) validateRateLimits() error {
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
		if limit.Min < 0 || limit.Max > MaxInteger || limit.Max < limit.Min || limit.Default < limit.Min || limit.Default > limit.Max {
			return fmt.Errorf("rate_limits.%s: require 0 <= min <= default <= max <= %d", name, MaxInteger)
		}
		if limit.PeriodSeconds < 1 || limit.PeriodSeconds > MaxRateLimitPeriodSeconds {
			return fmt.Errorf("rate_limits.%s: period_seconds must be between 1 and %d", name, MaxRateLimitPeriodSeconds)
		}
	}
	return nil
}
