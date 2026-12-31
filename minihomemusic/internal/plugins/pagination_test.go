package plugins

import (
	"context"
	"io"
	"log/slog"
	"testing"

	"minihomemusic/internal/model"
)

func TestSearchPageEmulatesWindowsForFixedPageSizePlugins(t *testing.T) {
	mgr, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	honorSource := `
const total = 60;
module.exports = {
  platform: "分页测试",
  version: "1.0.0",
  async search(query, page, type, limit) {
    const size = Number(limit) > 0 ? Math.min(Number(limit), 50) : 24;
    const start = (Math.max(1, Number(page) || 1) - 1) * size;
    const data = [];
    for (let i = 0; i < size && start + i < total; i++) {
      const n = start + i;
      data.push({ id: "p" + n, title: "歌曲" + n, artist: "歌手" });
    }
    return { isEnd: start + data.length >= total, data };
  }
};`
	honor, err := mgr.InstallUpload("honor-page-size.js", []byte(honorSource))
	if err != nil {
		t.Fatalf("InstallUpload honor: %v", err)
	}
	ctx := context.Background()
	tracks, hasMore, err := mgr.SearchPage(ctx, honor.ID, "x", 1, 24)
	if err != nil || len(tracks) != 24 || tracks[0].RemoteID != "p0" || tracks[23].RemoteID != "p23" || !hasMore {
		t.Fatalf("honor page 1 = %d tracks (first=%+v), hasMore=%v, err=%v", len(tracks), firstTrack(tracks), hasMore, err)
	}
	tracks, hasMore, err = mgr.SearchPage(ctx, honor.ID, "x", 2, 24)
	if err != nil || len(tracks) != 24 || tracks[0].RemoteID != "p24" || tracks[23].RemoteID != "p47" || !hasMore {
		t.Fatalf("honor page 2 = %d tracks (first=%+v), hasMore=%v, err=%v", len(tracks), firstTrack(tracks), hasMore, err)
	}
	tracks, hasMore, err = mgr.SearchPage(ctx, honor.ID, "x", 3, 24)
	if err != nil || len(tracks) != 12 || tracks[0].RemoteID != "p48" || tracks[11].RemoteID != "p59" || hasMore {
		t.Fatalf("honor page 3 = %d tracks (first=%+v), hasMore=%v, err=%v", len(tracks), firstTrack(tracks), hasMore, err)
	}
	tracks, hasMore, err = mgr.SearchPage(ctx, honor.ID, "x", 4, 24)
	if err != nil || len(tracks) != 0 || hasMore {
		t.Fatalf("honor page 4 = %d tracks, hasMore=%v, err=%v", len(tracks), hasMore, err)
	}

	fixedSource := `
const total = 60;
const pageSize = 20;
module.exports = {
  platform: "固定分页测试",
  version: "1.0.0",
  async search(query, page, type, limit) {
    const current = Math.max(1, Number(page) || 1);
    const start = (current - 1) * pageSize;
    const data = [];
    for (let i = 0; i < pageSize && start + i < total; i++) {
      const n = start + i;
      data.push({ id: "f" + n, title: "固定" + n, artist: "歌手" });
    }
    return { isEnd: start + data.length >= total, data };
  }
};`
	fixed, err := mgr.InstallUpload("fixed-page-size.js", []byte(fixedSource))
	if err != nil {
		t.Fatalf("InstallUpload fixed: %v", err)
	}
	tracks, hasMore, err = mgr.SearchPage(ctx, fixed.ID, "x", 2, 24)
	if err != nil || len(tracks) != 24 || tracks[0].RemoteID != "f24" || tracks[23].RemoteID != "f47" || !hasMore {
		t.Fatalf("fixed page 2 = %d tracks (first=%+v), hasMore=%v, err=%v", len(tracks), firstTrack(tracks), hasMore, err)
	}
	tracks, hasMore, err = mgr.SearchPage(ctx, fixed.ID, "x", 3, 24)
	if err != nil || len(tracks) != 12 || tracks[0].RemoteID != "f48" || tracks[11].RemoteID != "f59" || hasMore {
		t.Fatalf("fixed page 3 = %d tracks (first=%+v), hasMore=%v, err=%v", len(tracks), firstTrack(tracks), hasMore, err)
	}
}

func firstTrack(tracks []model.Track) any {
	if len(tracks) == 0 {
		return nil
	}
	return tracks[0]
}
