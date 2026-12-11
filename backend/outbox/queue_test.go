package outbox

import (
	"encoding/json"
	"testing"
)

func TestNextKeepsPerItemOrder(t *testing.T) {
	var entries []Entry
	err := json.Unmarshal([]byte(`[
		{"id":"a","kind":"editTask","collection":"list","itemID":"1","delivery":"queued","retryAt":50,"task":{}},
		{"id":"b","kind":"taskStatus","collection":"list","itemID":"1","delivery":"queued","task":{"status":"completed"}},
		{"id":"c","kind":"createTask","collection":"list","itemID":"briefing-local-c","delivery":"queued","task":{"parent":"briefing-local-parent"}},
		{"id":"d","kind":"taskStatus","collection":"list","itemID":"2","delivery":"queued","task":{"status":"completed"}},
		{"id":"e","kind":"editEvent","collection":"cal","itemID":"1","delivery":"queued"}
	]`), &entries)
	if err != nil {
		t.Fatal(err)
	}
	if got := Next(entries, true, 10); got != 3 {
		t.Fatalf("independent task should proceed: got %d", got)
	}
	if got := Next(entries, true, 50); got != 0 {
		t.Fatalf("deferred task should now proceed: got %d", got)
	}
	if got := Next(entries, false, 10); got != 4 {
		t.Fatalf("calendar should proceed independently: got %d", got)
	}
	if ShouldEnqueue(entries, entries[3]) {
		t.Fatal("duplicate completion was queued")
	}
}
