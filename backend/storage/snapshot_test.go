package storage

import (
	"os"
	"path/filepath"
	"testing"
)

func TestWriteReplacesSnapshotPrivately(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sync", "data")
	for _, want := range []string{"old snapshot", "new snapshot"} {
		if err := Write(path, []byte(want)); err != nil {
			t.Fatal(err)
		}
		data, err := os.ReadFile(path)
		if string(data) != want || err != nil {
			t.Fatalf("read %q: %v", data, err)
		}
	}
	info, err := os.Stat(path)
	if err != nil || info.Mode().Perm() != 0600 {
		t.Fatalf("snapshot must be private: %v %v", info, err)
	}
}
