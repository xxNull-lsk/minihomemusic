package library

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"minihomemusic/internal/model"
)

func TestFolderCreateAndEmptyFolderPlaylist(t *testing.T) {
	musicDir := t.TempDir()
	lib := New(musicDir, filepath.Join(t.TempDir(), "favorites.json"), []string{"tmp"})
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatal(err)
	}
	playlist, err := lib.CreateFolder("流行")
	if err != nil {
		t.Fatalf("CreateFolder: %v", err)
	}
	if playlist.Name != "流行" || playlist.Kind != "folder" || playlist.Count != 0 || playlist.ID == "" {
		t.Fatalf("created playlist = %+v", playlist)
	}
	info, err := os.Stat(filepath.Join(musicDir, "流行"))
	if err != nil || !info.IsDir() {
		t.Fatalf("folder not created: %v", err)
	}
	found := false
	for _, item := range lib.Playlists() {
		if item.ID == playlist.ID && item.Name == "流行" && item.Count == 0 {
			found = true
		}
	}
	if !found {
		t.Fatalf("empty folder playlist missing: %+v", lib.Playlists())
	}
	if _, err := lib.CreateFolder("流行"); err == nil {
		t.Fatal("expected duplicate folder error")
	}
	for _, bad := range []string{"", "..", ".hidden", "a/b", `a\b`, "tmp"} {
		if _, err := lib.CreateFolder(bad); err == nil {
			t.Errorf("CreateFolder(%q) expected error", bad)
		}
	}
	// A later full scan still lists the empty folder playlist.
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatal(err)
	}
	found = false
	for _, item := range lib.Playlists() {
		if item.ID == playlist.ID && item.Name == "流行" {
			found = true
		}
	}
	if !found {
		t.Fatalf("empty folder missing after Scan: %+v", lib.Playlists())
	}
}

func TestTrackCopyMoveDeleteAndFolderDelete(t *testing.T) {
	musicDir := t.TempDir()
	lib := New(musicDir, filepath.Join(t.TempDir(), "favorites.json"), nil)
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatal(err)
	}
	pop, err := lib.CreateFolder("流行")
	if err != nil {
		t.Fatal(err)
	}
	light, err := lib.CreateFolder("轻音乐")
	if err != nil {
		t.Fatal(err)
	}
	srcPath := filepath.Join(musicDir, "流行", "Artist - Song.wav")
	writeWAVFixture(t, srcPath, 8000, 800)
	lrcPath := filepath.Join(musicDir, "流行", "Artist - Song.lrc")
	if err := os.WriteFile(lrcPath, []byte("[00:00]hello"), 0o644); err != nil {
		t.Fatal(err)
	}
	track, err := lib.RefreshFile(srcPath)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := lib.SetFavorite(track, true); err != nil {
		t.Fatal(err)
	}

	// Copy to another folder keeps the original and copies the sidecar.
	copied, err := lib.CopyTrack(track.ID, light.Name)
	if err != nil {
		t.Fatalf("CopyTrack: %v", err)
	}
	if copied.ID == track.ID || copied.PlaylistName != "轻音乐" || copied.Title != "Song" {
		t.Fatalf("copied track = %+v", copied)
	}
	if _, err := os.Stat(srcPath); err != nil {
		t.Fatalf("source missing after copy: %v", err)
	}
	if _, err := os.Stat(filepath.Join(musicDir, "轻音乐", "Artist - Song.wav")); err != nil {
		t.Fatalf("copied file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(musicDir, "轻音乐", "Artist - Song.lrc")); err != nil {
		t.Fatalf("copied lyrics missing: %v", err)
	}
	// Copy again into the same folder gets a unique filename.
	copied2, err := lib.CopyTrack(track.ID, light.Name)
	if err != nil {
		t.Fatalf("second CopyTrack: %v", err)
	}
	if copied2.Filename != "Artist - Song (2).wav" {
		t.Fatalf("second copy filename = %q", copied2.Filename)
	}

	// Moving replaces the old track, moves the file and updates favourites.
	moved, err := lib.MoveTrack(track.ID, light.Name)
	if err != nil {
		t.Fatalf("MoveTrack: %v", err)
	}
	if moved.PlaylistName != "轻音乐" {
		t.Fatalf("moved track = %+v", moved)
	}
	if _, err := os.Stat(srcPath); !os.IsNotExist(err) {
		t.Fatalf("source should be moved away: %v", err)
	}
	if _, ok := lib.Track(track.ID); ok {
		t.Fatal("old track ID still indexed after move")
	}
	favs := lib.Favorites()
	if len(favs) != 1 || favs[0].ID != moved.ID || favs[0].PlaylistName != "轻音乐" {
		t.Fatalf("favorites after move = %+v", favs)
	}
	if _, err := lib.MoveTrack(moved.ID, light.Name); err == nil {
		t.Fatal("expected same-folder move error")
	}
	if _, err := lib.MoveTrack(moved.ID, "不存在"); err == nil {
		t.Fatal("expected missing destination error")
	}

	// Delete removes the audio file and index entry.
	movedPath := moved.Path
	if _, err := lib.DeleteTrack(moved.ID); err != nil {
		t.Fatalf("DeleteTrack: %v", err)
	}
	if _, err := os.Stat(movedPath); !os.IsNotExist(err) {
		t.Fatalf("deleted file still exists: %v", err)
	}
	if _, ok := lib.Track(moved.ID); ok {
		t.Fatal("deleted track still indexed")
	}
	if favs := lib.Favorites(); len(favs) != 0 {
		t.Fatalf("favorite not removed after delete: %+v", favs)
	}

	// Deleting a folder removes its files and tracks from the index.
	otherPath := filepath.Join(musicDir, "轻音乐", "Other - Tune.wav")
	writeWAVFixture(t, otherPath, 8000, 400)
	if _, err := lib.RefreshFile(otherPath); err != nil {
		t.Fatal(err)
	}
	if err := lib.DeleteFolder(light.ID); err != nil {
		t.Fatalf("DeleteFolder: %v", err)
	}
	if _, err := os.Stat(filepath.Join(musicDir, "轻音乐")); !os.IsNotExist(err) {
		t.Fatalf("folder still exists after delete: %v", err)
	}
	for _, item := range lib.Playlists() {
		if item.ID == light.ID {
			t.Fatalf("deleted folder playlist still listed: %+v", lib.Playlists())
		}
	}
	if err := lib.DeleteFolder("uncategorized"); err == nil {
		t.Fatal("expected uncategorized delete error")
	}
	if err := lib.DeleteFolder("folder:missing"); err == nil {
		t.Fatal("expected missing folder error")
	}
	_ = pop
}

func TestFoldersReportsTopLevelMetadata(t *testing.T) {
	musicDir := t.TempDir()
	lib := New(musicDir, filepath.Join(t.TempDir(), "favorites.json"), []string{"tmp"})
	popPath := filepath.Join(musicDir, "流行", "Artist - One.wav")
	popPath2 := filepath.Join(musicDir, "流行", "Nested", "Artist - Two.wav")
	writeWAVFixture(t, popPath, 8000, 800)
	writeWAVFixture(t, popPath2, 8000, 400)
	writeWAVFixture(t, filepath.Join(musicDir, "轻音乐", "Piano - Calm.wav"), 8000, 200)
	writeWAVFixture(t, filepath.Join(musicDir, "Artist - Root.wav"), 8000, 100)
	writeWAVFixture(t, filepath.Join(musicDir, "tmp", "Skip.wav"), 8000, 100)
	if err := os.MkdirAll(filepath.Join(musicDir, "空歌单"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatal(err)
	}
	folders, err := lib.Folders()
	if err != nil {
		t.Fatalf("Folders: %v", err)
	}
	byName := make(map[string]FolderInfo, len(folders))
	for _, folder := range folders {
		byName[folder.Name] = folder
	}
	if _, ok := byName["未分类"]; ok {
		t.Fatalf("uncategorized should not be listed: %+v", folders)
	}
	pop, ok := byName["流行"]
	if !ok {
		t.Fatalf("missing 流行 folder: %+v", folders)
	}
	if pop.TrackCount != 2 || pop.TotalSize <= 0 || pop.TotalDuration <= 0 || pop.CreatedAt.IsZero() {
		t.Fatalf("unexpected 流行 folder info: %+v", pop)
	}
	var expectedSize int64
	for _, path := range []string{popPath, popPath2} {
		info, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		expectedSize += info.Size()
	}
	if pop.TotalSize != expectedSize {
		t.Fatalf("total size = %d, want %d", pop.TotalSize, expectedSize)
	}
	empty, ok := byName["空歌单"]
	if !ok {
		t.Fatalf("missing empty folder: %+v", folders)
	}
	if empty.TrackCount != 0 || empty.TotalSize != 0 || empty.TotalDuration != 0 || empty.CreatedAt.IsZero() {
		t.Fatalf("unexpected empty folder info: %+v", empty)
	}
	if _, ok := byName["tmp"]; ok {
		t.Fatalf("excluded folder listed: %+v", folders)
	}
}

func TestRenameFolderUpdatesTracksAndFavorites(t *testing.T) {
	musicDir := t.TempDir()
	lib := New(musicDir, filepath.Join(t.TempDir(), "favorites.json"), []string{"tmp"})
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatal(err)
	}
	pop, err := lib.CreateFolder("流行")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := lib.CreateFolder("Album"); err != nil {
		t.Fatal(err)
	}
	oldAudio := filepath.Join(musicDir, "流行", "Artist - Song.wav")
	oldLyrics := filepath.Join(musicDir, "流行", "Artist - Song.lrc")
	writeWAVFixture(t, oldAudio, 8000, 800)
	if err := os.WriteFile(oldLyrics, []byte("[00:00]hello"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := lib.RefreshFile(oldAudio); err != nil {
		t.Fatal(err)
	}
	var oldTrack model.Track
	allTracks, _ := lib.Tracks("all", "")
	for _, track := range allTracks {
		if track.PlaylistID == pop.ID {
			oldTrack = track
		}
	}
	if oldTrack.ID == "" {
		t.Fatal("fixture track missing from library")
	}
	if _, err := lib.SetFavorite(oldTrack, true); err != nil {
		t.Fatal(err)
	}

	renamed, err := lib.RenameFolder(pop.ID, "经典流行")
	if err != nil {
		t.Fatalf("RenameFolder: %v", err)
	}
	if renamed.Name != "经典流行" || renamed.Kind != "folder" || renamed.Count != 1 || renamed.ID == pop.ID {
		t.Fatalf("renamed playlist = %+v", renamed)
	}
	if _, err := os.Stat(filepath.Join(musicDir, "流行")); !os.IsNotExist(err) {
		t.Fatalf("old directory still exists: %v", err)
	}
	newAudio := filepath.Join(musicDir, "经典流行", "Artist - Song.wav")
	if _, err := os.Stat(newAudio); err != nil {
		t.Fatalf("renamed audio missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(musicDir, "经典流行", "Artist - Song.lrc")); err != nil {
		t.Fatalf("renamed lyrics missing: %v", err)
	}
	if _, ok := lib.Track(oldTrack.ID); ok {
		t.Fatal("old track ID still indexed after folder rename")
	}
	newTracks, _ := lib.Tracks(renamed.ID, "")
	if len(newTracks) != 1 {
		t.Fatalf("renamed folder tracks = %+v", newTracks)
	}
	newTrack := newTracks[0]
	if newTrack.Path != newAudio || newTrack.PlaylistName != "经典流行" || newTrack.PlaylistID != renamed.ID {
		t.Fatalf("renamed track = %+v", newTrack)
	}
	favs := lib.Favorites()
	if len(favs) != 1 || favs[0].ID != newTrack.ID || favs[0].PlaylistName != "经典流行" {
		t.Fatalf("favorites after rename = %+v", favs)
	}
	folders, err := lib.Folders()
	if err != nil {
		t.Fatalf("Folders: %v", err)
	}
	found := false
	for _, folder := range folders {
		if folder.Name == "流行" {
			t.Fatalf("old folder still listed: %+v", folders)
		}
		if folder.ID == renamed.ID && folder.Name == "经典流行" && folder.TrackCount == 1 {
			found = true
		}
	}
	if !found {
		t.Fatalf("renamed folder missing from Folders(): %+v", folders)
	}

	for _, tc := range []struct{ id, name string }{
		{"uncategorized", "新名称"},
		{pop.ID, "另一个名称"},
		{renamed.ID, "经典流行"},
		{renamed.ID, ""},
		{renamed.ID, ".."},
		{renamed.ID, "a/b"},
		{renamed.ID, "tmp"},
		{renamed.ID, "Album"},
	} {
		if _, err := lib.RenameFolder(tc.id, tc.name); err == nil {
			t.Errorf("RenameFolder(%q, %q) expected error", tc.id, tc.name)
		}
	}
	if _, err := os.Stat(newAudio); err != nil {
		t.Fatalf("failed rename attempts changed files: %v", err)
	}
}

func TestImportUploadedTrackValidationAndLimit(t *testing.T) {
	musicDir := t.TempDir()
	lib := New(musicDir, filepath.Join(t.TempDir(), "favorites.json"), []string{"tmp"})
	if err := lib.Scan(context.Background()); err != nil {
		t.Fatal(err)
	}
	if _, err := lib.CreateFolder("上传"); err != nil {
		t.Fatal(err)
	}
	writeWAVFixture(t, filepath.Join(musicDir, "上传", "existing.wav"), 8000, 800)
	source := filepath.Join(t.TempDir(), "fixture.wav")
	writeWAVFixture(t, source, 8000, 800)
	data, err := os.ReadFile(source)
	if err != nil {
		t.Fatal(err)
	}

	if _, err := lib.ImportUploadedTrack("song.wav", "上传", bytes.NewReader(data), 10); !errors.Is(err, ErrUploadTooLarge) {
		t.Fatalf("limit error = %v, want ErrUploadTooLarge", err)
	}
	if _, err := lib.ImportUploadedTrack("song.wav", "上传", bytes.NewReader(nil), 0); !errors.Is(err, ErrEmptyUpload) {
		t.Fatalf("empty error = %v, want ErrEmptyUpload", err)
	}
	if _, err := lib.ImportUploadedTrack("song.txt", "上传", bytes.NewReader(data), 0); err == nil {
		t.Fatal("expected unsupported extension error")
	}
	if _, err := lib.ImportUploadedTrack(".hidden.wav", "上传", bytes.NewReader(data), 0); err == nil {
		t.Fatal("expected hidden filename error")
	}
	if _, err := lib.ImportUploadedTrack("song.wav", "不存在", bytes.NewReader(data), 0); err == nil {
		t.Fatal("expected missing target folder error")
	}
	if _, err := lib.ImportUploadedTrack("song.wav", "tmp", bytes.NewReader(data), 0); err == nil {
		t.Fatal("expected excluded target folder error")
	}

	track, err := lib.ImportUploadedTrack(`..\..\歌手 - 上传.wav`, "上传", bytes.NewReader(data), 0)
	if err != nil {
		t.Fatalf("ImportUploadedTrack: %v", err)
	}
	if track.Filename != "歌手 - 上传.wav" || track.PlaylistName != "上传" {
		t.Fatalf("track = %+v", track)
	}
	if _, err := os.Stat(filepath.Join(musicDir, "上传", "歌手 - 上传.wav")); err != nil {
		t.Fatalf("uploaded file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(filepath.Dir(musicDir), "歌手 - 上传.wav")); !os.IsNotExist(err) {
		t.Fatalf("upload escaped music dir: %v", err)
	}
	parts, err := filepath.Glob(filepath.Join(musicDir, "上传", ".mhm-upload-*.part"))
	if err != nil {
		t.Fatal(err)
	}
	if len(parts) != 0 {
		t.Fatalf("temporary upload parts left behind: %v", parts)
	}
}
