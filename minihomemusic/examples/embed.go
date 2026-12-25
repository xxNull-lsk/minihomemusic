// Package examples embeds bundled example scripts and plugins.
package examples

import _ "embed"

//go:embed voice-plugins/home-assistant.js
var homeAssistantVoicePlugin []byte

// HomeAssistantVoicePlugin returns a copy of the bundled Home Assistant voice
// plugin script. The script is seeded into the voice plugin manager on first
// startup in a disabled state.
func HomeAssistantVoicePlugin() []byte {
	return append([]byte(nil), homeAssistantVoicePlugin...)
}
