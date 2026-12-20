package model

// Track is the single normalised media item used by local and online sources.
type Track struct {
	ID           string  `json:"id"`
	Type         string  `json:"type"` // local | online
	Source       string  `json:"source,omitempty"`
	RemoteID     string  `json:"remote_id,omitempty"`
	PluginID     string  `json:"plugin_id,omitempty"`
	Provider     string  `json:"provider,omitempty"`
	Title        string  `json:"title"`
	Artist       string  `json:"artist,omitempty"`
	Album        string  `json:"album,omitempty"`
	Duration     float64 `json:"duration"`
	Cover        string  `json:"cover,omitempty"`
	StreamURL    string  `json:"stream_url"`
	PlaylistID   string  `json:"playlist_id,omitempty"`
	PlaylistName string  `json:"playlist_name,omitempty"`
	Filename     string  `json:"filename,omitempty"`
	// PluginItem keeps the original MusicFree music item (including custom
	// fields such as songmid/copyrightId) needed by getMediaSource later.
	PluginItem map[string]any `json:"plugin_item,omitempty"`

	// Path is the absolute local file path. It is never serialised to clients.
	Path string `json:"-"`
}

// Playlist is a lightweight summary shown in the sidebar.
type Playlist struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Kind  string `json:"kind"` // system | favorites | folder
	Count int    `json:"count"`
}

// Device describes a Xiaomi MiNA speaker.
type Device struct {
	DID      string `json:"did"`
	DeviceID string `json:"device_id"`
	Hardware string `json:"hardware,omitempty"`
	Name     string `json:"name"`
	Online   bool   `json:"online"`
}
