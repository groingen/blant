package main

// #include <stdlib.h>
import "C"

import (
	"context"
	"encoding/json"
	"sync"
	"time"
	"unsafe"

	"blant/backend/assistant"
	"blant/backend/google"
	"blant/backend/outbox"
	"blant/backend/storage"
)

type videoJob struct {
	context context.Context
	cancel  context.CancelFunc
}

var videoJobs sync.Map

//export BlantPrepareVideo
func BlantPrepareVideo(path *C.char) {
	ctx, cancel := context.WithCancel(context.Background())
	videoJobs.Store(C.GoString(path), videoJob{context: ctx, cancel: cancel})
}

//export BlantCancelVideo
func BlantCancelVideo(path *C.char) {
	if job, ok := videoJobs.Load(C.GoString(path)); ok {
		job.(videoJob).cancel()
	}
}

//export BlantGoogleRequest
func BlantGoogleRequest(input *C.char) *C.char {
	var request google.Request
	if err := json.Unmarshal([]byte(C.GoString(input)), &request); err != nil {
		return C.CString(`{"status":0,"error":"Некорректный запрос","unsent":true}`)
	}
	ctx := context.Background()
	if request.VideoFile != "" {
		if value, ok := videoJobs.Load(request.VideoFile); ok {
			job := value.(videoJob)
			ctx = job.context
			defer job.cancel()
			defer videoJobs.Delete(request.VideoFile)
		}
	}
	response, err := json.Marshal(google.Do(ctx, google.Client, request))
	if err != nil {
		return C.CString(`{"status":0,"error":"Не удалось записать ответ"}`)
	}
	return C.CString(string(response))
}

//export BlantParseCommand
func BlantParseCommand(input, kind, zone *C.char, seconds C.longlong, offset C.int) *C.char {
	loc, err := time.LoadLocation(C.GoString(zone))
	if err != nil {
		loc = time.FixedZone("", int(offset))
	}
	cmd := assistant.Parse(C.GoString(input), C.GoString(kind), time.Unix(int64(seconds), 0).In(loc))
	data, _ := json.Marshal(cmd)
	return C.CString(string(data))
}

//export BlantOutboxDecision
func BlantOutboxDecision(input *C.char) C.int {
	var request struct {
		Action  string
		Tasks   bool
		Now     float64
		Entries []outbox.Entry
		Change  outbox.Entry
	}
	if err := json.Unmarshal([]byte(C.GoString(input)), &request); err != nil {
		return -2
	}
	switch request.Action {
	case "next":
		return C.int(outbox.Next(request.Entries, request.Tasks, request.Now))
	case "enqueue":
		if outbox.ShouldEnqueue(request.Entries, request.Change) {
			return 1
		}
		return 0
	case "discard":
		if len(request.Entries) != 1 {
			return -2
		}
		if outbox.ShouldDiscard(request.Change, request.Entries[0]) {
			return 1
		}
		return 0
	}
	return -2
}

//export BlantWriteSnapshot
func BlantWriteSnapshot(path *C.char, data *C.char, count C.int) *C.char {
	if err := storage.Write(C.GoString(path), unsafe.Slice((*byte)(unsafe.Pointer(data)), int(count))); err != nil {
		return C.CString(err.Error())
	}
	return nil
}

//export BlantFree
func BlantFree(value *C.char) { C.free(unsafe.Pointer(value)) }

func main() {}
