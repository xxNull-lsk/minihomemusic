package auth

import (
	"strings"
	"testing"
	"time"
)

func TestHashAndVerifyPassword(t *testing.T) {
	encoded, err := HashPassword("correct horse battery")
	if err != nil {
		t.Fatalf("HashPassword: %v", err)
	}
	if !strings.HasPrefix(encoded, hashScheme+"$") {
		t.Fatalf("unexpected hash format: %q", encoded)
	}
	if strings.Contains(encoded, "correct horse battery") {
		t.Fatal("hash contains plaintext password")
	}
	if !VerifyPassword(encoded, "correct horse battery") {
		t.Fatal("valid password rejected")
	}
	if VerifyPassword(encoded, "wrong password") {
		t.Fatal("wrong password accepted")
	}
	if VerifyPassword("not-a-hash", "anything") || VerifyPassword("", "") {
		t.Fatal("malformed hash accepted")
	}
	encoded2, err := HashPassword("correct horse battery")
	if err != nil {
		t.Fatalf("HashPassword second: %v", err)
	}
	if encoded == encoded2 {
		t.Fatal("salted hashes should differ")
	}
}

func TestValidateUsernameAndPassword(t *testing.T) {
	for _, good := range []string{"admin", "主人", "user_1-a.b"} {
		if err := ValidateUsername(good); err != nil {
			t.Errorf("ValidateUsername(%q) = %v", good, err)
		}
	}
	for _, bad := range []string{"", "a", "has space", "bad/slash", "name<tag>", strings.Repeat("a", 33), "tab\tname"} {
		if err := ValidateUsername(bad); err == nil {
			t.Errorf("ValidateUsername(%q) should fail", bad)
		}
	}
	if err := ValidatePassword("12345678"); err != nil {
		t.Errorf("ValidatePassword valid: %v", err)
	}
	for _, bad := range []string{"", "short", "1234567", "        ", strings.Repeat("a", 300)} {
		if err := ValidatePassword(bad); err == nil {
			t.Errorf("ValidatePassword(%q) should fail", bad)
		}
	}
}

func TestSessionManagerLifecycle(t *testing.T) {
	mgr := NewManager()
	base := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	mgr.now = func() time.Time { return base }

	token, sess, err := mgr.Create("alice", "192.168.1.5", "test-agent")
	if err != nil {
		t.Fatalf("Create: %v", err)
	}
	if token == "" || sess.CSRF == "" || sess.ID == "" {
		t.Fatalf("incomplete session: %+v", sess)
	}
	got, ok := mgr.Get(token)
	if !ok || got.Username != "alice" || got.CSRF != sess.CSRF {
		t.Fatalf("Get = %+v, %v", got, ok)
	}
	if _, ok := mgr.Get("not-a-token"); ok {
		t.Fatal("unknown token accepted")
	}

	// Public list never exposes the raw token and marks current session.
	list := mgr.List(token)
	if len(list) != 1 || !list[0].Current || list[0].ID == token || list[0].IP != "192.168.1.5" {
		t.Fatalf("List = %+v", list)
	}

	// Second session: revoke others keeps only current.
	token2, sess2, err := mgr.Create("alice", "10.0.0.8", "other-agent")
	if err != nil {
		t.Fatalf("Create second: %v", err)
	}
	if len(mgr.List(token2)) != 2 {
		t.Fatal("expected two sessions")
	}
	mgr.RevokeOthers(token2)
	if _, ok := mgr.Get(token); ok {
		t.Fatal("old session survived RevokeOthers")
	}
	if _, ok := mgr.Get(token2); !ok {
		t.Fatal("current session removed by RevokeOthers")
	}

	// Rotate invalidates old token and issues a new CSRF token.
	newToken, rotated, ok := mgr.Rotate(token2)
	if !ok || newToken == token2 || rotated.CSRF == sess2.CSRF || rotated.ID != sess2.ID {
		t.Fatalf("Rotate = %q, %+v, %v", newToken, rotated, ok)
	}
	if _, ok := mgr.Get(token2); ok {
		t.Fatal("old token works after Rotate")
	}
	if _, ok := mgr.Get(newToken); !ok {
		t.Fatal("new token rejected after Rotate")
	}

	// Revoke by public id reports current.
	found, current := mgr.RevokeByID(newToken, rotated.ID)
	if !found || !current {
		t.Fatalf("RevokeByID = %v, %v", found, current)
	}
	if _, ok := mgr.Get(newToken); ok {
		t.Fatal("session survived RevokeByID")
	}

	// Expiry.
	token3, _, err := mgr.Create("alice", "10.0.0.9", "")
	if err != nil {
		t.Fatalf("Create third: %v", err)
	}
	mgr.now = func() time.Time { return base.Add(SessionTTL + time.Second) }
	if _, ok := mgr.Get(token3); ok {
		t.Fatal("expired session accepted")
	}
}

func TestSessionManagerRevokeAllAndUpdateUsername(t *testing.T) {
	mgr := NewManager()
	token1, _, _ := mgr.Create("old", "ip1", "")
	token2, _, _ := mgr.Create("old", "ip2", "")
	mgr.UpdateUsername("new")
	s1, _ := mgr.Get(token1)
	s2, _ := mgr.Get(token2)
	if s1.Username != "new" || s2.Username != "new" {
		t.Fatalf("usernames not updated: %q %q", s1.Username, s2.Username)
	}
	mgr.RevokeAll()
	if len(mgr.List(token1)) != 0 {
		t.Fatal("sessions remain after RevokeAll")
	}
}

func TestLimiter(t *testing.T) {
	lim := NewLimiter()
	base := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	lim.now = func() time.Time { return base }
	for i := 0; i < defaultMaxFailures; i++ {
		if allowed, _ := lim.Allow("1.2.3.4"); !allowed {
			t.Fatalf("attempt %d unexpectedly locked", i)
		}
		lim.Fail("1.2.3.4")
	}
	allowed, retry := lim.Allow("1.2.3.4")
	if allowed || retry <= 0 {
		t.Fatalf("Allow after max failures = %v, %v", allowed, retry)
	}
	if allowed, _ := lim.Allow("5.6.7.8"); !allowed {
		t.Fatal("other key locked")
	}
	// Lockout expires after 15 minutes.
	lim.now = func() time.Time { return base.Add(defaultLockout + time.Second) }
	if allowed, _ := lim.Allow("1.2.3.4"); !allowed {
		t.Fatal("key still locked after lockout window")
	}
	// Success clears failure window.
	lim.Fail("9.9.9.9")
	lim.Success("9.9.9.9")
	for i := 0; i < defaultMaxFailures-1; i++ {
		lim.Fail("9.9.9.9")
	}
	if allowed, _ := lim.Allow("9.9.9.9"); !allowed {
		t.Fatal("Success did not clear previous failures")
	}
}
