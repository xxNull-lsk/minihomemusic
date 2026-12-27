package voiceplugins

import _ "embed"

//go:embed embedded/home-assistant.js
var homeAssistantVoicePlugin []byte

//go:embed embedded/nexhome.js
var nexhomeVoicePlugin []byte

//go:embed embedded/mijia.js
var mijiaVoicePlugin []byte

// HomeAssistantVoicePlugin returns a copy of the bundled Home Assistant voice
// plugin script. It is seeded into the voice plugin manager on first startup
// in a disabled state.
func HomeAssistantVoicePlugin() []byte {
	return append([]byte(nil), homeAssistantVoicePlugin...)
}

// NexhomeVoicePlugin returns a copy of the bundled NEXHOME voice plugin script.
// It is seeded into the voice plugin manager on first startup in a disabled
// state.
func NexhomeVoicePlugin() []byte {
	return append([]byte(nil), nexhomeVoicePlugin...)
}

// MijiaVoicePlugin returns a copy of the bundled Mi Home (MIoT) voice plugin
// script. It is seeded into the voice plugin manager on first startup in a
// disabled state.
func MijiaVoicePlugin() []byte {
	return append([]byte(nil), mijiaVoicePlugin...)
}
