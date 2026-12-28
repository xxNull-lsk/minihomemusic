package server

import (
	"bytes"
	"mime/multipart"
	"net/http"
	"os"
	"path/filepath"
	"testing"

	"minihomemusic/internal/model"
)

func (e *testEnv) trackUploadRequest(
	fields map[string]string,
	fileName string,
	data []byte,
	opts requestOptions,
) apiResponse {
	e.t.Helper()
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	for key, value := range fields {
		if err := writer.WriteField(key, value); err != nil {
			e.t.Fatal(err)
		}
	}
	if fileName != "" {
		part, err := writer.CreateFormFile("file", fileName)
		if err != nil {
			e.t.Fatal(err)
		}
		if _, err := part.Write(data); err != nil {
			e.t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		e.t.Fatal(err)
	}
	req, err := http.NewRequest(http.MethodPost, e.ts.URL+"/api/library/tracks/upload", &body)
	if err != nil {
		e.t.Fatal(err)
	}
	req.Header.Set("Content-Type", writer.FormDataContentType())
	if !opts.noAuth {
		if opts.cookie != nil {
			req.AddCookie(opts.cookie)
		} else if e.sessionToken != "" {
			req.AddCookie(&http.Cookie{Name: sessionCookieName, Value: e.sessionToken})
		}
	}
	if !opts.noCSRF && e.csrfToken != "" {
		req.Header.Set(csrfHeaderName, e.csrfToken)
	}
	resp, err := e.ts.Client().Do(req)
	if err != nil {
		e.t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, err := readAllResponse(resp)
	if err != nil {
		e.t.Fatal(err)
	}
	return apiResponse{Status: resp.StatusCode, Header: resp.Header, Body: raw}
}

func TestLibraryTrackUploadAPI(t *testing.T) {
	env := newTestEnv(t)
	createResp := env.request(http.MethodPost, "/api/library/folders", map[string]any{"name": "上传歌单"})
	env.expectStatus(createResp, http.StatusOK)
	folder := decodeBody[struct {
		Playlist model.Playlist `json:"playlist"`
	}](t, createResp).Playlist

	sourcePath := filepath.Join(t.TempDir(), "upload.wav")
	writeWAV(t, sourcePath, 8000, 800)
	wavData, err := os.ReadFile(sourcePath)
	if err != nil {
		t.Fatal(err)
	}

	uploadResp := env.trackUploadRequest(
		map[string]string{"target_playlist_id": folder.ID},
		"歌手 - 上传歌曲.wav",
		wavData,
		requestOptions{},
	)
	env.expectStatus(uploadResp, http.StatusOK)
	uploaded := decodeBody[struct {
		Track     model.Track      `json:"track"`
		Playlists []model.Playlist `json:"playlists"`
	}](t, uploadResp)
	if uploaded.Track.ID == "" || uploaded.Track.Filename != "歌手 - 上传歌曲.wav" ||
		uploaded.Track.PlaylistID != folder.ID || uploaded.Track.PlaylistName != "上传歌单" {
		t.Fatalf("uploaded track = %+v", uploaded.Track)
	}
	savedPath := filepath.Join(env.musicDir, "上传歌单", "歌手 - 上传歌曲.wav")
	gotData, err := os.ReadFile(savedPath)
	if err != nil {
		t.Fatalf("uploaded file missing: %v", err)
	}
	if !bytes.Equal(gotData, wavData) {
		t.Fatal("uploaded file content differs from request")
	}
	if _, ok := env.srv.getLibrary().Track(uploaded.Track.ID); !ok {
		t.Fatal("uploaded track not indexed in library")
	}
	foundCount := false
	for _, playlist := range uploaded.Playlists {
		if playlist.ID == folder.ID && playlist.Count == 1 {
			foundCount = true
		}
	}
	if !foundCount {
		t.Fatalf("uploaded playlists missing count: %+v", uploaded.Playlists)
	}

	// Same filename gets a numbered suffix instead of overwriting.
	duplicateResp := env.trackUploadRequest(
		map[string]string{"target_playlist_id": folder.ID},
		"歌手 - 上传歌曲.wav",
		wavData,
		requestOptions{},
	)
	env.expectStatus(duplicateResp, http.StatusOK)
	duplicate := decodeBody[struct {
		Track model.Track `json:"track"`
	}](t, duplicateResp).Track
	if duplicate.Filename != "歌手 - 上传歌曲 (2).wav" {
		t.Fatalf("duplicate filename = %q", duplicate.Filename)
	}

	// Root upload accepts traversal-looking filenames but keeps the file inside
	// the music directory under a sanitized basename.
	rootResp := env.trackUploadRequest(
		map[string]string{"target_playlist_id": "uncategorized"},
		`..\..\evil.wav`,
		wavData,
		requestOptions{},
	)
	env.expectStatus(rootResp, http.StatusOK)
	rootTrack := decodeBody[struct {
		Track model.Track `json:"track"`
	}](t, rootResp).Track
	if rootTrack.PlaylistID != "uncategorized" || rootTrack.Filename != "evil.wav" {
		t.Fatalf("root uploaded track = %+v", rootTrack)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "evil.wav")); err != nil {
		t.Fatalf("root uploaded file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(filepath.Dir(env.musicDir), "evil.wav")); !os.IsNotExist(err) {
		t.Fatalf("upload escaped music directory: %v", err)
	}

	// Validation errors.
	env.expectStatus(env.trackUploadRequest(
		map[string]string{"target_playlist_id": folder.ID},
		"song.txt",
		wavData,
		requestOptions{},
	), http.StatusBadRequest)
	env.expectStatus(env.trackUploadRequest(
		map[string]string{"target_playlist_id": folder.ID},
		"empty.wav",
		nil,
		requestOptions{},
	), http.StatusBadRequest)
	env.expectStatus(env.trackUploadRequest(
		map[string]string{"target_playlist_id": folder.ID},
		"",
		wavData,
		requestOptions{},
	), http.StatusBadRequest)
	env.expectStatus(env.trackUploadRequest(
		map[string]string{"target_playlist_id": "favorites"},
		"song.wav",
		wavData,
		requestOptions{},
	), http.StatusBadRequest)
	env.expectStatus(env.trackUploadRequest(
		map[string]string{"target_playlist_id": "folder:missing"},
		"song.wav",
		wavData,
		requestOptions{},
	), http.StatusBadRequest)
	env.expectStatus(env.trackUploadRequest(
		map[string]string{"target_playlist_id": folder.ID},
		".hidden.wav",
		wavData,
		requestOptions{},
	), http.StatusBadRequest)
	env.expectStatus(env.trackUploadRequest(
		map[string]string{"target_playlist_id": folder.ID},
		"song.wav",
		wavData,
		requestOptions{noAuth: true},
	), http.StatusUnauthorized)
	env.expectStatus(env.trackUploadRequest(
		map[string]string{"target_playlist_id": folder.ID},
		"song.wav",
		wavData,
		requestOptions{noCSRF: true},
	), http.StatusForbidden)
}
