package google

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"testing/iotest"
	"time"
)

type roundTrip func(*http.Request) (*http.Response, error)

func (f roundTrip) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func reply(data string) *http.Response {
	return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(data))}
}

func TestPagedRead(t *testing.T) {
	client := &http.Client{Transport: roundTrip(func(r *http.Request) (*http.Response, error) {
		if r.Header.Get("Authorization") != "Bearer sample" {
			t.Error("missing access token")
		}
		if r.URL.Query().Get("pageToken") == "" {
			return reply(`{"items":[{"id":"a"}],"nextPageToken":"two"}`), nil
		}
		return reply(`{"items":[{"id":"b"}]}`), nil
	})}
	req := Request{URL: "https://www.googleapis.com/lists", Method: "GET", Token: "sample", Items: "items"}
	response := Do(context.Background(), client, req)
	if string(response.Data) != `[{"id":"a"},{"id":"b"}]` {
		t.Fatalf("pagination returned %+v", response)
	}
	req.URL = "https://notgoogleusercontent.com/lists"
	if response := Do(context.Background(), client, req); !response.Unsent {
		t.Fatal("expected to reject untrusted URL before sending credentials")
	}
}

func TestBatchReadsInOrder(t *testing.T) {
	var inFlight, maxInFlight atomic.Int32
	client := &http.Client{Transport: roundTrip(func(r *http.Request) (*http.Response, error) {
		n := inFlight.Add(1)
		for running := maxInFlight.Load(); n > running && !maxInFlight.CompareAndSwap(running, n); running = maxInFlight.Load() {
		}
		time.Sleep(5 * time.Millisecond)
		inFlight.Add(-1)
		return reply(fmt.Sprintf(`{"items":[%q]}`, r.URL.Path)), nil
	})}
	urls := makeURLs()
	response := Do(context.Background(), client, Request{Method: "GET", Items: "items", Batch: urls})
	var rows [][]string
	if err := json.Unmarshal(response.Data, &rows); err != nil || len(rows) != len(urls) {
		t.Fatalf("bad batch result: %v, %v", response.Error, err)
	}
	for i, row := range rows {
		if len(row) != 1 || row[0] != fmt.Sprint("/", i) {
			t.Fatal("batch did not preserve list order")
		}
	}
	if peak := maxInFlight.Load(); peak != 4 {
		t.Fatalf("peak concurrency: %d", peak)
	}
}

func makeURLs() []string {
	var urls []string
	for i := range 12 {
		urls = append(urls, fmt.Sprint("https://www.googleapis.com/", i))
	}
	return urls
}

func TestVideoDownload(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "gallery.mp4")
	req := Request{URL: "https://lh3.googleusercontent.com/movie=dv", Method: http.MethodGet, Token: "sample", VideoFile: path}
	const bytes = 34 << 20
	client := &http.Client{Transport: roundTrip(func(r *http.Request) (*http.Response, error) {
		if r.Header.Get("Authorization") != "Bearer sample" {
			t.Error("download missed authorization")
		}
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"video/mp4"}},
			Body: io.NopCloser(io.LimitReader(zeroReader{}, bytes)), ContentLength: bytes}, nil
	})}
	result := Do(context.Background(), client, req)
	info, err := os.Stat(path)
	if err != nil || result.Status != 200 || len(result.Data) != 0 || info.Size() != bytes || info.Mode().Perm() != 0600 {
		t.Fatalf("video was not streamed to a private file: %+v, %v", result, err)
	}
	req.URL = "https://evil.example/movie=dv"
	if result := Do(context.Background(), client, req); !result.Unsent {
		t.Fatal("sent a video request to an untrusted host")
	}
	req.URL = "https://lh3.googleusercontent.com/movie=dv"
	req.VideoFile = filepath.Join(dir, "interrupted.mp4")
	client.Transport = roundTrip(func(*http.Request) (*http.Response, error) {
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"video/mp4"}},
			Body: io.NopCloser(iotest.ErrReader(io.ErrUnexpectedEOF))}, nil
	})
	if result := Do(context.Background(), client, req); result.Error == "" {
		t.Fatal("forgot to report interrupted download")
	}
	if files, err := os.ReadDir(dir); err != nil || len(files) != 1 {
		t.Fatal("interrupted download left a partial file")
	}
}

type zeroReader struct{}

func (zeroReader) Read(buffer []byte) (int, error) {
	clear(buffer)
	return len(buffer), nil
}

func BenchmarkListRefresh(b *testing.B) {
	client := &http.Client{Transport: roundTrip(func(r *http.Request) (*http.Response, error) {
		time.Sleep(10 * time.Millisecond)
		return reply(`{"items":[{"id":"1","title":"Sample"}]}`), nil
	})}
	ctx := context.Background()
	urls := makeURLs()
	b.Run("serial", func(b *testing.B) {
		for b.Loop() {
			for _, url := range urls {
				Do(ctx, client, Request{URL: url, Method: "GET", Items: "items"})
			}
		}
	})
	b.Run("parallel4", func(b *testing.B) {
		for b.Loop() {
			Do(ctx, client, Request{Batch: urls, Method: "GET", Items: "items"})
		}
	})
}
