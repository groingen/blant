package outbox

import "strings"

type Entry struct {
	ID         string   `json:"id"`
	Kind       string   `json:"kind"`
	Collection string   `json:"collection"`
	ItemID     string   `json:"itemID"`
	Delivery   string   `json:"delivery"`
	RetryAt    *float64 `json:"retryAt"`
	Task       *struct {
		Parent string  `json:"parent"`
		Status *string `json:"status"`
	} `json:"task"`
}

const localTaskPrefix = "briefing-local-"

func (e Entry) sameItem(other Entry) bool {
	return e.Collection == other.Collection && e.ItemID == other.ItemID && (e.Task != nil) == (other.Task != nil)
}

func Next(entries []Entry, tasks bool, now float64) int {
	type key struct{ collection, item string }
	seen := make(map[key]struct{}, len(entries))
	for i, entry := range entries {
		if (entry.Task != nil) != tasks {
			continue
		}
		k := key{entry.Collection, entry.ItemID}
		if _, ok := seen[k]; ok {
			continue
		}
		seen[k] = struct{}{}
		if entry.Delivery != "queued" || (entry.RetryAt != nil && *entry.RetryAt > now) {
			continue
		}
		if entry.Task != nil && strings.HasPrefix(entry.Task.Parent, localTaskPrefix) {
			continue
		}
		if entry.Kind != "createTask" && strings.HasPrefix(entry.ItemID, localTaskPrefix) {
			continue
		}
		return i
	}
	return -1
}

func ShouldEnqueue(entries []Entry, change Entry) bool {
	if change.Kind != "taskStatus" || change.Task == nil {
		return true
	}
	for i := len(entries) - 1; i >= 0; i-- {
		entry := entries[i]
		if !entry.sameItem(change) {
			continue
		}
		if entry.Task.Status == nil || change.Task.Status == nil {
			return entry.Task.Status != change.Task.Status
		}
		return *entry.Task.Status != *change.Task.Status
	}
	return true
}

func ShouldDiscard(change, candidate Entry) bool {
	if candidate.ID == change.ID {
		return true
	}
	if change.Kind != "createTask" && change.Kind != "createEvent" {
		return false
	}
	if (change.Task != nil) != (candidate.Task != nil) || change.Collection != candidate.Collection {
		return false
	}
	return candidate.ItemID == change.ItemID || (candidate.Task != nil && candidate.Task.Parent == change.ItemID)
}
