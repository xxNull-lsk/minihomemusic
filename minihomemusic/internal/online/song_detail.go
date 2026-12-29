package online

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"

	"minihomemusic/internal/model"
)

const defaultNeteaseSearchURL = "https://music.163.com/api/search/get"
const defaultNeteaseDetailURL = "https://music.163.com/api/v3/song/detail"

type songDetailResponse struct {
	Songs []struct {
		ID   int64  `json:"id"`
		Name string `json:"name"`
		Ar   []struct {
			Name string `json:"name"`
		} `json:"ar"`
		Al struct {
			Name   string `json:"name"`
			PicURL string `json:"picUrl"`
		} `json:"al"`
		DT int64 `json:"dt"`
	} `json:"songs"`
}

func sameOrigin(a, b string) bool {
	ua, err := url.Parse(a)
	if err != nil {
		return false
	}
	ub, err := url.Parse(b)
	if err != nil {
		return false
	}
	return strings.EqualFold(ua.Host, ub.Host)
}

func (s *Service) enrichSongDetails(ctx context.Context, tracks []model.Track) {
	if len(tracks) == 0 || strings.TrimSpace(s.detailURL) == "" {
		return
	}
	if !sameOrigin(s.searchURL, s.detailURL) {
		return
	}
	items := make([]map[string]int64, 0, len(tracks))
	for _, track := range tracks {
		id, err := strconv.ParseInt(strings.TrimSpace(track.RemoteID), 10, 64)
		if err != nil || id <= 0 {
			continue
		}
		items = append(items, map[string]int64{"id": id})
	}
	if len(items) == 0 {
		return
	}
	body, err := json.Marshal(items)
	if err != nil {
		return
	}
	endpoint := s.detailURL + "?c=" + url.QueryEscape(string(body))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return
	}
	s.setBrowserHeaders(req, false)
	resp, err := s.client.Do(req)
	if err != nil {
		return
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return
	}
	var parsed songDetailResponse
	if err := json.Unmarshal(data, &parsed); err != nil {
		return
	}
	details := make(map[string]struct {
		title, artist, album, cover string
		duration                    float64
	}, len(parsed.Songs))
	for _, song := range parsed.Songs {
		if song.ID <= 0 {
			continue
		}
		artists := make([]string, 0, len(song.Ar))
		for _, artist := range song.Ar {
			if name := strings.TrimSpace(artist.Name); name != "" {
				artists = append(artists, name)
			}
		}
		cover := strings.TrimSpace(song.Al.PicURL)
		if strings.HasPrefix(cover, "http://") {
			cover = "https://" + strings.TrimPrefix(cover, "http://")
		}
		details[strconv.FormatInt(song.ID, 10)] = struct {
			title, artist, album, cover string
			duration                    float64
		}{
			title:    strings.TrimSpace(song.Name),
			artist:   strings.Join(artists, " / "),
			album:    strings.TrimSpace(song.Al.Name),
			cover:    cover,
			duration: float64(song.DT) / 1000,
		}
	}
	for i := range tracks {
		detail, ok := details[tracks[i].RemoteID]
		if !ok {
			continue
		}
		if detail.title != "" {
			tracks[i].Title = detail.title
		}
		if detail.artist != "" {
			tracks[i].Artist = detail.artist
		}
		if detail.album != "" {
			tracks[i].Album = detail.album
		}
		if detail.cover != "" {
			tracks[i].Cover = detail.cover
		}
		if detail.duration > 0 {
			tracks[i].Duration = detail.duration
		}
	}
}
