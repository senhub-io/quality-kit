package fixtures

import "testing"

func TestSkipped(t *testing.T) {
	// ruleid: house.test-unconditional-skip
	t.Skip("later")
}

func TestSkipConditional(t *testing.T) {
	if testing.Short() {
		// ok: house.test-unconditional-skip
		t.Skip("short")
	}
	t.Fatal("x")
}

func TestSkippedLate(t *testing.T) {
	_ = 1 + 1
	// ruleid: house.test-unconditional-skip
	t.Skip("later")
}
