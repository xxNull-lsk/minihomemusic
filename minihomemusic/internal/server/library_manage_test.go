package server

import (
	"net/http"
	"os"
	"path/filepath"
	"testing"

	"minihomemusic/internal/library"
	"minihomemusic/internal/model"
)

func TestLibraryFolderAndTrackManagementAPI(t *testing.T) {
	env := newTestEnv(t)
	alpha, beta := env.scanFixtures()

	// Create a new (empty) folder playlist.
	createResp := env.request(http.MethodPost, "/api/library/folders", map[string]any{"name": "流行"})
	env.expectStatus(createResp, http.StatusOK)
	createBody := decodeBody[struct {
		Playlist  model.Playlist   `json:"playlist"`
		Playlists []model.Playlist `json:"playlists"`
	}](t, createResp)
	folder := createBody.Playlist
	if folder.ID == "" || folder.Name != "流行" || folder.Kind != "folder" || folder.Count != 0 {
		t.Fatalf("created folder = %+v", folder)
	}
	if info, err := os.Stat(filepath.Join(env.musicDir, "流行")); err != nil || !info.IsDir() {
		t.Fatalf("folder dir missing: %v", err)
	}
	foundInList := false
	for _, item := range createBody.Playlists {
		if item.ID == folder.ID && item.Name == "流行" {
			foundInList = true
		}
	}
	if !foundInList {
		t.Fatalf("playlists missing new folder: %+v", createBody.Playlists)
	}

	// Move alpha (root/uncategorized) into the new folder.
	moveResp := env.request(http.MethodPost, "/api/library/tracks/move", map[string]any{
		"id":                 alpha.ID,
		"target_playlist_id": folder.ID,
	})
	env.expectStatus(moveResp, http.StatusOK)
	moved := decodeBody[struct {
		Track model.Track `json:"track"`
	}](t, moveResp).Track
	if moved.ID == alpha.ID || moved.PlaylistID != folder.ID || moved.PlaylistName != "流行" {
		t.Fatalf("moved track = %+v", moved)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "Artist - Alpha.wav")); !os.IsNotExist(err) {
		t.Fatalf("old alpha file still exists: %v", err)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "流行", "Artist - Alpha.wav")); err != nil {
		t.Fatalf("moved alpha file missing: %v", err)
	}
	lib := env.srv.getLibrary()
	if _, ok := lib.Track(alpha.ID); ok {
		t.Fatal("old alpha track still indexed")
	}

	// Copy beta into the folder playlist; second copy avoids overwriting.
	copyResp := env.request(http.MethodPost, "/api/library/tracks/copy", map[string]any{
		"id":                 beta.ID,
		"target_playlist_id": folder.ID,
	})
	env.expectStatus(copyResp, http.StatusOK)
	copied := decodeBody[struct {
		Track model.Track `json:"track"`
	}](t, copyResp).Track
	if copied.ID == beta.ID || copied.PlaylistName != "流行" || copied.Filename != "03. Beta.wav" {
		t.Fatalf("copied track = %+v", copied)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "Album", "03. Beta.wav")); err != nil {
		t.Fatalf("beta source missing after copy: %v", err)
	}
	secondCopyResp := env.request(http.MethodPost, "/api/library/tracks/copy", map[string]any{
		"id":                 beta.ID,
		"target_playlist_id": folder.ID,
	})
	env.expectStatus(secondCopyResp, http.StatusOK)
	secondCopy := decodeBody[struct {
		Track model.Track `json:"track"`
	}](t, secondCopyResp).Track
	if secondCopy.Filename != "03. Beta (2).wav" {
		t.Fatalf("second copy filename = %q", secondCopy.Filename)
	}

	// Delete one copied track from the folder playlist.
	deleteTrackResp := env.request(http.MethodPost, "/api/library/tracks/delete", map[string]any{"id": copied.ID})
	env.expectStatus(deleteTrackResp, http.StatusOK)
	if _, err := os.Stat(filepath.Join(env.musicDir, "流行", "03. Beta.wav")); !os.IsNotExist(err) {
		t.Fatalf("deleted copy still exists: %v", err)
	}
	if _, ok := lib.Track(copied.ID); ok {
		t.Fatal("deleted track still indexed")
	}

	// Delete the folder playlist (and remaining files).
	deleteFolderResp := env.request(http.MethodPost, "/api/library/folders/delete", map[string]any{"id": folder.ID})
	env.expectStatus(deleteFolderResp, http.StatusOK)
	if _, err := os.Stat(filepath.Join(env.musicDir, "流行")); !os.IsNotExist(err) {
		t.Fatalf("folder still exists after delete: %v", err)
	}
	for _, item := range lib.Playlists() {
		if item.ID == folder.ID {
			t.Fatalf("deleted folder playlist still present: %+v", lib.Playlists())
		}
	}
	// Album source beta remains untouched.
	if _, ok := lib.Track(beta.ID); !ok {
		t.Fatal("unrelated beta track disappeared")
	}

	// Validation errors.
	if resp := env.request(http.MethodPost, "/api/library/folders", map[string]any{"name": "流行"}); resp.Status != http.StatusOK {
		// folder was deleted, so re-creating it is valid; clean it up again below.
		env.expectStatus(resp, http.StatusOK)
		if got := decodeBody[struct {
			Playlist model.Playlist `json:"playlist"`
		}](t, resp).Playlist; got.ID != folder.ID {
			t.Fatalf("recreated folder = %+v", got)
		}
		env.expectStatus(env.request(http.MethodPost, "/api/library/folders/delete", map[string]any{"id": folder.ID}), http.StatusOK)
	}
	duplicate := env.request(http.MethodPost, "/api/library/folders", map[string]any{"name": "Album"})
	env.expectStatus(duplicate, http.StatusBadRequest)
	for _, bad := range []string{"", "..", ".hidden", "a/b", `a\b`} {
		resp := env.request(http.MethodPost, "/api/library/folders", map[string]any{"name": bad})
		env.expectStatus(resp, http.StatusBadRequest)
	}
	// New folder for move validation tests.
	createAgain := env.request(http.MethodPost, "/api/library/folders", map[string]any{"name": "临时"})
	env.expectStatus(createAgain, http.StatusOK)
	tempFolder := decodeBody[struct {
		Playlist model.Playlist `json:"playlist"`
	}](t, createAgain).Playlist
	env.expectStatus(env.request(http.MethodPost, "/api/library/tracks/move", map[string]any{
		"id": "local:missing", "target_playlist_id": tempFolder.ID,
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/library/tracks/move", map[string]any{
		"id": beta.ID, "target_playlist_id": "all",
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/library/tracks/copy", map[string]any{
		"id": beta.ID, "target_playlist_id": "folder:missing",
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/library/tracks/delete", map[string]any{"id": "local:missing"}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/library/folders/delete", map[string]any{"id": "uncategorized"}), http.StatusBadRequest)
}

func TestLibraryFoldersListAndRenameAPI(t *testing.T) {
	env := newTestEnv(t)
	_, beta := env.scanFixtures()

	listResp := env.request(http.MethodGet, "/api/library/folders", nil)
	env.expectStatus(listResp, http.StatusOK)
	listBody := decodeBody[struct {
		Folders []library.FolderInfo `json:"folders"`
	}](t, listResp)
	if listBody.Folders == nil {
		t.Fatal("folders should be an array")
	}
	byName := make(map[string]library.FolderInfo, len(listBody.Folders))
	for _, folder := range listBody.Folders {
		byName[folder.Name] = folder
	}
	if _, ok := byName["未分类"]; ok {
		t.Fatalf("uncategorized should not be listed: %+v", listBody.Folders)
	}
	album, ok := byName["Album"]
	if !ok {
		t.Fatalf("Album folder missing: %+v", listBody.Folders)
	}
	if album.ID == "" || album.TrackCount != 1 || album.TotalSize <= 0 || album.TotalDuration <= 0 || album.CreatedAt.IsZero() {
		t.Fatalf("unexpected Album folder info: %+v", album)
	}

	renameResp := env.request(http.MethodPost, "/api/library/folders/rename", map[string]any{
		"id":   album.ID,
		"name": "专辑",
	})
	env.expectStatus(renameResp, http.StatusOK)
	renameBody := decodeBody[struct {
		Playlist  model.Playlist       `json:"playlist"`
		Folders   []library.FolderInfo `json:"folders"`
		Playlists []model.Playlist     `json:"playlists"`
	}](t, renameResp)
	if renameBody.Playlist.ID == "" || renameBody.Playlist.ID == album.ID ||
		renameBody.Playlist.Name != "专辑" || renameBody.Playlist.Kind != "folder" || renameBody.Playlist.Count != 1 {
		t.Fatalf("renamed playlist = %+v", renameBody.Playlist)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "Album")); !os.IsNotExist(err) {
		t.Fatalf("old Album directory still exists: %v", err)
	}
	newPath := filepath.Join(env.musicDir, "专辑", "03. Beta.wav")
	if _, err := os.Stat(newPath); err != nil {
		t.Fatalf("renamed audio file missing: %v", err)
	}
	lib := env.srv.getLibrary()
	if _, ok := lib.Track(beta.ID); ok {
		t.Fatal("old beta track ID still indexed after rename")
	}
	tracks := env.tracks("playlist=" + renameBody.Playlist.ID)
	if len(tracks.Tracks) != 1 || tracks.Tracks[0].PlaylistName != "专辑" || tracks.Tracks[0].Filename != "03. Beta.wav" {
		t.Fatalf("tracks after rename = %+v", tracks.Tracks)
	}
	renamedTrack, ok := lib.Track(tracks.Tracks[0].ID)
	if !ok || renamedTrack.Path != newPath {
		t.Fatalf("renamed track in library = %+v, ok=%v; want path %s", renamedTrack, ok, newPath)
	}
	foundFolder := false
	for _, folder := range renameBody.Folders {
		if folder.Name == "Album" {
			t.Fatalf("old Album folder still listed: %+v", renameBody.Folders)
		}
		if folder.ID == renameBody.Playlist.ID && folder.Name == "专辑" && folder.TrackCount == 1 {
			foundFolder = true
		}
	}
	if !foundFolder {
		t.Fatalf("rename response folders missing 专辑: %+v", renameBody.Folders)
	}
	foundPlaylist := false
	for _, playlist := range renameBody.Playlists {
		if playlist.ID == renameBody.Playlist.ID && playlist.Name == "专辑" {
			foundPlaylist = true
		}
	}
	if !foundPlaylist {
		t.Fatalf("rename response playlists missing 专辑: %+v", renameBody.Playlists)
	}

	// Validation errors.
	env.expectStatus(env.request(http.MethodPost, "/api/library/folders/rename", map[string]any{
		"name": "缺少ID",
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/library/folders/rename", map[string]any{
		"id":   "uncategorized",
		"name": "新名称",
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/library/folders/rename", map[string]any{
		"id":   renameBody.Playlist.ID,
		"name": "",
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/library/folders/rename", map[string]any{
		"id":   renameBody.Playlist.ID,
		"name": "tmp",
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/library/folders/rename", map[string]any{
		"id":   "folder:missing",
		"name": "新名称",
	}), http.StatusBadRequest)
}

func TestSettingsThemeNameSyncsPlaylistFolder(t *testing.T) {
	env := newTestEnv(t)
	writeWAV(t, filepath.Join(env.musicDir, "热门歌曲", "Artist - AI.wav"), 8000, 800)
	env.scan()
	tracks := env.tracks("")
	if len(tracks.Tracks) != 1 {
		t.Fatalf("fixture tracks = %+v", tracks.Tracks)
	}
	oldTrack := tracks.Tracks[0]

	resp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_recommend_themes": []map[string]any{{
			"id":               "theme-hot",
			"name":             "新热门",
			"directory":        "新热门",
			"schedule_time":    "08:00",
			"schedule_mode":    "daily",
			"voice_command":    "刷新本地新热门",
			"count":            8,
			"schedule_enabled": false,
		}},
	})
	env.expectStatus(resp, http.StatusOK)
	if _, err := os.Stat(filepath.Join(env.musicDir, "热门歌曲")); !os.IsNotExist(err) {
		t.Fatalf("old theme folder still exists: %v", err)
	}
	newPath := filepath.Join(env.musicDir, "新热门", "Artist - AI.wav")
	if _, err := os.Stat(newPath); err != nil {
		t.Fatalf("renamed theme file missing: %v", err)
	}
	lib := env.srv.getLibrary()
	if _, ok := lib.Track(oldTrack.ID); ok {
		t.Fatal("old track ID still indexed after theme folder rename")
	}
	updated := env.tracks("")
	if len(updated.Tracks) != 1 || updated.Tracks[0].PlaylistName != "新热门" {
		t.Fatalf("tracks after theme rename = %+v", updated.Tracks)
	}
	track, ok := lib.Track(updated.Tracks[0].ID)
	if !ok || track.Path != newPath {
		t.Fatalf("renamed theme track = %+v, ok=%v", track, ok)
	}
}
