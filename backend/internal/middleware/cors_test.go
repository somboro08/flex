package middleware

import "testing"

func TestOriginAllowedOnlyMatchesExactConfiguredOrigins(t *testing.T) {
	allowed := NormalizeOrigins([]string{
		" https://flex.example.com ",
		"https://admin.flex.example.com",
		"",
	})

	cases := []struct {
		origin string
		want   bool
	}{
		{"https://flex.example.com", true},
		{"https://admin.flex.example.com", true},
		{"http://localhost:5173", true},
		{"http://127.0.0.1:8080", true},
		{"https://flex.example.com.evil.test", false},
		{"https://evil-localhost.example.com", false},
		{"http://localhost.evil.test", false},
		{"https://attacker.test", false},
		{"", false},
	}

	for _, tc := range cases {
		if got := OriginAllowed(tc.origin, allowed); got != tc.want {
			t.Errorf("OriginAllowed(%q) = %v, want %v", tc.origin, got, tc.want)
		}
	}
}

func TestOriginAllowedNeverTreatsWildcardAsAllowed(t *testing.T) {
	if OriginAllowed("https://anything.test", NormalizeOrigins([]string{"*"})) {
		t.Fatal("'*' must never widen the CORS allow-list")
	}
}
