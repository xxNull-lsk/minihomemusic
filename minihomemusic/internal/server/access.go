package server

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"minihomemusic/internal/auth"
	"minihomemusic/internal/config"
	"minihomemusic/internal/player"
)

const (
	sessionCookieName   = "mhm_session"
	csrfHeaderName      = "X-CSRF-Token"
	streamTokenTTL      = 24 * time.Hour
	webStreamPrefix     = "/api/stream/"
	speakerStreamPrefix = "/speaker/stream/"
)

type authContextKey struct{}

type authContext struct {
	session auth.Session
	token   string
}

func authFromRequest(r *http.Request) (authContext, bool) {
	ctx, ok := r.Context().Value(authContextKey{}).(authContext)
	return ctx, ok
}

func isLANIP(ip net.IP) bool {
	if ip == nil {
		return false
	}
	if v4 := ip.To4(); v4 != nil {
		ip = v4
	}
	return ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast()
}

func parseIP(raw string) net.IP {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil
	}
	if host, _, err := net.SplitHostPort(raw); err == nil {
		raw = host
	}
	raw = strings.Trim(raw, "[]")
	if idx := strings.IndexByte(raw, '%'); idx >= 0 {
		raw = raw[:idx]
	}
	return net.ParseIP(strings.TrimSpace(raw))
}

func trustedProxyNets(cfg config.Config) []*net.IPNet {
	_, loopback4, _ := net.ParseCIDR("127.0.0.0/8")
	_, loopback6, _ := net.ParseCIDR("::1/128")
	nets := []*net.IPNet{loopback4, loopback6}
	for _, entry := range cfg.TrustedProxies {
		entry = strings.TrimSpace(entry)
		if entry == "" {
			continue
		}
		if strings.Contains(entry, "/") {
			if _, network, err := net.ParseCIDR(entry); err == nil {
				nets = append(nets, network)
			}
			continue
		}
		if ip := net.ParseIP(entry); ip != nil {
			if v4 := ip.To4(); v4 != nil {
				nets = append(nets, &net.IPNet{IP: v4, Mask: net.CIDRMask(32, 32)})
			} else {
				nets = append(nets, &net.IPNet{IP: ip, Mask: net.CIDRMask(128, 128)})
			}
		}
	}
	return nets
}

func ipInNets(ip net.IP, nets []*net.IPNet) bool {
	if ip == nil {
		return false
	}
	for _, network := range nets {
		if network.Contains(ip) {
			return true
		}
	}
	return false
}

// resolveClientIP returns the effective client address. Forwarding headers are
// only honored when the direct peer is a configured trusted proxy (loopback is
// always trusted for local reverse proxies).
func resolveClientIP(r *http.Request, cfg config.Config) net.IP {
	remote := parseIP(r.RemoteAddr)
	if remote == nil {
		return nil
	}
	trusted := trustedProxyNets(cfg)
	if !ipInNets(remote, trusted) {
		return remote
	}
	chain := make([]net.IP, 0, 4)
	if xff := strings.TrimSpace(r.Header.Get("X-Forwarded-For")); xff != "" {
		for _, part := range strings.Split(xff, ",") {
			if ip := parseIP(part); ip != nil {
				chain = append(chain, ip)
			}
		}
	} else if xri := strings.TrimSpace(r.Header.Get("X-Real-IP")); xri != "" {
		if ip := parseIP(xri); ip != nil {
			chain = append(chain, ip)
		}
	}
	chain = append(chain, remote)
	// Walk from the nearest hop backwards; the first non-trusted address is
	// the client. This ignores spoofed entries prepended by the client.
	for i := len(chain) - 1; i >= 0; i-- {
		if !ipInNets(chain[i], trusted) {
			return chain[i]
		}
	}
	return chain[0]
}

func (s *Server) clientIP(r *http.Request) net.IP {
	return resolveClientIP(r, s.cfg.Get())
}

func (s *Server) isLANRequest(r *http.Request) bool {
	return isLANIP(s.clientIP(r))
}

func isHTTPSRequest(r *http.Request, cfg config.Config) bool {
	if r.TLS != nil {
		return true
	}
	remote := parseIP(r.RemoteAddr)
	if remote == nil || !ipInNets(remote, trustedProxyNets(cfg)) {
		return false
	}
	return strings.EqualFold(strings.TrimSpace(r.Header.Get("X-Forwarded-Proto")), "https")
}

// isDeviceAccessPath lists the APIs that talk to Xiaomi devices/speakers and
// must remain restricted to the local network.
func isDeviceAccessPath(path string) bool {
	return path == "/api/devices" || strings.HasPrefix(path, "/api/devices/") ||
		path == "/api/xiaomi" || strings.HasPrefix(path, "/api/xiaomi/") ||
		path == "/api/voice/command"
}

// speakerStatePaths are player mutations whose effect depends on the current
// output target. They are rejected for non-LAN clients while the shared player
// is targeting a Xiaomi speaker.
var speakerStatePaths = map[string]bool{
	"/api/player/pause":        true,
	"/api/player/resume":       true,
	"/api/player/stop":         true,
	"/api/player/next":         true,
	"/api/player/prev":         true,
	"/api/player/mode":         true,
	"/api/player/volume":       true,
	"/api/player/seek":         true,
	"/api/player/sync":         true,
	"/api/player/queue/remove": true,
	"/api/player/queue/clear":  true,
}

func isPublicAPIPath(r *http.Request) bool {
	switch {
	case r.Method == http.MethodGet && r.URL.Path == "/api/health":
		return true
	case r.Method == http.MethodGet && r.URL.Path == "/api/auth/status":
		return true
	case r.Method == http.MethodPost && (r.URL.Path == "/api/auth/login" || r.URL.Path == "/api/auth/setup"):
		return true
	default:
		return false
	}
}

// isPublicRequest reports unauthenticated web API exceptions (health and
// login/setup). Speaker stream tokens are handled by their own ingress boundary
// and are never accepted as a browser Session substitute.
func (s *Server) isPublicRequest(r *http.Request) bool {
	return isPublicAPIPath(r)
}

func newStreamSecret() ([]byte, error) {
	secret := make([]byte, 32)
	if _, err := rand.Read(secret); err != nil {
		return nil, fmt.Errorf("生成流媒体签名密钥失败: %w", err)
	}
	return secret, nil
}

func (s *Server) signStreamCanonical(canonical string, exp int64) string {
	mac := hmac.New(sha256.New, s.streamSecret)
	_, _ = fmt.Fprintf(mac, "%d\n%s", exp, canonical)
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

func isSpeakerStreamPath(path string) bool {
	return strings.HasPrefix(path, speakerStreamPrefix)
}

// decorateSpeakerStreamURL moves a local stream URL onto the dedicated
// speaker ingress route and appends an expiring HMAC token. Browser playback
// keeps using the web route with session cookies.
func (s *Server) decorateSpeakerStreamURL(raw string) string {
	parsed, err := url.Parse(raw)
	if err != nil {
		return raw
	}
	switch {
	case strings.HasPrefix(parsed.Path, webStreamPrefix):
		parsed.Path = speakerStreamPrefix + strings.TrimPrefix(parsed.Path, webStreamPrefix)
	case strings.HasPrefix(parsed.Path, speakerStreamPrefix):
	default:
		return raw
	}
	values := parsed.Query()
	values.Del("st")
	canonical := parsed.Path + "?" + values.Encode()
	exp := time.Now().Add(streamTokenTTL).Unix()
	values.Set("st", strconv.FormatInt(exp, 10)+"."+s.signStreamCanonical(canonical, exp))
	parsed.RawQuery = values.Encode()
	return parsed.String()
}

func (s *Server) validStreamToken(r *http.Request) bool {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		return false
	}
	if !strings.HasPrefix(r.URL.Path, speakerStreamPrefix) {
		return false
	}
	st := r.URL.Query().Get("st")
	if st == "" {
		return false
	}
	parts := strings.SplitN(st, ".", 2)
	if len(parts) != 2 {
		return false
	}
	exp, err := strconv.ParseInt(parts[0], 10, 64)
	if err != nil || time.Now().Unix() > exp {
		return false
	}
	values := r.URL.Query()
	values.Del("st")
	canonical := r.URL.Path + "?" + values.Encode()
	expected := s.signStreamCanonical(canonical, exp)
	return subtle.ConstantTimeCompare([]byte(parts[1]), []byte(expected)) == 1
}

func isUnsafeMethod(method string) bool {
	switch method {
	case http.MethodGet, http.MethodHead, http.MethodOptions:
		return false
	default:
		return true
	}
}

func validCSRF(r *http.Request, sess auth.Session) bool {
	got := strings.TrimSpace(r.Header.Get(csrfHeaderName))
	if got == "" || sess.CSRF == "" {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(got), []byte(sess.CSRF)) == 1
}

// allowDeviceAccess reports whether the authenticated request may touch Xiaomi
// device endpoints or switch/pause speaker playback.
func (s *Server) allowDeviceAccess(r *http.Request) bool {
	if s.isLANRequest(r) {
		return true
	}
	if isDeviceAccessPath(r.URL.Path) {
		return false
	}
	if speakerStatePaths[r.URL.Path] && s.player.State().Target == player.TargetSpeaker {
		return false
	}
	return true
}

func rejectSpeakerControlForRemote(s *Server, w http.ResponseWriter, r *http.Request) bool {
	if s.isLANRequest(r) {
		return false
	}
	if s.player.State().Target == player.TargetSpeaker {
		writeAuthError(w, http.StatusForbidden, "lan_only", "小爱音箱播放控制仅支持局域网访问")
		return true
	}
	return false
}

func applySecurityHeaders(h http.Header, https bool) {
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy",
		"default-src 'self'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'; "+
			"img-src 'self' data: blob: https: http:; media-src 'self' blob:; "+
			"style-src 'self' 'unsafe-inline'; script-src 'self'; connect-src 'self'; font-src 'self' data:")
	if https {
		h.Set("Strict-Transport-Security", "max-age=31536000")
	}
}
