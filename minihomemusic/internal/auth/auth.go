// Package auth implements password hashing, session management and login
// throttling for the MiniHomeMusic web interface.
package auth

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	hashScheme     = "pbkdf2-sha256"
	hashIterations = 210_000
	saltBytes      = 16
	keyBytes       = 32

	MinUsernameLength = 2
	MaxUsernameLength = 32
	MinPasswordLength = 8
	MaxPasswordLength = 128

	// SessionTTL is how long a web login stays valid.
	SessionTTL = 7 * 24 * time.Hour

	defaultMaxFailures = 5
	defaultFailWindow  = 15 * time.Minute
	defaultLockout     = 15 * time.Minute
)

var (
	dummyOnce sync.Once
	dummyHash string
	dummyErr  error
)

// HashPassword derives a PBKDF2-HMAC-SHA256 hash with a random salt.
func HashPassword(password string) (string, error) {
	salt := make([]byte, saltBytes)
	if _, err := rand.Read(salt); err != nil {
		return "", fmt.Errorf("生成密码盐失败: %w", err)
	}
	key, err := pbkdf2.Key(sha256.New, password, salt, hashIterations, keyBytes)
	if err != nil {
		return "", fmt.Errorf("计算密码哈希失败: %w", err)
	}
	return fmt.Sprintf("%s$%d$%s$%s",
		hashScheme,
		hashIterations,
		base64.RawStdEncoding.EncodeToString(salt),
		base64.RawStdEncoding.EncodeToString(key),
	), nil
}

// VerifyPassword checks password against an encoded hash in constant time.
func VerifyPassword(encoded, password string) bool {
	parts := strings.Split(encoded, "$")
	if len(parts) != 4 || parts[0] != hashScheme {
		return false
	}
	iterations, err := strconv.Atoi(parts[1])
	if err != nil || iterations < 1 || iterations > 10_000_000 {
		return false
	}
	salt, err := base64.RawStdEncoding.DecodeString(parts[2])
	if err != nil || len(salt) < 8 || len(salt) > 64 {
		return false
	}
	expected, err := base64.RawStdEncoding.DecodeString(parts[3])
	if err != nil || len(expected) < 16 || len(expected) > 128 {
		return false
	}
	actual, err := pbkdf2.Key(sha256.New, password, salt, iterations, len(expected))
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare(actual, expected) == 1
}

// VerifyDummy runs a password verification against a throwaway hash so unknown
// usernames take roughly the same time as wrong passwords.
func VerifyDummy(password string) {
	dummyOnce.Do(func() {
		dummyHash, dummyErr = HashPassword("minihomemusic-dummy-password")
	})
	if dummyErr == nil && dummyHash != "" {
		_ = VerifyPassword(dummyHash, password)
	}
}

// ValidateUsername checks display/login username rules.
func ValidateUsername(username string) error {
	username = strings.TrimSpace(username)
	length := utf8.RuneCountInString(username)
	if length < MinUsernameLength || length > MaxUsernameLength {
		return fmt.Errorf("用户名长度需为 %d-%d 个字符", MinUsernameLength, MaxUsernameLength)
	}
	for _, r := range username {
		if unicode.IsControl(r) || unicode.IsSpace(r) {
			return errors.New("用户名不能包含空格或控制字符")
		}
		switch r {
		case '/', '\\', '<', '>', '"', '\'', '&', '%':
			return errors.New("用户名包含不允许的字符")
		}
	}
	return nil
}

// ValidatePassword checks password strength rules.
func ValidatePassword(password string) error {
	length := utf8.RuneCountInString(password)
	if length < MinPasswordLength {
		return fmt.Errorf("密码至少需要 %d 个字符", MinPasswordLength)
	}
	if length > MaxPasswordLength {
		return fmt.Errorf("密码过长（最多 %d 个字符）", MaxPasswordLength)
	}
	if strings.TrimSpace(password) == "" {
		return errors.New("密码不能只包含空白字符")
	}
	return nil
}

// Session is a logged-in web session. Token values are never stored here; they
// are hashed before being used as map keys.
type Session struct {
	ID        string
	Username  string
	CSRF      string
	CreatedAt time.Time
	LastSeen  time.Time
	ExpiresAt time.Time
	IP        string
	UserAgent string
}

// SessionInfo is the redacted session view exposed through the API.
type SessionInfo struct {
	ID         string    `json:"id"`
	Current    bool      `json:"current"`
	CreatedAt  time.Time `json:"created_at"`
	LastSeenAt time.Time `json:"last_seen_at"`
	ExpiresAt  time.Time `json:"expires_at"`
	IP         string    `json:"ip"`
	UserAgent  string    `json:"user_agent"`
}

// Manager stores web sessions in memory.
type Manager struct {
	mu       sync.Mutex
	sessions map[string]*Session
	now      func() time.Time
	ttl      time.Duration
}

// NewManager creates a session manager with the default session lifetime.
func NewManager() *Manager {
	return &Manager{
		sessions: make(map[string]*Session),
		now:      time.Now,
		ttl:      SessionTTL,
	}
}

func randomToken(byteLen int) (string, error) {
	buf := make([]byte, byteLen)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

func tokenKey(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func (m *Manager) pruneLocked(now time.Time) {
	for key, sess := range m.sessions {
		if !sess.ExpiresAt.After(now) {
			delete(m.sessions, key)
		}
	}
}

// Create starts a new session and returns the cookie token plus session view.
func (m *Manager) Create(username, ip, userAgent string) (string, Session, error) {
	token, err := randomToken(32)
	if err != nil {
		return "", Session{}, err
	}
	csrf, err := randomToken(32)
	if err != nil {
		return "", Session{}, err
	}
	idBytes := make([]byte, 8)
	if _, err := rand.Read(idBytes); err != nil {
		return "", Session{}, err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	now := m.now()
	m.pruneLocked(now)
	sess := &Session{
		ID:        hex.EncodeToString(idBytes),
		Username:  username,
		CSRF:      csrf,
		CreatedAt: now,
		LastSeen:  now,
		ExpiresAt: now.Add(m.ttl),
		IP:        ip,
		UserAgent: userAgent,
	}
	m.sessions[tokenKey(token)] = sess
	return token, *sess, nil
}

// Get returns the session for token if it exists and has not expired.
func (m *Manager) Get(token string) (Session, bool) {
	if strings.TrimSpace(token) == "" {
		return Session{}, false
	}
	key := tokenKey(token)
	m.mu.Lock()
	defer m.mu.Unlock()
	sess, ok := m.sessions[key]
	if !ok {
		return Session{}, false
	}
	now := m.now()
	if !sess.ExpiresAt.After(now) {
		delete(m.sessions, key)
		return Session{}, false
	}
	if now.Sub(sess.LastSeen) > 30*time.Second {
		sess.LastSeen = now
	}
	return *sess, true
}

// Revoke removes the session belonging to token.
func (m *Manager) Revoke(token string) {
	if strings.TrimSpace(token) == "" {
		return
	}
	m.mu.Lock()
	delete(m.sessions, tokenKey(token))
	m.mu.Unlock()
}

// RevokeOthers removes every session except the one belonging to keepToken.
func (m *Manager) RevokeOthers(keepToken string) {
	keep := tokenKey(keepToken)
	m.mu.Lock()
	for key := range m.sessions {
		if key != keep {
			delete(m.sessions, key)
		}
	}
	m.mu.Unlock()
}

// RevokeAll removes every session.
func (m *Manager) RevokeAll() {
	m.mu.Lock()
	m.sessions = make(map[string]*Session)
	m.mu.Unlock()
}

// RevokeByID removes the session with the given public id. It reports whether
// the session existed and whether it was the current session.
func (m *Manager) RevokeByID(currentToken, id string) (found bool, current bool) {
	id = strings.TrimSpace(id)
	if id == "" {
		return false, false
	}
	currentKey := tokenKey(currentToken)
	now := m.now()
	m.mu.Lock()
	defer m.mu.Unlock()
	for key, sess := range m.sessions {
		if !sess.ExpiresAt.After(now) {
			delete(m.sessions, key)
			continue
		}
		if sess.ID == id {
			delete(m.sessions, key)
			return true, key == currentKey
		}
	}
	return false, false
}

// Rotate issues a fresh cookie token and CSRF token for the existing session,
// preserving its public id and creation time.
func (m *Manager) Rotate(token string) (string, Session, bool) {
	if strings.TrimSpace(token) == "" {
		return "", Session{}, false
	}
	oldKey := tokenKey(token)
	newToken, err := randomToken(32)
	if err != nil {
		return "", Session{}, false
	}
	newCSRF, err := randomToken(32)
	if err != nil {
		return "", Session{}, false
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	sess, ok := m.sessions[oldKey]
	now := m.now()
	if !ok || !sess.ExpiresAt.After(now) {
		delete(m.sessions, oldKey)
		return "", Session{}, false
	}
	delete(m.sessions, oldKey)
	sess.CSRF = newCSRF
	sess.LastSeen = now
	sess.ExpiresAt = now.Add(m.ttl)
	m.sessions[tokenKey(newToken)] = sess
	return newToken, *sess, true
}

// UpdateUsername reflects a username change on all active sessions.
func (m *Manager) UpdateUsername(username string) {
	m.mu.Lock()
	for _, sess := range m.sessions {
		sess.Username = username
	}
	m.mu.Unlock()
}

// List returns redacted metadata for active sessions, current first.
func (m *Manager) List(currentToken string) []SessionInfo {
	currentKey := tokenKey(currentToken)
	now := m.now()
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]SessionInfo, 0, len(m.sessions))
	for key, sess := range m.sessions {
		if !sess.ExpiresAt.After(now) {
			delete(m.sessions, key)
			continue
		}
		out = append(out, SessionInfo{
			ID:         sess.ID,
			Current:    key == currentKey,
			CreatedAt:  sess.CreatedAt,
			LastSeenAt: sess.LastSeen,
			ExpiresAt:  sess.ExpiresAt,
			IP:         sess.IP,
			UserAgent:  sess.UserAgent,
		})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Current != out[j].Current {
			return out[i].Current
		}
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})
	return out
}

// Limiter throttles repeated login failures for a key (usually a client IP).
type Limiter struct {
	mu          sync.Mutex
	entries     map[string]*attemptRecord
	maxFailures int
	failWindow  time.Duration
	lockout     time.Duration
	now         func() time.Time
}

type attemptRecord struct {
	failures    int
	first       time.Time
	lockedUntil time.Time
}

// NewLimiter creates a login failure limiter.
func NewLimiter() *Limiter {
	return &Limiter{
		entries:     make(map[string]*attemptRecord),
		maxFailures: defaultMaxFailures,
		failWindow:  defaultFailWindow,
		lockout:     defaultLockout,
		now:         time.Now,
	}
}

func (l *Limiter) pruneLocked(now time.Time) {
	if len(l.entries) < 1024 {
		return
	}
	for key, rec := range l.entries {
		if rec.lockedUntil.Before(now) && now.Sub(rec.first) > l.failWindow {
			delete(l.entries, key)
		}
	}
}

// Allow reports whether key may attempt a login now. When denied it also
// returns how long until the next attempt is allowed.
func (l *Limiter) Allow(key string) (bool, time.Duration) {
	now := l.now()
	l.mu.Lock()
	defer l.mu.Unlock()
	rec, ok := l.entries[key]
	if !ok {
		return true, 0
	}
	if rec.lockedUntil.After(now) {
		return false, rec.lockedUntil.Sub(now)
	}
	if now.Sub(rec.first) > l.failWindow {
		delete(l.entries, key)
		return true, 0
	}
	return true, 0
}

// Fail records one failed attempt and locks the key after enough failures.
func (l *Limiter) Fail(key string) {
	now := l.now()
	l.mu.Lock()
	defer l.mu.Unlock()
	l.pruneLocked(now)
	rec, ok := l.entries[key]
	if !ok || now.Sub(rec.first) > l.failWindow {
		rec = &attemptRecord{first: now}
		l.entries[key] = rec
	}
	rec.failures++
	if rec.failures >= l.maxFailures {
		rec.lockedUntil = now.Add(l.lockout)
	}
}

// Success clears recorded failures after a successful login.
func (l *Limiter) Success(key string) {
	l.mu.Lock()
	delete(l.entries, key)
	l.mu.Unlock()
}
