package library

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"minihomemusic/internal/model"
)

func writeWAVFixture(t *testing.T, path string, sampleRate int, dataBytes int) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	var data []byte
	data = append(data, "RIFF"...)
	data = binary.LittleEndian.AppendUint32(data, uint32(36+dataBytes))
	data = append(data, "WAVE"...)
	data = append(data, "fmt "...)
	data = binary.LittleEndian.AppendUint32(data, 16)
	data = binary.LittleEndian.AppendUint16(data, 1) // PCM
	data = binary.LittleEndian.AppendUint16(data, 1) // mono
	data = binary.LittleEndian.AppendUint32(data, uint32(sampleRate))
	data = binary.LittleEndian.AppendUint32(data, uint32(sampleRate)) // byte rate, 8-bit mono
	data = binary.LittleEndian.AppendUint16(data, 1)                  // block align
	data = binary.LittleEndian.AppendUint16(data, 8)                  // bits per sample
	data = append(data, "data"...)
	data = binary.LittleEndian.AppendUint32(data, uint32(dataBytes))
	data = append(data, make([]byte, dataBytes)...)
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
}

func id3Frame(id, value string) []byte {
	payload := append([]byte{3}, []byte(value)...) // UTF-8 text frame
	frame := make([]byte, 0, 10+len(payload))
	frame = append(frame, id...)
	frame = binary.BigEndian.AppendUint32(frame, uint32(len(payload)))
	frame = append(frame, 0, 0)
	frame = append(frame, payload...)
	return frame
}

func syncsafe(n int) [4]byte {
	return [4]byte{byte((n >> 21) & 0x7f), byte((n >> 14) & 0x7f), byte((n >> 7) & 0x7f), byte(n & 0x7f)}
}

// writeID3MP3Fixture writes an MP3 file with an ID3v2.3 tag followed by a
// single syntactically valid MPEG1 Layer III frame header and padding bytes.
func writeID3MP3Fixture(t *testing.T, path, title, artist, album string, audioBytes int) int {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	var frames []byte
	if title != "" {
		frames = append(frames, id3Frame("TIT2", title)...)
	}
	if artist != "" {
		frames = append(frames, id3Frame("TPE1", artist)...)
	}
	if album != "" {
		frames = append(frames, id3Frame("TALB", album)...)
	}
	tagSize := syncsafe(len(frames))
	header := append([]byte{'I', 'D', '3', 3, 0, 0}, tagSize[:]...)
	audio := make([]byte, audioBytes)
	// MPEG1 Layer III, 128 kbps, 44.1 kHz, joint stereo, no padding.
	audio[0], audio[1], audio[2], audio[3] = 0xff, 0xfb, 0x90, 0x64
	if err := os.WriteFile(path, append(header, append(frames, audio...)...), 0o644); err != nil {
		t.Fatal(err)
	}
	return audioBytes
}

func TestDurationForFile(t *testing.T) {
	dir := t.TempDir()

	t.Run("wav", func(t *testing.T) {
		path := filepath.Join(dir, "tone.wav")
		writeWAVFixture(t, path, 8000, 4000) // 0.5 s
		f, err := os.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		if got := durationForFile(f, ".wav"); math.Abs(got-0.5) > 1e-9 {
			t.Fatalf("wav duration = %v, want 0.5", got)
		}
	})

	t.Run("mp3 with id3", func(t *testing.T) {
		path := filepath.Join(dir, "tone.mp3")
		audioBytes := 4170
		writeID3MP3Fixture(t, path, "Title", "Artist", "Album", audioBytes)
		f, err := os.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		want := float64(audioBytes) * 8 / 128000
		if got := durationForFile(f, ".mp3"); math.Abs(got-want) > 1e-9 {
			t.Fatalf("mp3 duration = %v, want %v", got, want)
		}
	})

	t.Run("mp3 xing header", func(t *testing.T) {
		path := filepath.Join(dir, "vbr.mp3")
		buf := make([]byte, 200)
		buf[0], buf[1], buf[2], buf[3] = 0xff, 0xfb, 0x90, 0x64
		// MPEG1 joint stereo side info is 32 bytes; Xing starts at 4+32.
		xing := 4 + 32
		copy(buf[xing:xing+4], "Xing")
		binary.BigEndian.PutUint32(buf[xing+4:xing+8], 1)
		binary.BigEndian.PutUint32(buf[xing+8:xing+12], 100)
		if err := os.WriteFile(path, buf, 0o644); err != nil {
			t.Fatal(err)
		}
		f, err := os.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		want := 100 * 1152.0 / 44100.0
		if got := durationForFile(f, ".mp3"); math.Abs(got-want) > 1e-9 {
			t.Fatalf("xing duration = %v, want %v", got, want)
		}
	})

	t.Run("flac", func(t *testing.T) {
		path := filepath.Join(dir, "song.flac")
		var data []byte
		data = append(data, "fLaC"...)
		data = append(data, 0x80, 0x00, 0x00, 0x22) // last block, type 0, length 34
		streaminfo := make([]byte, 34)
		sampleRate := uint64(44100)
		totalSamples := uint64(88200)
		packed := (sampleRate << 44) | (uint64(1) << 41) | (uint64(15) << 36) | totalSamples
		binary.BigEndian.PutUint64(streaminfo[10:18], packed)
		data = append(data, streaminfo...)
		if err := os.WriteFile(path, data, 0o644); err != nil {
			t.Fatal(err)
		}
		f, err := os.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		if got := durationForFile(f, ".flac"); math.Abs(got-2.0) > 1e-9 {
			t.Fatalf("flac duration = %v, want 2", got)
		}
	})

	t.Run("mp4", func(t *testing.T) {
		path := filepath.Join(dir, "song.m4a")
		var mvhd []byte
		mvhd = binary.BigEndian.AppendUint32(mvhd, 28) // atom size
		mvhd = append(mvhd, "mvhd"...)
		body := make([]byte, 20)
		body[0] = 0 // version 0
		binary.BigEndian.PutUint32(body[12:16], 1000)
		binary.BigEndian.PutUint32(body[16:20], 2500)
		mvhd = append(mvhd, body...)
		var data []byte
		data = binary.BigEndian.AppendUint32(data, 36)
		data = append(data, "moov"...)
		data = append(data, mvhd...)
		if err := os.WriteFile(path, data, 0o644); err != nil {
			t.Fatal(err)
		}
		f, err := os.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		if got := durationForFile(f, ".m4a"); math.Abs(got-2.5) > 1e-9 {
			t.Fatalf("mp4 duration = %v, want 2.5", got)
		}
	})

	t.Run("ogg", func(t *testing.T) {
		path := filepath.Join(dir, "song.ogg")
		data := make([]byte, 200)
		copy(data[0:4], "OggS")
		data[4] = 0
		data[5] = 0x02
		data[26] = 1 // one segment
		// Build explicit offsets: page header 27 bytes + 1 segment byte = 28.
		payloadStart := 28
		copy(data[payloadStart:], []byte{1, 'v', 'o', 'r', 'b', 'i', 's'})
		binary.LittleEndian.PutUint32(data[payloadStart+12:payloadStart+16], 44100)
		// Final page with granule position 44100 gives 1 second.
		tail := len(data) - 14
		copy(data[tail:], "OggS")
		data[tail+4] = 0
		data[tail+5] = 0
		binary.LittleEndian.PutUint64(data[tail+6:tail+14], 44100)
		if err := os.WriteFile(path, data, 0o644); err != nil {
			t.Fatal(err)
		}
		f, err := os.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		if got := durationForFile(f, ".ogg"); math.Abs(got-1.0) > 1e-9 {
			t.Fatalf("ogg duration = %v, want 1", got)
		}
	})

	t.Run("adts", func(t *testing.T) {
		path := filepath.Join(dir, "song.aac")
		frameLen := 10
		var data []byte
		for i := 0; i < 2; i++ {
			header := make([]byte, 7)
			header[0] = 0xff
			header[1] = 0xf1
			header[2] = (1 << 6) | (4 << 2) // AAC-LC, 44100 Hz
			header[3] = byte((frameLen >> 11) & 0x03)
			header[4] = byte((frameLen >> 3) & 0xff)
			header[5] = byte((frameLen & 0x07) << 5)
			header[6] = 0x1f
			data = append(data, header...)
			data = append(data, make([]byte, frameLen-7)...)
		}
		if err := os.WriteFile(path, data, 0o644); err != nil {
			t.Fatal(err)
		}
		f, err := os.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		want := 2 * 1024.0 / 44100.0
		if got := durationForFile(f, ".aac"); math.Abs(got-want) > 1e-9 {
			t.Fatalf("adts duration = %v, want %v", got, want)
		}
	})

	t.Run("invalid returns zero", func(t *testing.T) {
		path := filepath.Join(dir, "garbage.bin")
		if err := os.WriteFile(path, []byte("not audio at all"), 0o644); err != nil {
			t.Fatal(err)
		}
		for _, ext := range []string{".wav", ".mp3", ".flac", ".m4a", ".ogg", ".aac", ".unknown"} {
			f, err := os.Open(path)
			if err != nil {
				t.Fatal(err)
			}
			if got := durationForFile(f, ext); got != 0 {
				t.Errorf("durationForFile(garbage, %s) = %v, want 0", ext, got)
			}
			f.Close()
		}
	})
}

func TestScanMetadataPlaylistsAndSearch(t *testing.T) {
	root := t.TempDir()
	musicDir := filepath.Join(root, "music")
	favPath := filepath.Join(root, "favorites.json")

	mp3Path := filepath.Join(musicDir, "01. Filename Artist - Filename Song.mp3")
	writeID3MP3Fixture(t, mp3Path, "Embedded Title", "Embedded Artist", "Embedded Album", 4170)

	wavPath := filepath.Join(musicDir, "Artist Two - Song Two.wav")
	writeWAVFixture(t, wavPath, 8000, 4000)

	loosePath := filepath.Join(musicDir, "05-Loose Track.wav")
	writeWAVFixture(t, loosePath, 8000, 8000)

	folderPath := filepath.Join(musicDir, "Album A", "03. Folder Artist - Folder Song.wav")
	writeWAVFixture(t, folderPath, 8000, 2000)

	// Files/directories that must be ignored.
	writeWAVFixture(t, filepath.Join(musicDir, "tmp", "skip.wav"), 8000, 800)
	writeWAVFixture(t, filepath.Join(musicDir, "cache", "skip.wav"), 8000, 800)
	writeWAVFixture(t, filepath.Join(musicDir, ".hidden", "skip.wav"), 8000, 800)
	writeWAVFixture(t, filepath.Join(musicDir, ".dotfile.wav"), 8000, 800)
	if err := os.WriteFile(filepath.Join(musicDir, "notes.txt"), []byte("ignore"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(wavPath, filepath.Join(musicDir, "link.wav")); err != nil {
		t.Logf("symlink fixture skipped: %v", err)
	}

	// Separate modification times so "recent" ordering is deterministic.
	old := time.Now().Add(-48 * time.Hour)
	mid := time.Now().Add(-24 * time.Hour)
	newer := time.Now()
	for _, p := range []string{wavPath, loosePath, folderPath, mp3Path} {
		if err := os.Chtimes(p, old, old); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Chtimes(mp3Path, newer, newer); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(folderPath, mid, mid); err != nil {
		t.Fatal(err)
	}

	lib := New(musicDir, favPath, []string{"tmp", "cache"})
	if lib.MusicDir() != musicDir {
		t.Fatalf("MusicDir = %q, want %q", lib.MusicDir(), musicDir)
	}
	changes := 0
	lib.SetOnChange(func() { changes++ })

	if err := lib.Scan(context.Background()); err != nil {
		t.Fatalf("Scan: %v", err)
	}
	if changes == 0 {
		t.Fatal("onChange was not notified by Scan")
	}
	status := lib.Status()
	if status.Scanning || status.Tracks != 4 || status.Error != "" || status.LastScan.IsZero() {
		t.Fatalf("unexpected status: %+v", status)
	}

	tracks, total := lib.Tracks("all", "")
	if total != 4 || len(tracks) != 4 {
		t.Fatalf("Tracks(all) = %d/%d, want 4", len(tracks), total)
	}
	byFilename := make(map[string]model.Track, len(tracks))
	for _, tr := range tracks {
		byFilename[tr.Filename] = tr
		if tr.Type != "local" {
			t.Fatalf("track type = %q", tr.Type)
		}
		if !filepath.IsAbs(tr.Path) {
			t.Fatalf("track path not absolute: %q", tr.Path)
		}
		if tr.ID != "local:"+shortHash(filepath.ToSlash(mustRel(t, musicDir, tr.Path))) {
			t.Fatalf("unexpected track ID %q for %q", tr.ID, tr.Path)
		}
		if tr.StreamURL != "/api/stream/local?id="+tr.ID && !strings.Contains(tr.StreamURL, "local%3A") {
			t.Fatalf("unexpected StreamURL %q", tr.StreamURL)
		}
		if !strings.HasPrefix(tr.Cover, "/api/library/cover?id=") {
			t.Fatalf("unexpected Cover %q", tr.Cover)
		}
	}

	mp3 := byFilename[filepath.Base(mp3Path)]
	if mp3.Title != "Embedded Title" || mp3.Artist != "Embedded Artist" || mp3.Album != "Embedded Album" {
		t.Fatalf("ID3 metadata not applied: %+v", mp3)
	}
	if math.Abs(mp3.Duration-4170*8.0/128000.0) > 1e-6 {
		t.Fatalf("mp3 duration = %v", mp3.Duration)
	}
	if mp3.PlaylistID != "uncategorized" || mp3.PlaylistName != "未分类" {
		t.Fatalf("mp3 playlist = %q/%q", mp3.PlaylistID, mp3.PlaylistName)
	}

	wav := byFilename[filepath.Base(wavPath)]
	if wav.Title != "Song Two" || wav.Artist != "Artist Two" || wav.Album != "" {
		t.Fatalf("filename metadata parsing failed: %+v", wav)
	}
	if math.Abs(wav.Duration-0.5) > 1e-9 {
		t.Fatalf("wav duration = %v, want 0.5", wav.Duration)
	}

	loose := byFilename[filepath.Base(loosePath)]
	if loose.Title != "Loose Track" || loose.Artist != "" {
		t.Fatalf("track-number stripping failed: %+v", loose)
	}
	if math.Abs(loose.Duration-1.0) > 1e-9 {
		t.Fatalf("loose wav duration = %v", loose.Duration)
	}

	folderTrack := byFilename[filepath.Base(folderPath)]
	if folderTrack.PlaylistID != "folder:"+shortHash("Album A") || folderTrack.PlaylistName != "Album A" {
		t.Fatalf("folder playlist = %q/%q", folderTrack.PlaylistID, folderTrack.PlaylistName)
	}
	if folderTrack.Title != "Folder Song" || folderTrack.Artist != "Folder Artist" {
		t.Fatalf("folder track metadata = %+v", folderTrack)
	}
	if math.Abs(folderTrack.Duration-0.25) > 1e-9 {
		t.Fatalf("folder wav duration = %v", folderTrack.Duration)
	}

	// Sorted by playlist name then title.
	for i := 1; i < len(tracks); i++ {
		prev, cur := tracks[i-1], tracks[i]
		if strings.ToLower(prev.PlaylistName) > strings.ToLower(cur.PlaylistName) ||
			(strings.EqualFold(prev.PlaylistName, cur.PlaylistName) &&
				strings.ToLower(prev.Title) > strings.ToLower(cur.Title)) {
			t.Fatalf("tracks not sorted: %q/%q before %q/%q", prev.PlaylistName, prev.Title, cur.PlaylistName, cur.Title)
		}
	}

	playlists := lib.Playlists()
	if len(playlists) < 5 {
		t.Fatalf("expected system + folder playlists, got %+v", playlists)
	}
	if playlists[0].ID != "all" || playlists[0].Count != 4 {
		t.Fatalf("all playlist = %+v", playlists[0])
	}
	if playlists[1].ID != "favorites" || playlists[1].Count != 0 {
		t.Fatalf("favorites playlist = %+v", playlists[1])
	}
	if playlists[2].ID != "recent" || playlists[2].Count != 4 {
		t.Fatalf("recent playlist = %+v", playlists[2])
	}
	folderPlaylistSeen := false
	for _, pl := range playlists[3:] {
		if pl.ID == "folder:"+shortHash("Album A") {
			folderPlaylistSeen = true
			if pl.Name != "Album A" || pl.Kind != "folder" || pl.Count != 1 {
				t.Fatalf("folder playlist = %+v", pl)
			}
		}
	}
	if !folderPlaylistSeen {
		t.Fatalf("folder playlist missing: %+v", playlists)
	}

	// Recent is ordered by modification time descending.
	recent, _ := lib.Tracks("recent", "")
	if len(recent) != 4 {
		t.Fatalf("recent count = %d", len(recent))
	}
	if recent[0].ID != mp3.ID || recent[1].ID != folderTrack.ID {
		t.Fatalf("recent order mismatch: first=%q second=%q", recent[0].Filename, recent[1].Filename)
	}

	// Folder playlist and query filtering.
	folderTracks, folderTotal := lib.Tracks("folder:"+shortHash("Album A"), "")
	if folderTotal != 1 || len(folderTracks) != 1 || folderTracks[0].ID != folderTrack.ID {
		t.Fatalf("folder Tracks = %+v", folderTracks)
	}
	if got, n := lib.Tracks("all", "EMBEDDED album"); n != 1 || got[0].ID != mp3.ID {
		t.Fatalf("multi-token query failed: %+v", got)
	}
	if got, n := lib.Tracks("all", "album folder"); n != 1 || got[0].ID != folderTrack.ID {
		t.Fatalf("query should match playlist name too: %+v", got)
	}
	if _, n := lib.Tracks("all", "does-not-exist"); n != 0 {
		t.Fatalf("unexpected query match count %d", n)
	}
	if _, n := lib.Tracks("missing-playlist", ""); n != 0 {
		t.Fatalf("unknown playlist should be empty, got %d", n)
	}

	// Returned slices are copies.
	recent[0].Title = "changed"
	if again, _ := lib.Tracks("recent", ""); again[0].Title == "changed" {
		t.Fatal("Tracks returned shared internal state")
	}

	track, ok := lib.Track(mp3.ID)
	if !ok || track.Title != "Embedded Title" {
		t.Fatalf("Track lookup failed: %+v %v", track, ok)
	}
	if _, ok := lib.Track("local:missing"); ok {
		t.Fatal("unexpected lookup hit for missing ID")
	}
	fp, ok := lib.FilePath(mp3.ID)
	if !ok || fp != mp3Path {
		t.Fatalf("FilePath = %q, %v", fp, ok)
	}
	if _, ok := lib.FilePath("local:missing"); ok {
		t.Fatal("FilePath hit for missing ID")
	}
}

func mustRel(t *testing.T, base, target string) string {
	t.Helper()
	rel, err := filepath.Rel(base, target)
	if err != nil {
		t.Fatal(err)
	}
	return rel
}

func TestCoverAndLyrics(t *testing.T) {
	root := t.TempDir()
	musicDir := filepath.Join(root, "music")
	wavPath := filepath.Join(musicDir, "Song.wav")
	writeWAVFixture(t, wavPath, 8000, 800)
	lib := New(musicDir, "", nil)
	ids := scanIDs(t, lib)

	if _, _, err := lib.Cover("missing"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("Cover(missing) err = %v, want ErrNotFound", err)
	}
	if _, _, err := lib.Cover(ids[0]); !errors.Is(err, ErrNoCover) {
		t.Fatalf("Cover(wav) err = %v, want ErrNoCover", err)
	}
	if _, err := lib.Lyrics("missing"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("Lyrics(missing) err = %v, want ErrNotFound", err)
	}
	if lyrics, err := lib.Lyrics(ids[0]); err != nil || lyrics != "" {
		t.Fatalf("Lyrics without sidecar = %q, %v", lyrics, err)
	}
	sidecar := strings.TrimSuffix(wavPath, filepath.Ext(wavPath)) + ".lrc"
	if err := os.WriteFile(sidecar, []byte("\n[00:00.00] Hello\n[00:01.00] World\n\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if lyrics, err := lib.Lyrics(ids[0]); err != nil || lyrics != "[00:00.00] Hello\n[00:01.00] World" {
		t.Fatalf("Lyrics sidecar = %q, %v", lyrics, err)
	}
}

func scanIDs(t *testing.T, lib *Library) []string {
	t.Helper()
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatalf("Scan: %v", err)
	}
	tracks, _ := lib.Tracks("all", "")
	ids := make([]string, 0, len(tracks))
	for _, tr := range tracks {
		ids = append(ids, tr.ID)
	}
	return ids
}

func TestFavoritesPersistenceAndRescanPruning(t *testing.T) {
	root := t.TempDir()
	musicDir := filepath.Join(root, "music")
	favPath := filepath.Join(root, "conf", "favorites.json")
	keepPath := filepath.Join(musicDir, "Keep.wav")
	removePath := filepath.Join(musicDir, "Remove.wav")
	writeWAVFixture(t, keepPath, 8000, 800)
	writeWAVFixture(t, removePath, 8000, 800)

	lib := New(musicDir, favPath, nil)
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatal(err)
	}
	tracks, _ := lib.Tracks("all", "")
	var keep, remove model.Track
	for _, tr := range tracks {
		if tr.Filename == "Keep.wav" {
			keep = tr
		} else if tr.Filename == "Remove.wav" {
			remove = tr
		}
	}
	if keep.ID == "" || remove.ID == "" {
		t.Fatalf("fixture tracks missing: %+v", tracks)
	}

	changes := 0
	lib.SetOnChange(func() { changes++ })

	// Favouriting a local track canonicalises client-supplied fields.
	spoofed := keep
	spoofed.Title = "Spoofed"
	favs, err := lib.SetFavorite(spoofed, true)
	if err != nil || len(favs) != 1 || favs[0].Title != "Keep" {
		t.Fatalf("SetFavorite local = %+v, %v", favs, err)
	}
	// Adding again does not duplicate.
	favs, err = lib.SetFavorite(keep, true)
	if err != nil || len(favs) != 1 {
		t.Fatalf("duplicate favourite = %+v, %v", favs, err)
	}
	if changes == 0 {
		t.Fatal("SetFavorite did not notify onChange")
	}
	// Add the second local and an online track.
	if _, err := lib.SetFavorite(remove, true); err != nil {
		t.Fatal(err)
	}
	onlineTrack := model.Track{
		ID:       "online:netease:98765",
		Type:     "online",
		Source:   "netease",
		RemoteID: "98765",
		Title:    "Online Song",
		Artist:   "Online Artist",
		Duration: 123.4,
	}
	favs, err = lib.SetFavorite(onlineTrack, true)
	if err != nil || len(favs) != 3 {
		t.Fatalf("online favourite = %+v, %v", favs, err)
	}
	if info, err := os.Stat(favPath); err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("favorites file stat = %v, %v", info, err)
	}
	data, err := os.ReadFile(favPath)
	if err != nil {
		t.Fatal(err)
	}
	var persisted []model.Track
	if err := json.Unmarshal(data, &persisted); err != nil || len(persisted) != 3 {
		t.Fatalf("persisted favorites = %s, %v", data, err)
	}

	// A new Library loads persisted favourites, rebuilding online stream URLs.
	lib2 := New(musicDir, favPath, nil)
	loaded := lib2.Favorites()
	if len(loaded) != 3 {
		t.Fatalf("reloaded favorites = %+v", loaded)
	}
	if loaded[2].ID != onlineTrack.ID {
		t.Fatalf("online favorite order changed: %+v", loaded)
	}
	wantStream := "/api/stream/online?source=netease&id=98765"
	if loaded[2].StreamURL != wantStream {
		t.Fatalf("rebuilt online StreamURL = %q, want %q", loaded[2].StreamURL, wantStream)
	}
	// Favourites with missing fields are ignored on load.
	if err := os.WriteFile(favPath, []byte(`[{"id":"","type":"online"},{"id":"x","type":""},{"id":"ok","type":"online","remote_id":"1","source":""}]`), 0o600); err != nil {
		t.Fatal(err)
	}
	lib3 := New(musicDir, favPath, nil)
	clean := lib3.Favorites()
	if len(clean) != 1 || clean[0].ID != "ok" || clean[0].StreamURL != "/api/stream/online?source=netease&id=1" {
		t.Fatalf("cleaned favorites = %+v", clean)
	}

	// Rescanning after removing a file drops stale local favourites and
	// persists the change while keeping online favourites.
	if err := os.Remove(removePath); err != nil {
		t.Fatal(err)
	}
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatalf("rescan: %v", err)
	}
	after := lib.Favorites()
	if len(after) != 2 {
		t.Fatalf("favorites after rescan = %+v", after)
	}
	for _, tr := range after {
		if tr.ID == remove.ID {
			t.Fatalf("removed local track remained in favorites: %+v", tr)
		}
	}
	reloadedAgain := New(musicDir, favPath, nil)
	if got := reloadedAgain.Favorites(); len(got) != 2 {
		t.Fatalf("pruned favorites not persisted: %+v", got)
	}

	// Unfavouriting and error cases.
	favs, err = lib.SetFavorite(keep, false)
	if err != nil || len(favs) != 1 {
		t.Fatalf("unfavorite = %+v, %v", favs, err)
	}
	if _, err := lib.SetFavorite(model.Track{}, true); err == nil {
		t.Fatal("expected error for empty track ID")
	}
	// Removing a non-favourite is a no-op.
	favs, err = lib.SetFavorite(keep, false)
	if err != nil || len(favs) != 1 {
		t.Fatalf("unfavorite no-op = %+v, %v", favs, err)
	}
}

func TestScanCancelInProgressAndEmptyDir(t *testing.T) {
	root := t.TempDir()
	musicDir := filepath.Join(root, "does-not-exist-yet")
	lib := New(musicDir, "", nil)

	// ErrScanInProgress when another scan holds the lock.
	lib.scanMu.Lock()
	err := lib.Scan(context.Background())
	lib.scanMu.Unlock()
	if !errors.Is(err, ErrScanInProgress) {
		t.Fatalf("concurrent Scan err = %v, want ErrScanInProgress", err)
	}

	// Scan creates the music directory and succeeds on an empty tree.
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatalf("empty Scan: %v", err)
	}
	if info, err := os.Stat(musicDir); err != nil || !info.IsDir() {
		t.Fatalf("music dir not created: %v", err)
	}
	if st := lib.Status(); st.Tracks != 0 || st.Error != "" || st.Scanning {
		t.Fatalf("unexpected empty status: %+v", st)
	}

	// Cancelled scan reports context.Canceled and resets status.
	writeWAVFixture(t, filepath.Join(musicDir, "Cancelled.wav"), 8000, 800)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if err := lib.Scan(ctx); !errors.Is(err, context.Canceled) {
		t.Fatalf("canceled Scan err = %v, want context.Canceled", err)
	}
	st := lib.Status()
	if st.Scanning || st.Error != "扫描已取消" {
		t.Fatalf("canceled status = %+v", st)
	}
}

func TestRecentLimitedToFifty(t *testing.T) {
	root := t.TempDir()
	musicDir := filepath.Join(root, "music")
	base := time.Now().Add(-time.Hour)
	for i := 0; i < 55; i++ {
		p := filepath.Join(musicDir, "track-"+pad2(i)+".wav")
		writeWAVFixture(t, p, 8000, 80)
		ts := base.Add(time.Duration(i) * time.Minute)
		if err := os.Chtimes(p, ts, ts); err != nil {
			t.Fatal(err)
		}
	}
	lib := New(musicDir, "", nil)
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatal(err)
	}
	recent, total := lib.Tracks("recent", "")
	if total != 50 || len(recent) != 50 {
		t.Fatalf("recent = %d/%d, want 50", len(recent), total)
	}
	for i := 0; i < len(recent); i++ {
		if !strings.HasPrefix(recent[i].Filename, "track-") {
			t.Fatalf("unexpected recent track: %+v", recent[i])
		}
	}
	if recent[0].Filename != "track-54.wav" {
		t.Fatalf("most recent = %q, want track-54.wav", recent[0].Filename)
	}
}

func pad2(n int) string {
	if n < 10 {
		return "0" + string(rune('0'+n))
	}
	tens := n / 10
	ones := n % 10
	return string([]byte{byte('0' + tens), byte('0' + ones)})
}
