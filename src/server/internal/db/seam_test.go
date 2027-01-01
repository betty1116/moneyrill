package db

import (
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// Only this package may use the driver or the database's own locks and error codes; everything else goes through it.
func TestOnlyThisPackageKnowsTheDriver(t *testing.T) {
	direct := regexp.MustCompile(`"github\.com/jackc/|"modernc\.org/|"github\.com/ncruces/|"database/sql|_advisory_|\bPgError\b`)
	seen := 0
	err := filepath.WalkDir("../..", func(path string, e fs.DirEntry, err error) error {
		if err != nil || e.IsDir() || !strings.HasSuffix(path, ".go") {
			return err
		}
		if in, _ := filepath.Abs(filepath.Dir(path)); filepath.Base(in) == "db" {
			return nil
		}
		seen++
		text, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		if found := direct.Find(text); found != nil {
			t.Errorf("%s uses %s: go through internal/db", path, found)
		}
		return nil
	})
	if err != nil || seen < 50 {
		t.Fatalf("%d files read, %v", seen, err)
	}
}
