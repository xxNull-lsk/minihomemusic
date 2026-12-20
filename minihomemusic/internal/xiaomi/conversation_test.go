package xiaomi

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"testing"
)

func TestLatestConversationParsesRecords(t *testing.T) {
	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.mu.Unlock()
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		if r.URL.Host != "userprofile.mina.mi.com" || r.URL.Path != "/device_profile/v2/conversation" {
			return nil, fmt.Errorf("unexpected request %s", r.URL.String())
		}
		q := r.URL.Query()
		if q.Get("source") != "dialogu" || q.Get("hardware") != "OH2" || q.Get("limit") != "2" || q.Get("timestamp") == "" {
			return nil, fmt.Errorf("unexpected query: %v", q)
		}
		cookie := r.Header.Get("Cookie")
		for _, part := range []string{"deviceId=dev-1", "userId=12345", "serviceToken=service-token"} {
			if !strings.Contains(cookie, part) {
				return nil, fmt.Errorf("missing cookie %q in %q", part, cookie)
			}
		}
		body := `{"code":0,"message":"Success","data":"{\"bitSet\":[0,1,1],\"records\":[{\"time\":200,\"query\":\"播放本地歌曲 卡农\",\"answers\":[{\"type\":\"TTS\",\"tts\":{\"text\":\"好的\"}}]},{\"time\":100,\"query\":\"下一首\",\"answers\":[]}]}"}`
		return fakeHTTPResponse(r, http.StatusOK, body), nil
	})
	records, err := c.LatestConversation(context.Background(), "dev-1", "OH2")
	if err != nil {
		t.Fatalf("LatestConversation: %v", err)
	}
	if len(records) != 2 {
		t.Fatalf("records = %+v", records)
	}
	if records[0].Time != 200 || records[0].Query != "播放本地歌曲 卡农" || records[0].Answer != "好的" {
		t.Fatalf("first record = %+v", records[0])
	}
	if records[1].Time != 100 || records[1].Query != "下一首" {
		t.Fatalf("second record = %+v", records[1])
	}
}

func TestLatestConversationObjectDataAndValidation(t *testing.T) {
	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.mu.Unlock()
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"records":[{"time":5,"query":"暂停","answers":[{"tts":{"text":"已暂停"}}]}]}}`), nil
	})
	records, err := c.LatestConversation(context.Background(), "dev-1", "OH2")
	if err != nil || len(records) != 1 || records[0].Query != "暂停" || records[0].Answer != "已暂停" {
		t.Fatalf("records = %+v, err=%v", records, err)
	}
	if _, err := c.LatestConversation(context.Background(), "", "OH2"); err == nil {
		t.Fatal("expected error for missing device id")
	}
}

func TestLatestConversationEmptyData(t *testing.T) {
	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.mu.Unlock()
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":"{\"records\":null}"}`), nil
	})
	records, err := c.LatestConversation(context.Background(), "dev-1", "OH2")
	if err != nil || records == nil || len(records) != 0 {
		t.Fatalf("records = %#v, err=%v", records, err)
	}
}
