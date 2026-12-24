package server

import "net/http"

// registerPlayerRoutes is the browser playback boundary: player controls,
// browser audio streams and SSE state. Requests use the browser Session/CSRF
// flow; speaker-signed stream tokens are not accepted on these routes.
func (s *Server) registerPlayerRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/events", s.handleEvents)

	// Browser audio streams (Session cookie; Range supported downstream).
	mux.HandleFunc("GET /api/stream/local", s.handleLocalStream)
	mux.HandleFunc("GET /api/stream/online", s.handleOnlineStream)
	mux.HandleFunc("GET /api/stream/plugin", s.handlePluginStream)

	// Player controls and queue state.
	mux.HandleFunc("GET /api/player", s.handlePlayerGet)
	mux.HandleFunc("POST /api/player/play", s.handlePlayerPlay)
	mux.HandleFunc("POST /api/player/pause", s.handlePlayerPause)
	mux.HandleFunc("POST /api/player/resume", s.handlePlayerResume)
	mux.HandleFunc("POST /api/player/stop", s.handlePlayerStop)
	mux.HandleFunc("POST /api/player/next", s.handlePlayerNext)
	mux.HandleFunc("POST /api/player/prev", s.handlePlayerPrev)
	mux.HandleFunc("POST /api/player/mode", s.handlePlayerMode)
	mux.HandleFunc("POST /api/player/volume", s.handlePlayerVolume)
	mux.HandleFunc("POST /api/player/target", s.handlePlayerTarget)
	mux.HandleFunc("POST /api/player/seek", s.handlePlayerSeek)
	mux.HandleFunc("POST /api/player/sync", s.handlePlayerSync)
	mux.HandleFunc("POST /api/player/queue/remove", s.handleQueueRemove)
	mux.HandleFunc("POST /api/player/queue/clear", s.handleQueueClear)
}

// registerSpeakerRoutes is the independent physical-speaker ingress boundary.
// The speaker only pulls audio via these routes and authenticates with a
// signed, expiring stream token rather than a browser Session or CSRF token.
func (s *Server) registerSpeakerRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /speaker/stream/local", s.handleLocalStream)
	mux.HandleFunc("GET /speaker/stream/online", s.handleOnlineStream)
	mux.HandleFunc("GET /speaker/stream/plugin", s.handlePluginStream)
}
