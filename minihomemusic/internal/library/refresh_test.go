package library

import (
	"context"
	"os"
	"path/filepath"
	"testing"
)

func TestRefreshFileIndexesDownloadedTrack(t *testing.T) {
	musicDir := t.TempDir()
	lib := New(musicDir, filepath.Join(t.TempDir(), "favorites.json"), nil)
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatalf("Scan: %v", err)
	}

	firstPath := filepath.Join(musicDir, "自动下载", "卡农-Pachelbel.wav")
	writeWAVFixture(t, firstPath, 8000, 800)
	track, err := lib.RefreshFile(firstPath)
	if err != nil {
		t.Fatalf("RefreshFile: %v", err)
	}
	if track.ID == "" || track.Title != "卡农" || track.Artist != "Pachelbel" {
		t.Fatalf("track = %+v", track)
	}
	if track.PlaylistName != "自动下载" || track.PlaylistID == "" {
		t.Fatalf("playlist fields = %q / %q", track.PlaylistName, track.PlaylistID)
	}
	if got, ok := lib.FilePath(track.ID); !ok || got != firstPath {
		t.Fatalf("FilePath = %q, %v", got, ok)
	}
	if status := lib.Status(); status.Tracks != 1 {
		t.Fatalf("status = %+v", status)
	}
	all, total := lib.Tracks("all", "")
	if total != 1 || len(all) != 1 || all[0].ID != track.ID {
		t.Fatalf("all tracks = %d %+v", total, all)
	}
	playlists := lib.Playlists()
	foundFolder := false
	for _, playlist := range playlists {
		if playlist.Name == "自动下载" {
			foundFolder = true
			if playlist.Kind != "folder" || playlist.Count != 1 || playlist.ID != track.PlaylistID {
				t.Fatalf("folder playlist = %+v", playlist)
			}
		}
	}
	if !foundFolder {
		t.Fatalf("missing 自动下载 playlist in %+v", playlists)
	}
	recent, _ := lib.Tracks("recent", "")
	if len(recent) != 1 || recent[0].ID != track.ID {
		t.Fatalf("recent tracks = %+v", recent)
	}

	// A second downloaded file joins the same folder playlist, and re-indexing
	// the first file replaces it instead of duplicating it.
	secondPath := filepath.Join(musicDir, "自动下载", "Other - Song.wav")
	writeWAVFixture(t, secondPath, 8000, 400)
	if _, err := lib.RefreshFile(secondPath); err != nil {
		t.Fatalf("RefreshFile second: %v", err)
	}
	if _, err := lib.RefreshFile(firstPath); err != nil {
		t.Fatalf("RefreshFile first again: %v", err)
	}
	folderTracks, total := lib.Tracks(track.PlaylistID, "")
	if total != 2 || len(folderTracks) != 2 {
		t.Fatalf("folder tracks = %d %+v", total, folderTracks)
	}
	if status := lib.Status(); status.Tracks != 2 {
		t.Fatalf("status after second = %+v", status)
	}
}

func TestRefreshFileRejectsInvalidPaths(t *testing.T) {
	musicDir := t.TempDir()
	lib := New(musicDir, "", nil)
	outside := filepath.Join(t.TempDir(), "outside.wav")
	writeWAVFixture(t, outside, 8000, 100)
	if _, err := lib.RefreshFile(outside); err == nil {
		t.Fatal("expected error for file outside music directory")
	}
	nonAudio := filepath.Join(musicDir, "notes.txt")
	if err := os.WriteFile(nonAudio, []byte("hello"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := lib.RefreshFile(nonAudio); err == nil {
		t.Fatal("expected error for unsupported extension")
	}
}
