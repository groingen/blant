package google

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type Request struct {
	URL       string            `json:"url"`
	Method    string            `json:"method"`
	Form      map[string]string `json:"form,omitempty"`
	Token     string            `json:"token"`
	Body      json.RawMessage   `json:"body"`
	Batch     []string          `json:"batch,omitempty"`
	Items     string            `json:"items,omitempty"`
	VideoFile string            `json:"videoFile,omitempty"`
}

type Response struct {
	Status int    `json:"status"`
	Data   []byte `json:"data,omitempty"`
	Error  string `json:"error,omitempty"`
	Unsent bool   `json:"unsent,omitempty"`
}

var Client = newClient()

func newClient() *http.Client {
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.MaxIdleConnsPerHost = 8
	return &http.Client{
		Transport: transport,
		Timeout:   30 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
}

func Do(ctx context.Context, client *http.Client, r Request) Response {
	if r.VideoFile != "" {
		target, err := url.Parse(r.URL)
		if err != nil || !allowed(target, r.Method, false) || r.Method != http.MethodGet ||
			!strings.HasSuffix(target.Host, ".googleusercontent.com") || !strings.HasSuffix(target.Path, "=dv") ||
			target.RawQuery != "" || !filepath.IsAbs(r.VideoFile) || filepath.Ext(r.VideoFile) != ".mp4" {
			return Response{Error: "Недопустимый адрес видео.", Unsent: true}
		}
		download := *client
		download.Timeout = 10 * time.Minute
		return fetch(ctx, &download, target, r)
	}
	if len(r.Batch) > 0 {
		return batch(ctx, client, r)
	}
	target, err := url.Parse(r.URL)
	if err != nil || !allowed(target, r.Method, len(r.Form) > 0) {
		return Response{Error: "Недопустимый адрес Google API.", Unsent: true}
	}
	if r.Items == "" {
		return fetch(ctx, client, target, r)
	}
	ctx, cancel := context.WithTimeout(ctx, 90*time.Second)
	defer cancel()
	if r.Method != http.MethodGet {
		return Response{Error: "Постраничный запрос должен использовать GET.", Unsent: true}
	}

	var items []json.RawMessage
	seen := make(map[string]bool)
	for page := 0; page < 1500; page++ {
		result := fetch(ctx, client, target, r)
		if result.Error != "" || result.Status < 200 || result.Status >= 300 {
			return result
		}
		var payload map[string]json.RawMessage
		var rows []json.RawMessage
		var next string
		if json.Unmarshal(result.Data, &payload) != nil ||
			(len(payload[r.Items]) > 0 && json.Unmarshal(payload[r.Items], &rows) != nil) ||
			(len(payload["nextPageToken"]) > 0 && json.Unmarshal(payload["nextPageToken"], &next) != nil) {
			return Response{Error: "Google вернул некорректную страницу данных."}
		}
		items = append(items, rows...)
		if next == "" {
			if items == nil {
				items = []json.RawMessage{}
			}
			data, err := json.Marshal(items)
			if err != nil {
				return Response{Error: "Не удалось собрать ответ Google."}
			}
			return Response{Status: http.StatusOK, Data: data}
		}
		if seen[next] {
			return Response{Error: "Google повторил страницу данных."}
		}
		seen[next] = true
		q := target.Query()
		q.Set("pageToken", next)
		target.RawQuery = q.Encode()
	}
	return Response{Error: "Google вернул слишком много страниц."}
}

func allowed(target *url.URL, method string, form bool) bool {
	if target.Scheme != "https" || target.User != nil || target.Port() != "" {
		return false
	}
	switch target.Host {
	case "www.googleapis.com", "gmail.googleapis.com", "photospicker.googleapis.com":
		return !form
	case "oauth2.googleapis.com":
		return form && method == http.MethodPost && target.Path == "/token" && target.RawQuery == ""
	}
	return !form && method == http.MethodGet && (target.Host == "googleusercontent.com" || strings.HasSuffix(target.Host, ".googleusercontent.com"))
}

// batch preserves list order while limiting the provider to four simultaneous reads.
func batch(ctx context.Context, client *http.Client, r Request) Response {
	if r.Method != http.MethodGet || r.Items == "" {
		return Response{Error: "Некорректная операция пакетного чтения.", Unsent: true}
	}
	ctx, cancel := context.WithTimeout(ctx, 90*time.Second)
	defer cancel()
	results := make([]Response, len(r.Batch))
	var workers sync.WaitGroup
	for offset := 0; offset < min(4, len(r.Batch)); offset++ {
		workers.Go(func() {
			for i := offset; i < len(r.Batch); i += 4 {
				query := Request{URL: r.Batch[i], Method: r.Method, Token: r.Token, Items: r.Items}
				results[i] = Do(ctx, client, query)
			}
		})
	}
	workers.Wait()

	output := make([]json.RawMessage, len(results))
	for i, result := range results {
		if result.Error != "" || result.Status < 200 || result.Status >= 300 {
			return result
		}
		output[i] = result.Data
	}
	data, err := json.Marshal(output)
	if err != nil {
		return Response{Error: "Не удалось собрать ответы Google."}
	}
	return Response{Status: http.StatusOK, Data: data}
}

func fetch(ctx context.Context, client *http.Client, target *url.URL, r Request) Response {
	body := []byte(r.Body)
	content := "application/json"
	if len(r.Form) > 0 {
		values := make(url.Values)
		for key, value := range r.Form {
			values.Set(key, value)
		}
		body = []byte(values.Encode())
		content = "application/x-www-form-urlencoded"
	}
	req, err := http.NewRequestWithContext(ctx, r.Method, target.String(), bytes.NewReader(body))
	if err != nil {
		return Response{Error: "Некорректный запрос Google API.", Unsent: true}
	}
	if r.Token != "" {
		req.Header.Set("Authorization", "Bearer "+r.Token)
	}
	if len(body) > 0 {
		req.Header.Set("Content-Type", content)
	}
	res, err := client.Do(req)
	if err != nil {
		var op *net.OpError
		var dns *net.DNSError
		unsent := errors.As(err, &dns) || (errors.As(err, &op) && op.Op == "dial")
		return Response{Error: "Не удалось связаться с Google.", Unsent: unsent}
	}
	defer res.Body.Close()
	if r.VideoFile != "" && res.StatusCode == http.StatusOK {
		return saveVideo(res, r.VideoFile)
	}
	const limit = 32 << 20
	data, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil || len(data) > limit {
		return Response{Error: "Не удалось прочитать ответ Google."}
	}
	return Response{Status: res.StatusCode, Data: data}
}

func saveVideo(res *http.Response, destination string) Response {
	const limit = 2 << 30
	content := res.Header.Get("Content-Type")
	if res.ContentLength > limit || (!strings.HasPrefix(content, "video/") && !strings.HasPrefix(content, "application/octet-stream")) {
		return Response{Error: "Google вернул неподдерживаемое видео или файл больше 2 ГБ."}
	}
	file, err := os.CreateTemp(filepath.Dir(destination), ".video-*")
	if err != nil {
		return Response{Error: "Не удалось создать файл для видео."}
	}
	defer os.Remove(file.Name())
	size, err := io.Copy(file, io.LimitReader(res.Body, limit+1))
	closeErr := file.Close()
	if err != nil || closeErr != nil || size == 0 || size > limit {
		return Response{Error: "Не удалось сохранить видео целиком."}
	}
	if err := os.Rename(file.Name(), destination); err != nil {
		return Response{Error: "Не удалось сохранить файл видео."}
	}
	return Response{Status: http.StatusOK}
}
