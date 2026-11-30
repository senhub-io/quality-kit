package fixtures

import "testing"

// ruleid: house.test-cannot-fail
func TestNothingAsserted(t *testing.T) {
	_ = 1 + 1
}

// ok: house.test-cannot-fail
func TestAsserts(t *testing.T) {
	if 1+1 != 2 {
		t.Errorf("math")
	}
}

func check(t *testing.T) { t.Helper() }

// ok: house.test-cannot-fail
func TestHelper(t *testing.T) {
	check(t)
}
