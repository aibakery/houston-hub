package main

import "testing"

func TestFilesystemBundleSourcesCurrent(t *testing.T) {
	if err := generate("../..", true); err != nil {
		t.Fatal(err)
	}
}
