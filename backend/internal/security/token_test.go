package security

import "testing"

func TestHashTokenIsDeterministicAndOpaque(t *testing.T) {
	const token = "eyJhbGciOiJIUzI1NiJ9.payload.signature"

	first := HashToken(token)
	second := HashToken(token)

	if first != second {
		t.Fatalf("HashToken is not deterministic: %q != %q", first, second)
	}
	if len(first) != 64 {
		t.Fatalf("expected a 64-character SHA-256 hex digest, got %d", len(first))
	}
	if first == token {
		t.Fatal("hash must not equal the raw token")
	}
	if HashToken("another-token") == first {
		t.Fatal("different tokens must produce different hashes")
	}
}
