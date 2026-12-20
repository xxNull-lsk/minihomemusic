package server

import (
	"encoding/json"
	"sync"
)

// Event is a single server-sent event.
type Event struct {
	Name string
	Data []byte
}

// Broker fans out state changes to all connected browsers.
type Broker struct {
	mu      sync.Mutex
	clients map[chan Event]struct{}
}

func NewBroker() *Broker {
	return &Broker{clients: make(map[chan Event]struct{})}
}

func (b *Broker) Subscribe() (<-chan Event, func()) {
	ch := make(chan Event, 32)
	b.mu.Lock()
	b.clients[ch] = struct{}{}
	b.mu.Unlock()
	unsubscribe := func() {
		b.mu.Lock()
		if _, ok := b.clients[ch]; ok {
			delete(b.clients, ch)
			close(ch)
		}
		b.mu.Unlock()
	}
	return ch, unsubscribe
}

// Publish marshals payload and sends it to every subscriber without blocking.
func (b *Broker) Publish(name string, payload any) {
	data, err := json.Marshal(payload)
	if err != nil {
		return
	}
	event := Event{Name: name, Data: data}
	b.mu.Lock()
	for ch := range b.clients {
		select {
		case ch <- event:
		default:
			// Slow client: drop this update. State can be refetched on reconnect.
		}
	}
	b.mu.Unlock()
}
